# 5. Zabbix monitoring

[![Français](https://img.shields.io/badge/Langue-Français-3fe0a0?style=for-the-badge)](README.md)
[![English](https://img.shields.io/badge/Language-English-2b9dff?style=for-the-badge)](README.en.md)

The goal is to monitor the WebDingo network infrastructure, especially:

- the primary router and its WAN link (Gi0/1);
- errors and dropped packets (*discards*) on the WAN interface;
- bandwidth;
- network availability (ping, latency, packet loss).

Zabbix must be able to:

- collect reliable metrics (CPU, RAM, errors, traffic...);
- fire **WARNING** alerts to warn before the outage;
- fire **HIGH** alerts when the problem really affects users;
- send emails and create GLPI tickets through the Python scripts.

> [!NOTE]
> **Key points**
>
> - Two Zabbix nodes (srv-zabbix-1, srv-zabbix-2) in high availability, reached through the 192.168.5.100 address, and three dedicated database servers.
> - Linux servers are monitored by the Zabbix agent, Cisco devices by SNMP.
> - Every network metric is in the `Webdingotemplate` template, linked to Routeur 1, Routeur 2 and the switch.
> - Two alert levels: **WARNING** to warn before the outage, **HIGH** when the problem really affects users.
> - The triggers were tested by causing the condition, then checked in *Monitoring > Problems*.

## High-availability architecture

| Role | Machines | System |
|---|---|---|
| Zabbix server (high availability) | srv-zabbix-1 (192.168.5.21), srv-zabbix-2 (192.168.5.22) | AlmaLinux 9 |
| Zabbix access address / SNMP target | 192.168.5.100 | |
| Database | srv-db1, srv-db2, srv-db3 (192.168.5.11 to .13) | Ubuntu 22.04 |

Two Zabbix nodes: if the active node goes down, the second one takes over. The data is
stored on three dedicated database servers.

```mermaid
flowchart LR
    subgraph HA["Zabbix HA (access 192.168.5.100)"]
      Z1["srv-zabbix-1<br/>192.168.5.21"]
      Z2["srv-zabbix-2<br/>192.168.5.22"]
      Z1 <-.->|"takes over if the active node fails"| Z2
    end
    CISCO["Routeur 1, Routeur 2, switch<br/>Webdingotemplate template"] -->|"SNMP"| HA
    LNX["Linux servers"] -->|"Zabbix agent"| HA
    HA --> DB["srv-db1, srv-db2, srv-db3<br/>192.168.5.11 to .13"]
    HA -->|"WARNING or HIGH alert"| MAIL["Email"]
    HA -->|"Python scripts"| GLPI["GLPI ticket"]
```

Linux servers are monitored by the Zabbix agent, Cisco devices by SNMP:

![Zabbix agents](images/zabbix-agents-serveurs.png)
![Devices monitored with SNMP](images/zabbix-hotes-snmp.png)

### Checking the high availability

On one of the two nodes:

```bash
zabbix_server -R ha_status
```

The command displays the nodes and their state: only one must be *active*, the other *standby*. When the active
node stops answering, the other one takes over after the failover delay: one minute by default, adjustable
from 10 seconds to 15 minutes. The web interface finds the active node on its own, by reading the database.

> [!IMPORTANT]
> The high availability of Zabbix **does not provide a virtual address**. An SNMP request can therefore leave
> with the address of the node (`192.168.5.21` or `.22`), while access list 10 of the Cisco devices
> only accepts `192.168.5.100`. If the SNMP metrics stop after adding this list, there are two solutions:
>
> - make the requests leave from the shared address: `SourceIP=192.168.5.100` in `zabbix_server.conf`,
>   on both nodes, if the active node really holds this address;
> - or accept both nodes in the access list: `access-list 10 permit host 192.168.5.21`, then `.22`.

Sources: [high availability](https://www.zabbix.com/documentation/current/en/manual/concepts/server/ha) and
[server parameters](https://www.zabbix.com/documentation/current/en/manual/appendix/config/zabbix_server) in the Zabbix documentation.

## Template and hosts

Every network metric is grouped in one template, `Webdingotemplate`, linked to the
hosts Routeur 1, Routeur 2 and the switch: *Data collection > Hosts > (host) > Templates > Link new template*.

## Monitored metrics

| Device | Metric | Zabbix key | WARNING | HIGH | Why |
|---|---|---|---|---|---|
| Router | Gi0/1 status | `if.operstatus.if3` | | port DOWN | Loss of the primary Internet link |
| Router | CPU | `system.cpu.util` | > 60 % over 5 min | > 90 % over 5 min | CPU too high = slowness or outage |
| Router | Memory | `vm.memory.util` | > 70 % | > 90 % | Risk of instability |
| Router | Established TCP connections | `tcp.established.count` | > 100 | > 200 | Overload or attack (DoS) |
| Router | Gi0/1 inbound errors | `snmp.in_errors.if3` | > 10 / 5 min | > 100 / 5 min | Physical problem or saturated link |
| Router | Gi0/1 outbound errors | `snmp.out_errors.if3` | > 5 | > 20 | Cable, port or congestion |
| Router | Outbound dropped packets | `ip.out.discards` | > 50 / 5 min | > 200 / 5 min | Congestion, losses for the services |
| Router | Gi0/1 inbound bandwidth | `ifInUtilizationGi0_1` (calculated) | > 60 % over 5 min | > 85 % over 5 min | Saturated link = slow Internet |
| Router | VLAN 1 inbound traffic | `ifInUtilization.if7` | > 500,000 bytes/s | > 2,000,000 bytes/s | Server VLAN too busy |
| Router | ICMP latency | `icmppingsec` | > 100 ms over 5 min | > 300 ms or timeout | Slow or failed Internet |
| Router | ICMP packet loss | `icmppingloss[192.168.5.1]` | > 10 % | > 50 % | Degraded link quality |
| Router | Uptime | `snmp.sysUpTime` | < 1 h | < 5 min | Unexpected restart |
| Servers | CPU (agent) | `system.cpu.util` | > 70 % | > 90 % | Service performance |
| Servers | Disk space `/` | `vfs.fs.size[/,pfree]` | < 20 % free | < 10 % free | Risk of outage |

### Item examples

**Outbound errors on Gi0/1**: number of packets the WAN interface tried to send but that
were lost because of an error (faulty cable, congestion, failing port). A stable interface
should stay at 0: it is one of the best indicators of a physical problem.

![Outbound errors item](images/zabbix-item-erreurs-wan.png)

**Router uptime**: how long the router has been running without interruption. A low value
means a recent restart (crash, power cut, hardware problem).

![Uptime item](images/zabbix-item-uptime.png)

**Inbound bandwidth in %**: the raw value (bytes received on Gi0/1, OID `1.3.6.1.2.1.2.2.1.10.3`)
is used to calculate a percentage, more meaningful to an administrator than bytes:

```
100 * change(//ifInUtilization.if3) * 8 / (60 * 1000000000)
```

(bytes received in one minute, converted to bits, divided by the capacity of the 1 Gbit/s link over 60 seconds)

![Calculated item](images/zabbix-item-bande-passante-calculee.png)

### A limit to know: the 32-bit counter

The OID used (`ifInOctets`) is a 32-bit counter: after 4,294,967,296 bytes, it starts again at zero.
The calculation shows why this is a problem on a fast link:

| Real speed | Time for a full turn of the counter | With one reading per minute |
|---|---|---|
| 100 Mbit/s | about 344 s | Correct measurement, except in the minute when the counter restarts at zero |
| 573 Mbit/s | 60 s | Limit: one turn between two readings |
| 1 Gbit/s | about 34 s | Wrong measurement: at least one turn is lost |

573 Mbit/s is 57 % of a 1 Gbit/s link: the 60 % and 85 % thresholds therefore fall in the zone where
the measurement is no longer reliable. During the lab test, the traffic stayed below 100 Mbit/s
(see the [Grafana dashboard](../06-dashboards-grafana/README.en.md#my-dashboard)), so in the correct zone.

[RFC 2863](https://www.rfc-editor.org/rfc/rfc2863) requires **64-bit** byte counters for every
interface faster than 20 Mbit/s:

| Measurement | 32-bit counter | 64-bit counter |
|---|---|---|
| Inbound bytes | `1.3.6.1.2.1.2.2.1.10.3` (`ifInOctets`) | `1.3.6.1.2.1.31.1.1.1.6.3` (`ifHCInOctets`) |
| Outbound bytes | `1.3.6.1.2.1.2.2.1.16.3` (`ifOutOctets`) | `1.3.6.1.2.1.31.1.1.1.10.3` (`ifHCOutOctets`) |

Changing the OID of the item is enough: the formula stays the same. These counters cannot be read with
SNMPv1, but they can with SNMPv2c, the version used here.

> [!TIP]
> The formula assumes a 1 Gbit/s link. If the port negotiates 100 Mbit/s, a full link only shows
> 10 % and no alert fires. Check the real speed with `show interfaces GigabitEthernet0/1`
> and put that value in the formula.

## My triggers (network and security part)

| Trigger | Severity | Expression |
|---|---|---|
| High number of TCP connections | Warning / High | High: `avg(/Webdingotemplate/tcp.established.count,5m)>100` |
| High rate of outbound dropped packets | Warning / High | on `ip.out.discards` |
| Inbound link saturation | Warning / High | on `snmp.in_bytes.if3` |
| Inbound error rate on the interface | Warning / High | on `snmp.in_errors.if3` |

## Other team triggers

| Trigger | Severity | Expression |
|---|---|---|
| Outbound errors > 5 | Warning | `last(/Webdingotemplate/snmp.out_errors.if3)>5` |
| Outbound errors > 20 | High | `last(/Webdingotemplate/snmp.out_errors.if3)>20` |
| High ICMP packet loss | Warning | `last(/Webdingotemplate/icmppingloss[192.168.5.1])>10` |
| Very high ICMP packet loss | High | `last(/Webdingotemplate/icmppingloss[192.168.5.1])>50` |
| Recent restart (uptime < 1 h) | Warning | `last(/Webdingotemplate/snmp.sysUpTime)<3600` |
| Critical restart (uptime < 5 min) | High | `last(/Webdingotemplate/snmp.sysUpTime)<300` |
| Inbound bandwidth > 60 % / 5 min | Warning | `avg(/Webdingotemplate/ifInUtilizationGi0_1,5m)>60` |
| Inbound bandwidth > 85 % / 5 min | High | `avg(/Webdingotemplate/ifInUtilizationGi0_1,5m)>85` |
| VLAN 1 inbound traffic | Warning | `last(/Webdingotemplate/ifInUtilization.if7)>500000` |
| VLAN 1 inbound traffic | High | `last(/Webdingotemplate/ifInUtilization.if7)>2000000` |

> The expressions above were aligned with the justified thresholds (10 % and 50 % loss,
> 60 % and 85 % bandwidth): the bandwidth item is already a percentage.

## Tests

The triggers were tested by causing the condition (for example by saturating the inbound
link), then checking the problem in *Monitoring > Problems*: the Warning alerts, then the
High ones, appear on Routeur 1 and Routeur 2.

---

[← Previous: 4. GLPI](../04-itsm-glpi/README.en.md) · [Contents](../README.en.md#documentation) · [Next: 6. Grafana dashboards →](../06-dashboards-grafana/README.en.md)
