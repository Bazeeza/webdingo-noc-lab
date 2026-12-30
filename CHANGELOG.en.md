# Changelog

[![Français](https://img.shields.io/badge/Langue-Français-3fe0a0?style=for-the-badge)](CHANGELOG.md)
[![English](https://img.shields.io/badge/Language-English-2b9dff?style=for-the-badge)](CHANGELOG.en.md)

## Unreleased

- Network: `Test-HsrpPair.ps1` checks that both routers and the switch agree (27 Pester tests, run in CI).
- Network: page on the limits of the redundancy (IP SLA, delay on return, HSRP authentication, SNMPv3), not tested in the lab.
- Automation: names of the fields sent to GLPI corrected (assigned group, linked device, state of the tasks), and no duplicate ticket when a task fails.
- Automation: a host other than Routeur 1 is no longer linked to the device of Routeur 1.
- Automation: existing GLPI users linked by their number, valid address without a first name, messages true to the GLPI replies.
- Automation: 13 tests with simulated GLPI and Active Directory, run in CI; Zabbix procedure and troubleshooting.
- Automation: AD account to put in single quotes in `.env`, to keep the backslash.
- Monitoring: limit of the 32-bit counters, check of the high availability and effect of the SNMP access list.
- Runbooks: sheets 9 (*High* alert without a ticket) and 10 (Zabbix no longer collects data).
- CI: secret detection also refuses e-mail addresses outside the fictional lab domain (except the public contact) and mesh VPN addresses (`100.64/10`).

## 1.0.0 (2026-11-22)

First release of the capstone project.

- Redundant Cisco network: two HSRP routers with Internet link tracking, VLANs, NAT, restricted SNMP.
- Services: Active Directory, DNS, DHCP, Zimbra email, GLPI.
- Monitoring: high-availability Zabbix, justified metrics and thresholds, Grafana dashboards.
- Automation: GLPI tickets created by Zabbix, AD to GLPI synchronization.
- Incident runbooks and HSRP failover test plan.
- CI: Python compilation, secret detection, Markdown links.

Differences with the original submission: secrets removed, DHCP relay and HSRP gateway fixed,
addresses aligned with the screenshots, scripts restructured.
