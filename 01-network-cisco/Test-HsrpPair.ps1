<#
.SYNOPSIS
    Checks that two saved Cisco router configurations form a working HSRP pair.
    Offline: it only reads text files.

.DESCRIPTION
    A redundant pair can look right in each file and still fail together: a virtual address typed
    differently, a decrement too small to change the active router, an access list that forgets a
    VLAN. The script compares both files and returns one object per check:

      - Check  : what is verified
      - Scope  : the HSRP group, the router or the switch concerned
      - Passed : True or False
      - Detail : the values found

    It understands router-on-a-stick configurations such as configs/routeur1.cfg: subinterfaces,
    "standby" lines, "track" objects, numbered standard access lists and NAT. It does not connect
    to any device. A passed check means that the files agree, not that the failover was tested: see
    tests-bascule-hsrp.md for the real test.

.PARAMETER RouterA
    Configuration file of the first router.

.PARAMETER RouterB
    Configuration file of the second router.

.PARAMETER SwitchConfig
    Optional. Configuration file of the layer 2 switch: its trunks, its management address and its
    default gateway are checked against the routers.

.EXAMPLE
    .\Test-HsrpPair.ps1 -RouterA .\configs\routeur1.cfg -RouterB .\configs\routeur2.cfg -SwitchConfig .\configs\switch.cfg
    Checks the three configurations of the lab.

.EXAMPLE
    .\Test-HsrpPair.ps1 -RouterA .\r1.cfg -RouterB .\r2.cfg | Where-Object { -not $_.Passed } | Format-List
    Shows only the problems.

.NOTES
    Author : bazeeza
    Source : https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp_fhrp/configuration/xe-16-11/fhp-xe-16-11-book/fhp-hsrp.html
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RouterA,

    [Parameter(Mandatory = $true)]
    [string]$RouterB,

    [string]$SwitchConfig
)

$ErrorActionPreference = 'Stop'

function Write-Check {
    param([string]$Check, [string]$Scope, [bool]$Passed, [string]$Detail)
    [pscustomobject]@{ Check = $Check; Scope = $Scope; Passed = $Passed; Detail = $Detail }
}

