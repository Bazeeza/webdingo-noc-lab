# Pester 5 tests for Test-HsrpPair.ps1
# Run from the repository root:  Invoke-Pester -Path ./01-network-cisco/tests -Output Detailed
# Each fault is made by changing one line of a copy of the real lab configurations.

BeforeAll {
    $script:Folder = Split-Path -Path $PSScriptRoot -Parent
    $script:Check = Join-Path -Path $script:Folder -ChildPath 'Test-HsrpPair.ps1'

    # Copies one configuration of the lab, with an optional replacement that must really happen
    function Copy-LabConfig {
        param([string]$Name, [string]$Find, [string]$Replace)
        $source = Join-Path -Path $script:Folder -ChildPath ('configs/{0}.cfg' -f $Name)
        $text = [System.IO.File]::ReadAllText($source).Replace("`r`n", "`n")
        if ($Find) {
            if (-not $text.Contains($Find)) { throw ('Text to replace not found in {0}: {1}' -f $Name, $Find) }
            $text = $text.Replace($Find, $Replace)
        }
        $path = Join-Path -Path $TestDrive -ChildPath ('{0}.cfg' -f $Name)
        [System.IO.File]::WriteAllText($path, $text)
        return $path
    }

    # Runs the check with one changed file and returns only the failed checks
    function Get-Problem {
        param([string]$Name, [string]$Find, [string]$Replace)
        $path = @{}
        foreach ($file in 'routeur1', 'routeur2', 'switch') {
            $path[$file] = if ($file -eq $Name) { Copy-LabConfig -Name $file -Find $Find -Replace $Replace } else { Copy-LabConfig -Name $file }
        }
        $all = & $script:Check -RouterA $path['routeur1'] -RouterB $path['routeur2'] -SwitchConfig $path['switch']
        @($all | Where-Object { -not $_.Passed })
    }
}

