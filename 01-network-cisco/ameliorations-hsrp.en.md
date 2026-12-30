# Limits of the redundancy and possible improvements

[![Français](https://img.shields.io/badge/Langue-Français-3fe0a0?style=for-the-badge)](ameliorations-hsrp.md)
[![English](https://img.shields.io/badge/Language-English-2b9dff?style=for-the-badge)](ameliorations-hsrp.en.md)

The lab configuration protects against a cut cable and against the loss of a router.
This page explains what it does not see, and how to go further.

> [!IMPORTANT]
> These improvements **were neither applied nor tested in the lab**. They come from the Cisco
> documentation listed at the bottom of the page. The exact syntax depends on the IOS version:
> check it with `?` on the device, then run the [failover tests](tests-bascule-hsrp.en.md) again.

> [!NOTE]
> **Key points**
>
> - `line-protocol` only says that the port is up. It does not say that the Internet works.
> - An IP SLA probe tracked by HSRP also detects a failure at the provider.
> - A delay on return prevents Routeur1 from taking the role back before it is ready.
> - Without authentication, HSRP accepts an unknown router that announces a better priority.

## What each type of tracking detects

| Failure | `line-protocol` (lab) | `ip routing` | `ip sla` |
|---|---|---|---|
| Cable unplugged or port down | Yes | Yes | Yes |
| Port up, but no address received by DHCP | No | Yes | Yes |
| Port up, address received, failure further away at the provider | No | No | Yes |

In the last two cases, Routeur1 stays *Active* with priority 110: the workstations send
their traffic to a router that has no Internet any more, while Routeur2 works.

## Tracking Internet access with IP SLA

To apply on **both** routers:

```
ip sla 1
 icmp-echo 8.8.8.8 source-interface GigabitEthernet0/1
 frequency 10
ip sla schedule 1 life forever start-time now
!
track 2 ip sla 1 reachability
 delay up 60 down 20
!
interface GigabitEthernet0/0.1
 no standby 1 track 1
 standby 1 track 2 decrement 20
interface GigabitEthernet0/0.2
 no standby 2 track 1
 standby 2 track 2 decrement 20
```

- `source-interface` forces the test through the Internet link of this router.
- `delay down 20`: one or two lost replies are not enough to change routers.
- `delay up 60`: the link must stay good for 60 seconds before the return. Without this delay, an
  unstable link keeps changing the active router, and each change cuts the open connections.
- **Why on both routers:** if the tested address itself stops answering, both priorities drop
  together (90 and 80). Routeur1 stays active and there is no useless failover.

Check with `show ip sla statistics`, `show track 2` and `show standby brief`.

## Waiting after a restart

With `preempt` alone, the delay is 0 seconds: Routeur1 takes the role back as soon as it restarts,
maybe before it has an address on its Internet link.

```
interface GigabitEthernet0/0.1
 standby 1 preempt delay minimum 60
interface GigabitEthernet0/0.2
 standby 2 preempt delay minimum 60
```

> [!NOTE]
> This delay counts **from the last restart of the router**. It therefore does not help when the
> Internet link returns on a router that stayed on: that is the job of `delay up` in the tracked object.

## Authenticating the HSRP messages

The same key on both routers, for each group:

```
interface GigabitEthernet0/0.1
 standby 1 authentication md5 key-string <CLE_HSRP>
interface GigabitEthernet0/0.2
 standby 2 authentication md5 key-string <CLE_HSRP>
```

Between the two changes, the routers no longer accept each other and can both be *Active*:
do it during a maintenance window. `<CLE_HSRP>` is the HSRP key.

## Giving the default route a next hop

The lab route only names the interface:

```
ip route 0.0.0.0 0.0.0.0 GigabitEthernet0/1
```

On an Ethernet link, the router then believes that every Internet address is directly connected,
and it sends an ARP request for each destination. Cisco recommends giving the interface **and**
the next hop:

```
ip route 0.0.0.0 0.0.0.0 GigabitEthernet0/1 <PASSERELLE_DU_FOURNISSEUR>
```

With an address received by DHCP, this gateway (`<PASSERELLE_DU_FOURNISSEUR>`, the provider's
gateway) can change: read it with `show dhcp lease`, or ask the provider for a fixed address.

## Moving to SNMPv3

SNMPv2c sends the community in clear text. SNMPv3 adds an account and encryption:

```
snmp-server group NOC v3 priv access 10
snmp-server user zabbix NOC v3 auth sha <CLE_AUTH> priv aes 128 <CLE_CHIFFREMENT>
```

In Zabbix, change the SNMP interface of each host to SNMPv3 with the same values (authentication key,
then encryption key), check that the metrics arrive, and **only then** remove the old community.

## References

- Cisco, [Configuring HSRP](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp_fhrp/configuration/xe-16-11/fhp-xe-16-11-book/fhp-hsrp.html) and [`standby` command reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp_fhrp/command/fhp-cr-book/fhp-s2.html)
- Cisco, [Configuring Enhanced Object Tracking](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/configuration/15-mt/iap-15-mt-book/iap-eot.html)
- Cisco, [Configuring IP SLAs ICMP Echo Operations](https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_sla_icmp_echo.html)
- Cisco, [Configure a Next Hop IP Address for Static Routes](https://www.cisco.com/c/en/us/support/docs/dial-access/floating-static-route/118263-technote-nexthop-00.html)
- Cisco, [AES and 3-DES Encryption Support for SNMP Version 3](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/snmp/configuration/15-mt/snmp-15-mt-book/nm-snmp-encrypt-snmp-support.html)

---

[← Back to section 1. Cisco network](README.en.md) · [Contents](../README.en.md#documentation)