# 192.168.5.1 gives a number, so that masks can be applied
function ConvertTo-AddressNumber {
    param([string]$Address)
    if ($Address -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { throw ('Not an IPv4 address: {0}' -f $Address) }
    [long]$number = 0
    foreach ($part in $Address.Split('.')) { $number = $number * 256 + [int]$part }
    return $number
}

function Test-SameSubnet {
    param([string]$First, [string]$Second, [string]$Mask)
    $m = ConvertTo-AddressNumber -Address $Mask
    ((ConvertTo-AddressNumber -Address $First) -band $m) -eq ((ConvertTo-AddressNumber -Address $Second) -band $m)
}

# True when one entry of a standard access list permits the whole subnet of an interface.
# The entries are read in order, as IOS does: a deny that touches the subnet stops the search.
function Test-SubnetPermitted {
    param([string[]]$Entry, [string]$Address, [string]$Mask)
    $all = [long]4294967295
    $m = ConvertTo-AddressNumber -Address $Mask
    $first = (ConvertTo-AddressNumber -Address $Address) -band $m
    $last = $first + ($all - $m)
    foreach ($text in $Entry) {
        if ($text -notmatch '^(permit|deny)\s+(.+)$') { continue }
        $action = $Matches[1]
        $source = $Matches[2].Trim()
        if ($source -match '^any\b') { $from = [long]0; $to = $all }
        elseif ($source -match '^(?:host\s+)?(\d[\d.]+)(?:\s+(\d[\d.]+))?') {
            $wildcard = if ($Matches[2]) { ConvertTo-AddressNumber -Address $Matches[2] } else { [long]0 }
            $from = (ConvertTo-AddressNumber -Address $Matches[1]) -band ($all - $wildcard)
            $to = $from + $wildcard
        }
        else { continue }
        if ($action -eq 'permit' -and $from -le $first -and $to -ge $last) { return $true }
        if ($action -eq 'deny' -and $from -le $last -and $to -ge $first) { return $false }
    }
    return $false
}

# "1,2,10-20" gives the list of VLAN numbers
function Expand-VlanList {
    param([string]$Text)
    foreach ($part in $Text.Split(',')) {
        if ($part -match '^\s*(\d+)-(\d+)\s*$') { [int]$Matches[1]..[int]$Matches[2] }
        elseif ($part -match '^\s*(\d+)\s*$') { [int]$Matches[1] }
    }
}

function Read-CiscoConfig {
    param([string]$File)
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { throw ('File not found: {0}' -f $File) }
    $config = [pscustomobject]@{
        Name = [System.IO.Path]::GetFileNameWithoutExtension($File)
        Interfaces = New-Object -TypeName System.Collections.Generic.List[object]
        Tracks = @{}
        AccessLists = @{}
        UsedLists = New-Object -TypeName System.Collections.Generic.List[object]
        NatLists = New-Object -TypeName System.Collections.Generic.List[string]
        DefaultGateway = $null
    }
    $current = $null
    foreach ($line in (Get-Content -LiteralPath $File)) {
        $text = $line.Trim()
        if (-not $text -or $text.StartsWith('!')) { continue }

        if ($line -match '^\s' -and $current) {
            if ($text -match '^encapsulation dot1q (\d+)') { $current.Vlan = [int]$Matches[1] }
            elseif ($text -match '^ip address (\d\S+) (\d\S+)$') { $current.Address = $Matches[1]; $current.Mask = $Matches[2] }
            elseif ($text -match '^ip helper-address (\S+)') { $current.Helpers += $Matches[1] }
            elseif ($text -eq 'ip nat inside') { $current.NatInside = $true }
            elseif ($text -eq 'switchport mode trunk') { $current.Trunk = $true }
            elseif ($text -match '^switchport trunk allowed vlan ([\d,-]+)$') { $current.AllowedVlans = @(Expand-VlanList -Text $Matches[1]) }
            elseif ($text -match '^standby (?:(\d+) )?(\S.*)$') {
                # Without a number, IOS uses group 0; the default priority is 100
                $id = if ($Matches[1]) { [int]$Matches[1] } else { 0 }
                $rest = $Matches[2]
                if (-not $current.Groups.ContainsKey($id)) {
                    $current.Groups[$id] = [pscustomobject]@{ VirtualIp = $null; Priority = 100; Preempt = $false; Tracks = @(); Timers = 'default' }
                }
                $group = $current.Groups[$id]
                if ($rest -match '^ip (\d\S+)$') { $group.VirtualIp = $Matches[1] }
                elseif ($rest -match '^priority (\d+)') { $group.Priority = [int]$Matches[1] }
                elseif ($rest -match '^preempt\b') { $group.Preempt = $true }
                elseif ($rest -match '^timers (.+)$') { $group.Timers = $Matches[1] }
                elseif ($rest -match '^track (\d+)(?: (shutdown)| decrement (\d+))?$') {
                    # Default decrement: 10. "shutdown" stops the group: the other router takes over
                    $drop = if ($Matches[2]) { 255 } elseif ($Matches[3]) { [int]$Matches[3] } else { 10 }
                    $group.Tracks += [pscustomobject]@{ Object = $Matches[1]; Decrement = $drop }
                }
            }
            continue
        }

        $current = $null
        if ($text -match '^interface (.+)$') {
            $current = [pscustomobject]@{
                Name = $Matches[1]; Vlan = $null; Address = $null; Mask = $null; Helpers = @()
                NatInside = $false; Trunk = $false; AllowedVlans = $null; Groups = @{}
            }
            if ($current.Name -match '^vlan\s*(\d+)$') { $current.Vlan = [int]$Matches[1] }
            $config.Interfaces.Add($current)
        }
        elseif ($text -match '^hostname (\S+)') { $config.Name = $Matches[1] }
        elseif ($text -match '^track (\d+) (.+)$') { $config.Tracks[$Matches[1]] = $Matches[2] }
        elseif ($text -match '^ip default-gateway (\S+)') { $config.DefaultGateway = $Matches[1] }
        elseif ($text -match '^access-list (\d+) (.+)$') {
            if (-not $config.AccessLists.ContainsKey($Matches[1])) { $config.AccessLists[$Matches[1]] = @() }
            $config.AccessLists[$Matches[1]] += $Matches[2]
        }
        elseif ($text -match '^ip nat inside source list (\d+) ') {
            $config.NatLists.Add($Matches[1])
            $config.UsedLists.Add([pscustomobject]@{ List = $Matches[1]; By = 'NAT' })
        }
        elseif ($text -match '^snmp-server community \S+ (?:RO|RW) (\d+)$') {
            $config.UsedLists.Add([pscustomobject]@{ List = $Matches[1]; By = 'SNMP' })
        }
    }
    return $config
}

# One entry per HSRP group, with the interface that carries it
function Get-HsrpGroup {
    param($Config)
    $found = @{}
    foreach ($interface in $Config.Interfaces) {
        foreach ($id in $interface.Groups.Keys) {
            $found[$id] = [pscustomobject]@{ Interface = $interface; Group = $interface.Groups[$id] }
        }
    }
    return $found
}

function Compare-HsrpGroup {
    param([int]$Id, $ConfigA, $ConfigB, $A, $B)
    $scope = 'Group {0}' -f $Id
    $ia = $A.Interface; $ib = $B.Interface
    $ga = $A.Group; $gb = $B.Group

    $hasAddresses = $ia.Address -and $ib.Address
    $sameVip = $ga.VirtualIp -and $ga.VirtualIp -eq $gb.VirtualIp
    Write-Check 'Same virtual address on both routers' $scope $sameVip ('{0} / {1}' -f $ga.VirtualIp, $gb.VirtualIp)
    Write-Check 'Same VLAN on both routers' $scope ($ia.Vlan -eq $ib.Vlan) ('{0} / {1}' -f $ia.Vlan, $ib.Vlan)

    $distinct = $hasAddresses -and $ia.Address -ne $ib.Address -and $ia.Address -ne $ga.VirtualIp -and $ib.Address -ne $gb.VirtualIp
    Write-Check 'Three different addresses: two real, one virtual' $scope $distinct ('{0}, {1}, virtual {2}' -f $ia.Address, $ib.Address, $ga.VirtualIp)

    $inSubnet = $hasAddresses -and $ga.VirtualIp -and $gb.VirtualIp -and $ia.Mask -eq $ib.Mask -and
        (Test-SameSubnet -First $ia.Address -Second $ib.Address -Mask $ia.Mask) -and
        (Test-SameSubnet -First $ia.Address -Second $ga.VirtualIp -Mask $ia.Mask) -and
        (Test-SameSubnet -First $ib.Address -Second $gb.VirtualIp -Mask $ib.Mask)
    Write-Check 'Addresses in one subnet, with the same mask' $scope $inSubnet ('{0} / {1}' -f $ia.Mask, $ib.Mask)

    Write-Check 'Different priorities' $scope ($ga.Priority -ne $gb.Priority) ('{0} / {1}' -f $ga.Priority, $gb.Priority)
    Write-Check 'Preemption on both routers' $scope ($ga.Preempt -and $gb.Preempt) ('{0} / {1}' -f $ga.Preempt, $gb.Preempt)
    Write-Check 'Same timers on both routers' $scope ($ga.Timers -eq $gb.Timers) ('{0} / {1}' -f $ga.Timers, $gb.Timers)

    $helpersA = if ($ia.Helpers) { ($ia.Helpers | Sort-Object) -join ', ' } else { 'none' }
    $helpersB = if ($ib.Helpers) { ($ib.Helpers | Sort-Object) -join ', ' } else { 'none' }
    Write-Check 'Same DHCP relay on both routers' $scope ($helpersA -eq $helpersB) ('{0} / {1}' -f $helpersA, $helpersB)

    # Failure of the uplink: the priority of the active router must drop BELOW the other one.
    # With equal priorities, the standby router does not preempt.
    if ($ga.Priority -ge $gb.Priority) { $active = $ga; $backup = $gb; $activeConfig = $ConfigA }
    else { $active = $gb; $backup = $ga; $activeConfig = $ConfigB }
    $known = @($active.Tracks | Where-Object { $activeConfig.Tracks.ContainsKey($_.Object) })
    if ($known.Count -eq 0) {
        Write-Check 'A tracked failure moves the active role' $scope $false ('{0} has no usable tracked object' -f $activeConfig.Name)
    }
    foreach ($track in $known) {
        $after = [Math]::Max(0, $active.Priority - $track.Decrement)
        Write-Check 'A tracked failure moves the active role' $scope ($after -lt $backup.Priority -and $backup.Preempt) `
            ('{0}, object {1} down: {2} - {3} = {4}, other router {5}' -f $activeConfig.Name, $track.Object, $active.Priority, $track.Decrement, $after, $backup.Priority)
    }
}

function Test-RouterConfig {
    param($Config)
    foreach ($interface in $Config.Interfaces) {
        foreach ($id in ($interface.Groups.Keys | Sort-Object)) {
            foreach ($track in $interface.Groups[$id].Tracks) {
                Write-Check 'Tracked object defined' ('{0}, group {1}' -f $Config.Name, $id) $Config.Tracks.ContainsKey($track.Object) `
                    ('object {0}: {1}' -f $track.Object, $Config.Tracks[$track.Object])
            }
        }
    }
    foreach ($use in $Config.UsedLists) {
        Write-Check 'Access list defined' $Config.Name $Config.AccessLists.ContainsKey($use.List) ('list {0}, used by {1}' -f $use.List, $use.By)
    }
    if ($Config.NatLists.Count) {
        $entries = @($Config.NatLists | ForEach-Object { $Config.AccessLists[$_] })
        foreach ($interface in ($Config.Interfaces | Where-Object { $_.NatInside -and $_.Address })) {
            $permitted = Test-SubnetPermitted -Entry $entries -Address $interface.Address -Mask $interface.Mask
            Write-Check 'Inside network translated by NAT' $Config.Name $permitted ('{0}, {1} {2}' -f $interface.Name, $interface.Address, $interface.Mask)
        }
    }
}

