# 1. Cisco network: VLANs, HSRP and dual Internet access

[![Français](https://img.shields.io/badge/Langue-Français-3fe0a0?style=for-the-badge)](README.md)
[![English](https://img.shields.io/badge/Language-English-2b9dff?style=for-the-badge)](README.en.md)

## Network goals

- Separate the traffic of the internal LAN (servers, `192.168.5.0/24`) from the users' traffic (`192.168.6.0/24`).
- Have redundant Internet access: two routers, each with its own WAN link (Gi0/1).
- Keep a default gateway that never goes down, thanks to an HSRP virtual address.

> [!NOTE]
> **Key points**
>
> - Two VLANs: servers (`192.168.5.0/24`) and users (`192.168.6.0/24`), with the HSRP virtual gateways `192.168.5.254` and `192.168.6.254`.
> - Routeur1 (priority 110) is active; if its Gi0/1 link goes down, its priority drops by 20 and Routeur2 (100) takes over thanks to `preempt`.
> - Each router has its own Internet link, with NAT limited to the two internal networks.
> - Read-only SNMP, restricted to the Zabbix server (`192.168.5.100`) by access list 10.

## Hardware

- 2 physical Cisco routers
- 1 Cisco layer 2 switch
- Workstations plugged into any other port of the switch

## Cabling

| From | To | Role |
|---|---|---|
| Routeur1 Gi0/0 | Switch Fa0/23 | Trunk (VLAN 1 and 2) |
| Routeur1 Gi0/1 | Lab network | Primary Internet |
| Routeur2 Gi0/0 | Switch Fa0/24 | Trunk (VLAN 1 and 2) |
| Routeur2 Gi0/1 | Lab network | Backup Internet |

## VLANs

| VLAN | Network | Switch ports | Gateway (HSRP VIP) |
|---|---|---|---|
| 1: LAN (servers) | 192.168.5.0/24 | Fa0/2 to Fa0/12 | 192.168.5.254 |
| 2: USERS | 192.168.6.0/24 | Fa0/13 to Fa0/22 | 192.168.6.254 |

Each router does *router-on-a-stick*: one subinterface per VLAN on Gi0/0
(`encapsulation dot1Q`), and the switch carries both VLANs on its trunks.

## How the redundancy works (HSRP)

```mermaid
flowchart TB
    subgraph Internet
      ISP1[Primary link]
      ISP2[Backup link]
    end
    ISP1 --- R1[Routeur1<br/>192.168.5.1<br/>priority 110]
    ISP2 --- R2[Routeur2<br/>192.168.5.2<br/>priority 100]
    R1 -- trunk Fa0/23 --- SW[Layer 2 switch]
    R2 -- trunk Fa0/24 --- SW
    SW --- SRV[VLAN 1 servers<br/>gateway 192.168.5.254]
    SW --- USR[VLAN 2 workstations<br/>gateway 192.168.6.254]
```

- Both routers share the virtual address `192.168.5.254` (VLAN 1) and `192.168.6.254` (VLAN 2).
  The machines use this address as their gateway, never the real address of a router.
- Routeur1 has priority 110, Routeur2 priority 100: Routeur1 is active.
- `track 1 interface GigabitEthernet0/1 line-protocol` watches the Internet link of Routeur1.
  If it goes down, its priority drops by 20 (110 - 20 = 90), which is below that of Routeur2 (100).
- With `preempt`, Routeur2 then takes over on its own, and Routeur1 takes back the role when its link returns.

Result: a failure of the primary link cuts neither the Internet nor the workstations' gateway.

How to prove it: [HSRP failover tests](tests-bascule-hsrp.en.md).

## Procedure (for each device)

1. Connect through the console port.
2. Reset the device:
   ```
   erase startup-config
   reload
   ```
3. Enter configuration mode (`enable`, then `configure terminal`): the prompt becomes `Routeur(config)#`.
4. Paste the configuration, then press ENTER.
5. Save it to the startup file:
   ```
   copy running-config startup-config
   ```

Complete configurations: [routeur1.cfg](configs/routeur1.cfg),
[routeur2.cfg](configs/routeur2.cfg), [switch.cfg](configs/switch.cfg).

## Checking the files before pasting them

Two configurations can look right separately and not work together: a virtual address copied
wrong, or a priority drop too small to change the active router.
[Test-HsrpPair.ps1](Test-HsrpPair.ps1) compares the files without connecting to any device:

```powershell
.\Test-HsrpPair.ps1 -RouterA .\configs\routeur1.cfg -RouterB .\configs\routeur2.cfg -SwitchConfig .\configs\switch.cfg
```

| What is checked | Why |
|---|---|
| Same group, same virtual address, same VLAN, same timers | Otherwise, the routers do not form a pair |
| Different priorities, `preempt` on both sides | The active router is chosen, not left to chance |
| Priority after the failure **below** that of the other router | With equal priorities, the backup router does not take over |
| Same DHCP relay, internal networks accepted by NAT | Otherwise, the failover succeeds but the workstations lose service |
| Tracked objects and access lists defined | A line can use a number that does not exist |
| VLANs on the trunks, gateway of the switch = virtual address | The switch must survive the failover too |

Each line of the result gives `Passed` and the values read, for example
`Routeur1, object 1 down: 110 - 20 = 90, other router 100`. The CI runs this check and its
[Pester tests](tests/Test-HsrpPair.Tests.ps1) on every push. It checks the files, not the network:
the proof remains the [failover tests](tests-bascule-hsrp.en.md).

## SNMP (for Zabbix)

The three devices send their metrics and traps to the Zabbix server (`192.168.5.100`):

- **read-only** community (`RO`);
- restricted by access list 10 to the Zabbix server only;
- traps enabled on the switch for links (`linkdown` / `linkup`), STP, MAC address changes and `errdisable` ports.

## Corrections made after submission

| Problem in the original document | Correction |
|---|---|
| `ip dhcp relay address` on the switch: invalid command, and a layer 2 switch does not route | `ip helper-address 192.168.5.50` on the VLAN 2 subinterface of both routers |
| The diagram gave `192.168.5.3` for Routeur2 | `192.168.5.2`, as in its configuration |
| `access-list 1 permit any` for NAT | NAT limited to the two internal networks |
| SNMP open to everyone | Community restricted to the Zabbix server (ACL 10) |
| Zabbix polled the switch on `192.168.6.254` (the HSRP address of the routers) | The management address of the switch is `192.168.6.177` |

## Going further

- Replace password-based Telnet access (`line vty`) with SSH and a local account (`transport input ssh`, `login local`).
- Move from SNMPv2c to **SNMPv3** (authentication and encryption).
- Detect a failure at the provider, delay the return of Routeur1 and authenticate HSRP:
  see [limits of the redundancy and possible improvements](ameliorations-hsrp.en.md).

---

[Contents](../README.en.md#documentation) · [Next: 2. Active Directory, DNS and DHCP →](../02-identity-ad/README.en.md)
