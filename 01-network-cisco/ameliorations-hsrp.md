# Limites de la redondance et améliorations possibles

[![Français](https://img.shields.io/badge/Langue-Français-3fe0a0?style=for-the-badge)](ameliorations-hsrp.md)
[![English](https://img.shields.io/badge/Language-English-2b9dff?style=for-the-badge)](ameliorations-hsrp.en.md)

La configuration du laboratoire protège contre un câble coupé et contre la perte d'un routeur.
Cette page explique ce qu'elle ne voit pas, et comment aller plus loin.

> [!IMPORTANT]
> Ces améliorations **n'ont pas été appliquées ni testées dans le laboratoire**. Elles viennent de la
> documentation de Cisco, citée en bas de page. La syntaxe exacte dépend de la version d'IOS :
> la vérifier avec `?` sur l'équipement, puis refaire les [tests de bascule](tests-bascule-hsrp.md).

> [!NOTE]
> **Points clés**
>
> - `line-protocol` dit seulement que le port est actif. Il ne dit pas que l'Internet fonctionne.
> - Une sonde IP SLA suivie par HSRP détecte aussi une panne chez le fournisseur.
> - Un délai au retour évite que Routeur1 reprenne le rôle avant d'être prêt.
> - Sans authentification, HSRP accepte un routeur inconnu qui annonce une meilleure priorité.

## Ce que chaque type de suivi détecte

| Panne | `line-protocol` (laboratoire) | `ip routing` | `ip sla` |
|---|---|---|---|
| Câble débranché ou port éteint | Oui | Oui | Oui |
| Port actif, mais aucune adresse reçue par DHCP | Non | Oui | Oui |
| Port actif, adresse reçue, panne plus loin chez le fournisseur | Non | Non | Oui |

Dans les deux derniers cas, Routeur1 reste *Active* avec la priorité 110 : les postes envoient
leur trafic à un routeur qui n'a plus d'Internet, alors que Routeur2 fonctionne.

## Suivre l'accès à Internet avec IP SLA

À appliquer sur les **deux** routeurs :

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

- `source-interface` oblige à tester le lien Internet de ce routeur.
- `delay down 20` : une ou deux réponses perdues ne suffisent pas à changer de routeur.
- `delay up 60` : le lien doit rester bon pendant 60 secondes avant le retour. Sans ce délai, un lien
  instable fait changer le routeur actif sans arrêt, et chaque changement coupe les connexions ouvertes.
- **Pourquoi sur les deux routeurs :** si c'est l'adresse testée qui ne répond plus, les deux priorités
  baissent ensemble (90 et 80). Routeur1 reste actif et il n'y a pas de bascule inutile.

Vérifier avec `show ip sla statistics`, `show track 2` et `show standby brief`.

## Attendre après un redémarrage

Avec `preempt` seul, le délai est de 0 seconde : Routeur1 reprend le rôle dès qu'il redémarre,
peut-être avant d'avoir une adresse sur son lien Internet.

```
interface GigabitEthernet0/0.1
 standby 1 preempt delay minimum 60
interface GigabitEthernet0/0.2
 standby 2 preempt delay minimum 60
```

> [!NOTE]
> Ce délai compte **depuis le dernier redémarrage du routeur**. Il ne sert donc pas quand le lien
> Internet revient sur un routeur resté allumé : c'est le rôle de `delay up` dans l'objet de suivi.

## Authentifier les messages HSRP

La même clé sur les deux routeurs, pour chaque groupe :

```
interface GigabitEthernet0/0.1
 standby 1 authentication md5 key-string <CLE_HSRP>
interface GigabitEthernet0/0.2
 standby 2 authentication md5 key-string <CLE_HSRP>
```

Entre les deux changements, les routeurs ne s'acceptent plus et peuvent être *Active* tous les
deux : le faire pendant une fenêtre de maintenance.

## Donner un prochain saut à la route par défaut

La route du laboratoire indique seulement l'interface :

```
ip route 0.0.0.0 0.0.0.0 GigabitEthernet0/1
```

Sur un lien Ethernet, le routeur croit alors que toutes les adresses d'Internet sont directement
branchées, et il fait une requête ARP pour chaque destination. Cisco recommande d'indiquer
l'interface **et** le prochain saut :

```
ip route 0.0.0.0 0.0.0.0 GigabitEthernet0/1 <PASSERELLE_DU_FOURNISSEUR>
```

Avec une adresse reçue par DHCP, cette passerelle peut changer : la lire avec `show dhcp lease`,
ou demander une adresse fixe au fournisseur.

## Passer à SNMPv3

SNMPv2c envoie la communauté en clair. SNMPv3 ajoute un compte et le chiffrement :

```
snmp-server group NOC v3 priv access 10
snmp-server user zabbix NOC v3 auth sha <CLE_AUTH> priv aes 128 <CLE_CHIFFREMENT>
```

Dans Zabbix, changer l'interface SNMP de chaque hôte vers SNMPv3 avec les mêmes valeurs, vérifier que
les métriques arrivent, **puis** retirer l'ancienne communauté.

## Références

- Cisco, [Configuring HSRP](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp_fhrp/configuration/xe-16-11/fhp-xe-16-11-book/fhp-hsrp.html) et [référence des commandes `standby`](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp_fhrp/command/fhp-cr-book/fhp-s2.html)
- Cisco, [Configuring Enhanced Object Tracking](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/configuration/15-mt/iap-15-mt-book/iap-eot.html)
- Cisco, [Configuring IP SLAs ICMP Echo Operations](https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_sla_icmp_echo.html)
- Cisco, [Configure a Next Hop IP Address for Static Routes](https://www.cisco.com/c/en/us/support/docs/dial-access/floating-static-route/118263-technote-nexthop-00.html)
- Cisco, [AES and 3-DES Encryption Support for SNMP Version 3](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/snmp/configuration/15-mt/snmp-15-mt-book/nm-snmp-encrypt-snmp-support.html)

---

[← Retour à la section 1. Réseau Cisco](README.md) · [Sommaire](../README.md#documentation)