function Test-SwitchConfig {
    param($Config, $Groups, $ConfigA, $ConfigB)
    $vlans = @($Groups.Values | ForEach-Object { $_.Interface.Vlan } | Where-Object { $_ } | Sort-Object -Unique)
    $trunks = @($Config.Interfaces | Where-Object { $_.Trunk })
    Write-Check 'One trunk per router' $Config.Name ($trunks.Count -ge 2) ('{0} trunk(s)' -f $trunks.Count)
    foreach ($trunk in $trunks) {
        # Without an "allowed vlan" line, a trunk carries every VLAN
        $missing = @($vlans | Where-Object { $null -ne $trunk.AllowedVlans -and $trunk.AllowedVlans -notcontains $_ })
        Write-Check 'Trunk carries every HSRP VLAN' ('{0}, {1}' -f $Config.Name, $trunk.Name) ($missing.Count -eq 0) ('missing: {0}' -f $(if ($missing) { $missing -join ', ' } else { 'none' }))
    }

    $used = @($ConfigA, $ConfigB | ForEach-Object { $_.Interfaces } | ForEach-Object { $_.Address; $_.Groups.Values | ForEach-Object { $_.VirtualIp } } | Where-Object { $_ })
    foreach ($svi in ($Config.Interfaces | Where-Object { $_.Name -match '^vlan' -and $_.Address })) {
        $entry = $Groups.Values | Where-Object { $_.Interface.Vlan -eq $svi.Vlan } | Select-Object -First 1
        $scope = '{0}, {1}' -f $Config.Name, $svi.Name
        Write-Check 'Management address not used by a router' $scope ($used -notcontains $svi.Address) $svi.Address
        $vip = if ($entry) { $entry.Group.VirtualIp } else { $null }
        Write-Check 'Default gateway is the virtual address of the VLAN' $scope ($vip -and $Config.DefaultGateway -eq $vip) ('gateway {0}, virtual {1}' -f $Config.DefaultGateway, $vip)
    }
}

