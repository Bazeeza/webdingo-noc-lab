# WebDingo NOC Lab

[![Français](https://img.shields.io/badge/Langue-Français-3fe0a0?style=for-the-badge)](README.md)
[![English](https://img.shields.io/badge/Language-English-2b9dff?style=for-the-badge)](README.en.md)

**Redundant network infrastructure and high-availability monitoring**

Cisco HSRP · VLAN · Zabbix HA · Grafana · GLPI · Active Directory · Zimbra · Python

| Item | Details |
|---|---|
| Goal | Design the redundant network and the network operations center (NOC) of a fictional company: see outages coming, alert automatically and keep a record of every incident |
| Technologies | Cisco IOS (HSRP, VLAN, 802.1Q, NAT, SNMP), Windows Server 2022 (AD, DNS, DHCP), high-availability Zabbix, Grafana, GLPI, Zimbra, Python, AlmaLinux 9, Ubuntu 22.04 |
| Level | Advanced |
| Contents | One folder per service (README, configurations, screenshots), HSRP failover tests, incident runbooks, Python scripts, secret-scanning CI |
| Status | Completed (version 1.0.0 published on 2026-11-22, see the [changelog](CHANGELOG.en.md)) |
| Start here | [1. Cisco network](01-network-cisco/README.en.md) |

> [!NOTE]
> **Key points**
>
> - Redundant Cisco network: two HSRP routers, each with its own Internet uplink, and two VLANs (servers and users).
> - High-availability Zabbix monitoring, with Warning and High thresholds and Grafana dashboards.
> - Automatic alert chain: Zabbix, Python script, GLPI ticket, email through Zimbra.
> - Lab environment only: private addresses, fictional domain, no secret published.

Capstone project of a three-year IT technology diploma (networking option), built by a team of
three. We were responsible for every network system of a fictional company, **WebDingo
Solutions Inc.**: a redundant Cisco network, core services (Active Directory, DNS, DHCP, email)
and the network operations center (**NOC**): metric collection, alerting, dashboards and
automatic incident tickets.

The goal: stop learning about an outage when users call, and instead see it coming, get alerted
automatically and keep a record of every incident.

![Grafana dashboard](06-dashboards-grafana/images/grafana-tableau-de-bord.png)

## My role: network and security

- **Cisco equipment**: both routers and the switch, VLANs, 802.1Q trunks, HSRP redundancy with
  WAN link tracking, NAT over two Internet uplinks.
- **SNMP hardening**: read-only community, restricted to the Zabbix server, traps to Zabbix.
- **Traffic monitoring**: Zabbix items and triggers for TCP connections, interface errors,
  discarded packets and link utilization (inbound and outbound), to spot saturation or a
  denial-of-service attack.
- **Grafana dashboard** for these metrics, with Warning and High thresholds.

The rest of the project (Windows services and Zimbra, GLPI, Python scripts, other metrics) was
built by my teammates; it is documented here because everything works together.

## Architecture

```mermaid
flowchart TB
    NET1((Primary<br/>Internet)) --- R1[Router1<br/>192.168.5.1]
    NET2((Backup<br/>Internet)) --- R2[Router2<br/>192.168.5.2]
    R1 <-.->|HSRP, VIP .254| R2
    R1 --- SW[Layer 2 switch]
    R2 --- SW
    SW --- V1[VLAN 1: servers<br/>192.168.5.0/24]
    SW --- V2[VLAN 2: users<br/>192.168.6.0/24]
    V1 --- AD[AD / DNS / DHCP]
    V1 --- ZBX[Zabbix HA + 3 databases]
    V1 --- GLPI[GLPI]
    V1 --- GRAF[Grafana]
    V1 --- ZIM[Zimbra]
    V1 --- PY[Python scripts]
```

| Role | Name | OS | IP address |
|---|---|---|---|
| Primary router | Routeur1 | Cisco IOS | 192.168.5.1 / 192.168.6.1 |
| Backup router | Routeur2 | Cisco IOS | 192.168.5.2 / 192.168.6.2 |
| HSRP virtual gateway | | | 192.168.5.254 / 192.168.6.254 |
| Layer 2 switch | Switch | Cisco IOS | 192.168.6.177 |
| AD / DNS / DHCP | srv-ad | Windows Server 2022 | 192.168.5.50 |
| Zabbix (2 nodes) | srv-zabbix-1, srv-zabbix-2 | AlmaLinux 9 | 192.168.5.21, .22 (access: .100) |
| Zabbix databases | srv-db1 to srv-db3 | Ubuntu 22.04 | 192.168.5.11 to .13 |
| GLPI | dingo-glpi | Ubuntu 22.04 | 192.168.5.14 |
| Email | srv-zimbra | Ubuntu 22.04 | 192.168.5.15 |
| Python scripts | srv-python | Ubuntu 22.04 | 192.168.5.16 |
| Grafana | dingo-grafana | Ubuntu 22.04 | 192.168.5.17 |

## Documentation

| Step | Content |
|---|---|
| [1. Cisco network](01-network-cisco/README.en.md) | Cabling, VLANs, HSRP, NAT, SNMP, configurations |
| [2. AD, DNS, DHCP](02-identity-ad/README.en.md) | Domain controller, `webdingo.ca` zone, DHCP scopes |
| [3. Zimbra](03-mail-zimbra/README.en.md) | Email, AD integration, automatic account provisioning |
| [4. GLPI](04-itsm-glpi/README.en.md) | Tickets, inventory, AD (LDAP) login |
| [5. Zabbix](05-monitoring-zabbix/README.en.md) | High availability, metrics, thresholds, triggers |
| [6. Grafana](06-dashboards-grafana/README.en.md) | Zabbix plugin, dashboards |
| [7. Automation](07-automation-python/README.en.md) | Zabbix to GLPI to Zimbra, Python scripts |
| [8. Incident runbooks](08-runbooks/README.en.md) | What to do when an alert fires: check, act, escalate |
| [HSRP failover tests](01-network-cisco/tests-bascule-hsrp.en.md) | Proving redundancy: link down, router powered off |
| [HSRP limits and improvements](01-network-cisco/ameliorations-hsrp.en.md) | What the redundancy does not see: IP SLA, delay on return, authentication |

## Alert pipeline

Zabbix detects a router failure (SNMP, ping). When the trigger is *High* or *Disaster*, a Python
script creates a GLPI ticket with the right priority and diagnostic tasks, and the team is
notified by email through Zimbra.

```mermaid
flowchart LR
    A[Router] -->|SNMP| B[Zabbix]
    B -->|trigger| C[Python script]
    C -->|REST API| D[GLPI]
    D -->|SMTP| E[Zimbra]
    E --> F[Network team]
```

## Repository contents

```text
webdingo-noc-lab/
├── 01-network-cisco/          HSRP routers, switch, VLANs, NAT, SNMP
│   ├── configs/               routeur1.cfg, routeur2.cfg, switch.cfg
│   ├── tests/                 Pester tests of Test-HsrpPair.ps1
│   ├── Test-HsrpPair.ps1      compares the three configurations before pasting them
│   ├── ameliorations-hsrp.md  limits of the redundancy and possible improvements
│   └── tests-bascule-hsrp.md  HSRP failover tests: link down, router powered off
├── 02-identity-ad/            Active Directory, DNS, DHCP  (images/)
├── 03-mail-zimbra/            email, automatic account provisioning  (configs/, images/)
├── 04-itsm-glpi/              tickets, inventory, LDAP login  (images/)
├── 05-monitoring-zabbix/      high availability, metrics, thresholds, triggers  (images/)
├── 06-dashboards-grafana/     dashboards  (images/)
├── 07-automation-python/      Zabbix -> GLPI scripts and AD synchronization
│   └── tests/                 tests of the scripts, with simulated GLPI and AD
├── 08-runbooks/               incident procedures for each alert
├── .github/                   CI: Python and Pester tests, secret detection, Markdown links
├── .env.example               variables to fill in for the scripts (the real .env is never published)
├── CHANGELOG.md               changelog (French version)
├── CHANGELOG.en.md            changelog (English version)
├── SECURITY.md                lab scope and how to report a problem (French version)
├── SECURITY.en.md             lab scope and how to report a problem (English version)
├── LICENSE                    MIT licence
├── README.md                  French version
└── README.en.md               English version (this file)
```

Each folder has its own README, configurations and screenshots:

| Folder | README |
|---|---|
| `01-network-cisco/` | [01-network-cisco/README.en.md](01-network-cisco/README.en.md) |
| `02-identity-ad/` | [02-identity-ad/README.en.md](02-identity-ad/README.en.md) |
| `03-mail-zimbra/` | [03-mail-zimbra/README.en.md](03-mail-zimbra/README.en.md) |
| `04-itsm-glpi/` | [04-itsm-glpi/README.en.md](04-itsm-glpi/README.en.md) |
| `05-monitoring-zabbix/` | [05-monitoring-zabbix/README.en.md](05-monitoring-zabbix/README.en.md) |
| `06-dashboards-grafana/` | [06-dashboards-grafana/README.en.md](06-dashboards-grafana/README.en.md) |
| `07-automation-python/` | [07-automation-python/README.en.md](07-automation-python/README.en.md) |
| `08-runbooks/` | [08-runbooks/README.en.md](08-runbooks/README.en.md) |

## What I learned

- Redundancy is only complete when **everything** uses it: HSRP is useless if DHCP hands out a
  router's real address instead of the virtual one.
- Every threshold needs a reason: a Warning fires before users feel the problem, a High means
  real impact.
- Monitoring is also documentation: without a ticket and a history, a fixed incident is a
  forgotten incident.

## Security of this repository

Lab environment only (private addresses, fictional domain). The passwords, SNMP community and
API tokens of the original project were removed: configurations use `<PLACEHOLDER>` values and
the scripts read their secrets from environment variables. A CI check fails if a secret or a
broken link is ever committed.