Describe 'Test-HsrpPair.ps1' {

    Context 'The configurations of the lab' {

        BeforeAll {
            $script:All = @(& $script:Check -RouterA (Copy-LabConfig -Name 'routeur1') -RouterB (Copy-LabConfig -Name 'routeur2') -SwitchConfig (Copy-LabConfig -Name 'switch'))
        }

        It 'pass every check' {
            @($script:All | Where-Object { -not $_.Passed } | ForEach-Object { '{0}: {1}' -f $_.Check, $_.Detail }) | Should -BeNullOrEmpty
        }

        It 'have two HSRP groups' {
            @($script:All | Where-Object { $_.Check -eq 'Group present on both routers' }).Count | Should -Be 2
        }

        It 'show the priority calculation of the failover' {
            $r = @($script:All | Where-Object { $_.Check -eq 'A tracked failure moves the active role' })
            $r.Count | Should -Be 2
            $r[0].Detail | Should -Be 'Routeur1, object 1 down: 110 - 20 = 90, other router 100'
        }

        It 'can be checked without the switch' {
            $r = @(& $script:Check -RouterA (Copy-LabConfig -Name 'routeur1') -RouterB (Copy-LabConfig -Name 'routeur2'))
            @($r | Where-Object { $_.Scope -like 'Switch*' }).Count | Should -Be 0
            $r.Count | Should -BeGreaterThan 0
        }
    }

    Context 'One fault in one file' {

        It 'finds <Expected>: <Replace>' -TestCases @(
            @{ Name = 'routeur2'; Find = 'standby 1 ip 192.168.5.254'; Replace = 'standby 1 ip 192.168.5.253'; Expected = 'Same virtual address on both routers' }
            @{ Name = 'routeur2'; Find = 'encapsulation dot1Q 2'; Replace = 'encapsulation dot1Q 3'; Expected = 'Same VLAN on both routers' }
            @{ Name = 'routeur2'; Find = 'ip address 192.168.6.2 '; Replace = 'ip address 192.168.6.1 '; Expected = 'Three different addresses: two real, one virtual' }
            @{ Name = 'routeur2'; Find = 'ip address 192.168.6.2 255.255.255.0'; Replace = 'ip address 192.168.7.2 255.255.255.0'; Expected = 'Addresses in one subnet, with the same mask' }
            @{ Name = 'routeur2'; Find = 'standby 2 priority 100'; Replace = 'standby 2 priority 110'; Expected = 'Different priorities' }
            @{ Name = 'routeur2'; Find = " standby 2 preempt`n"; Replace = ''; Expected = 'Preemption on both routers' }
            @{ Name = 'routeur1'; Find = ' standby 1 preempt'; Replace = " standby 1 preempt`n standby 1 timers 1 4"; Expected = 'Same timers on both routers' }
            @{ Name = 'routeur2'; Find = 'ip helper-address 192.168.5.50'; Replace = 'ip helper-address 192.168.5.51'; Expected = 'Same DHCP relay on both routers' }
            @{ Name = 'routeur1'; Find = 'track 1 interface GigabitEthernet0/1 line-protocol'; Replace = '!'; Expected = 'Tracked object defined' }
            @{ Name = 'routeur1'; Find = 'access-list 10 permit host 192.168.5.100'; Replace = '!'; Expected = 'Access list defined' }
            @{ Name = 'routeur1'; Find = 'access-list 1 permit 192.168.6.0 0.0.0.255'; Replace = '!'; Expected = 'Inside network translated by NAT' }
            @{ Name = 'routeur1'; Find = 'access-list 1 permit 192.168.6.0 0.0.0.255'; Replace = 'access-list 1 permit 192.168.6.0 0.0.0.127'; Expected = 'Inside network translated by NAT' }
            @{ Name = 'switch'; Find = 'switchport trunk allowed vlan 1,2'; Replace = 'switchport trunk allowed vlan 1'; Expected = 'Trunk carries every HSRP VLAN' }
            @{ Name = 'switch'; Find = 'ip default-gateway 192.168.6.254'; Replace = 'ip default-gateway 192.168.6.1'; Expected = 'Default gateway is the virtual address of the VLAN' }
            @{ Name = 'switch'; Find = 'ip address 192.168.6.177'; Replace = 'ip address 192.168.6.254'; Expected = 'Management address not used by a router' }
        ) {
            $r = Get-Problem -Name $Name -Find $Find -Replace $Replace
            $r.Check | Should -Contain $Expected
        }

        It 'finds a group that exists on one router only' {
            $r = Get-Problem -Name 'routeur2' -Find ' standby 2 ' -Replace ' standby 3 '
            @($r | Where-Object { $_.Check -eq 'Group present on both routers' }).Count | Should -Be 2
        }
    }

    Context 'The decrement of the tracked object' {

        It 'fails with a decrement of <Drop>: <After> is not below 100' -TestCases @(
            @{ Drop = 5; After = 105 }
            @{ Drop = 10; After = 100 }
        ) {
            $r = @(Get-Problem -Name 'routeur1' -Find 'standby 1 track 1 decrement 20' -Replace ('standby 1 track 1 decrement {0}' -f $Drop))
            $r.Count | Should -Be 1
            $r[0].Check | Should -Be 'A tracked failure moves the active role'
            $r[0].Detail | Should -BeLike ('*= {0}, other router 100' -f $After)
        }

        It 'uses the default decrement of 10 when the line gives none' {
            $r = Get-Problem -Name 'routeur1' -Find 'standby 1 track 1 decrement 20' -Replace 'standby 1 track 1'
            $r[0].Detail | Should -BeLike '*110 - 10 = 100*'
        }

        It 'fails when the active router tracks nothing' {
            $r = Get-Problem -Name 'routeur1' -Find ' standby 1 track 1 decrement 20' -Replace ' !'
            $r[0].Detail | Should -Be 'Routeur1 has no usable tracked object'
        }
    }

    Context 'Access lists' {

        It 'accepts "permit any" and stops at a deny placed before' {
            Get-Problem -Name 'routeur1' -Find 'access-list 1 permit 192.168.5.0 0.0.0.255' -Replace 'access-list 1 permit any' | Should -BeNullOrEmpty
            $r = Get-Problem -Name 'routeur1' -Find 'access-list 1 permit 192.168.5.0 0.0.0.255' -Replace "access-list 1 deny host 192.168.5.7`naccess-list 1 permit any"
            $r.Check | Should -Be 'Inside network translated by NAT'
        }
    }

    Context 'Files that cannot be checked' {

        It 'refuses a missing file' {
            { & $script:Check -RouterA (Join-Path -Path $TestDrive -ChildPath 'none.cfg') -RouterB (Copy-LabConfig -Name 'routeur2') } | Should -Throw '*File not found*'
        }

        It 'refuses files without HSRP' {
            $switch = Copy-LabConfig -Name 'switch'
            { & $script:Check -RouterA $switch -RouterB $switch } | Should -Throw '*not an HSRP pair*'
        }
    }
}