$configA = Read-CiscoConfig -File $RouterA
$configB = Read-CiscoConfig -File $RouterB
$groupsA = Get-HsrpGroup -Config $configA
$groupsB = Get-HsrpGroup -Config $configB
if ($groupsA.Count -eq 0 -and $groupsB.Count -eq 0) { throw 'No "standby" line in these files: this is not an HSRP pair.' }

foreach ($id in (@($groupsA.Keys) + @($groupsB.Keys) | Sort-Object -Unique)) {
    $both = $groupsA.ContainsKey($id) -and $groupsB.ContainsKey($id)
    $where = if ($both) { 'both routers' } elseif ($groupsA.ContainsKey($id)) { 'only {0}' -f $configA.Name } else { 'only {0}' -f $configB.Name }
    Write-Check 'Group present on both routers' ('Group {0}' -f $id) $both $where
    if ($both) { Compare-HsrpGroup -Id $id -ConfigA $configA -ConfigB $configB -A $groupsA[$id] -B $groupsB[$id] }
}
Test-RouterConfig -Config $configA
Test-RouterConfig -Config $configB
if ($SwitchConfig) { Test-SwitchConfig -Config (Read-CiscoConfig -File $SwitchConfig) -Groups $groupsA -ConfigA $configA -ConfigB $configB }
