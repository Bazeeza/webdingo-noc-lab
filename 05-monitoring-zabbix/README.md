# 5. Supervision Zabbix

[![Français](https://img.shields.io/badge/Langue-Français-3fe0a0?style=for-the-badge)](README.md)
[![English](https://img.shields.io/badge/Language-English-2b9dff?style=for-the-badge)](README.en.md)

Le but est de surveiller l'infrastructure réseau de WebDingo, surtout :

- le routeur principal et son lien WAN (Gi0/1) ;
- les erreurs et les paquets rejetés (*discards*) sur l'interface WAN ;
- la bande passante ;
- la disponibilité réseau (ping, latence, perte de paquets).

Zabbix doit être capable de :

- remonter des métriques fiables (CPU, RAM, erreurs, trafic…) ;
- déclencher des alertes **WARNING** pour prévenir avant la panne ;
- déclencher des alertes **HIGH** quand le problème touche vraiment les utilisateurs ;
- envoyer des courriels et créer des tickets GLPI par les scripts Python.

> [!NOTE]
> **Points clés**
>
> - Deux nœuds Zabbix (srv-zabbix-1, srv-zabbix-2) en haute disponibilité, joints par l'adresse 192.168.5.100, et trois serveurs de base de données dédiés.
> - Serveurs Linux supervisés par l'agent Zabbix, équipements Cisco par SNMP.
> - Toutes les métriques réseau sont dans le template `Webdingotemplate`, lié à Routeur 1, Routeur 2 et au switch.
> - Deux niveaux d'alerte : **WARNING** pour prévenir avant la panne, **HIGH** quand le problème touche vraiment les utilisateurs.
> - Les déclencheurs ont été testés en provoquant la condition, puis vérifiés dans *Monitoring > Problems*.

## Architecture en haute disponibilité

| Rôle | Machines | Système |
|---|---|---|
| Serveur Zabbix (haute disponibilité) | srv-zabbix-1 (192.168.5.21), srv-zabbix-2 (192.168.5.22) | AlmaLinux 9 |
| Adresse d'accès Zabbix / cible SNMP | 192.168.5.100 | |
| Base de données | srv-db1, srv-db2, srv-db3 (192.168.5.11 à .13) | Ubuntu 22.04 |

Deux nœuds Zabbix : si le nœud actif tombe, le second prend le relais. Les données sont
stockées sur trois serveurs de base de données dédiés.

```mermaid
flowchart LR
    subgraph HA["Zabbix HA (accès 192.168.5.100)"]
      Z1["srv-zabbix-1<br/>192.168.5.21"]
      Z2["srv-zabbix-2<br/>192.168.5.22"]
      Z1 <-.->|"relève si le nœud actif tombe"| Z2
    end
    CISCO["Routeur 1, Routeur 2, switch<br/>template Webdingotemplate"] -->|"SNMP"| HA
    LNX["Serveurs Linux"] -->|"agent Zabbix"| HA
    HA --> DB["srv-db1, srv-db2, srv-db3<br/>192.168.5.11 à .13"]
    HA -->|"alerte WARNING ou HIGH"| MAIL["Courriel"]
    HA -->|"scripts Python"| GLPI["Ticket GLPI"]
```

Les serveurs Linux sont supervisés par l'agent Zabbix, les équipements Cisco par SNMP :

![Agents Zabbix](images/zabbix-agents-serveurs.png)
![Équipements supervisés en SNMP](images/zabbix-hotes-snmp.png)

### Vérifier la haute disponibilité

Sur un des deux nœuds :

```bash
zabbix_server -R ha_status
```

La commande affiche les nœuds et leur état : un seul doit être *active*, l'autre *standby*. Quand le nœud
actif ne répond plus, l'autre prend le relais après le délai de bascule : une minute par défaut, réglable
de 10 secondes à 15 minutes. L'interface web trouve seule le nœud actif, en lisant la base de données.

> [!IMPORTANT]
> La haute disponibilité de Zabbix **ne fournit pas d'adresse virtuelle**. Une requête SNMP peut donc partir
> avec l'adresse du nœud (`192.168.5.21` ou `.22`), alors que la liste d'accès 10 des équipements Cisco
> accepte seulement `192.168.5.100`. Si les métriques SNMP s'arrêtent après l'ajout de cette liste, deux solutions :
>
> - faire partir les requêtes de l'adresse commune : `SourceIP=192.168.5.100` dans `zabbix_server.conf`,
>   sur les deux nœuds, si le nœud actif porte bien cette adresse ;
> - ou accepter les deux nœuds dans la liste d'accès : `access-list 10 permit host 192.168.5.21`, puis `.22`.

Sources : [haute disponibilité](https://www.zabbix.com/documentation/current/en/manual/concepts/server/ha) et
[paramètres du serveur](https://www.zabbix.com/documentation/current/en/manual/appendix/config/zabbix_server) dans la documentation de Zabbix.

## Template et hôtes

Toutes les métriques réseau sont regroupées dans un template, `Webdingotemplate`, lié aux
hôtes Routeur 1, Routeur 2 et au switch : *Data collection > Hosts > (hôte) > Templates > Link new template*.

## Métriques supervisées

| Équipement | Métrique | Clé Zabbix | WARNING | HIGH | Pourquoi |
|---|---|---|---|---|---|
| Routeur | Statut de Gi0/1 | `if.operstatus.if3` | | port DOWN | Perte de l'Internet principal |
| Routeur | CPU | `system.cpu.util` | > 60 % sur 5 min | > 90 % sur 5 min | CPU trop élevé = lenteurs ou panne |
| Routeur | Mémoire | `vm.memory.util` | > 70 % | > 90 % | Risque d'instabilité |
| Routeur | Connexions TCP établies | `tcp.established.count` | > 100 | > 200 | Surcharge ou attaque (DoS) |
| Routeur | Erreurs entrantes Gi0/1 | `snmp.in_errors.if3` | > 10 / 5 min | > 100 / 5 min | Problème physique ou lien saturé |
| Routeur | Erreurs sortantes Gi0/1 | `snmp.out_errors.if3` | > 5 | > 20 | Câble, port ou congestion |
| Routeur | Paquets rejetés sortants | `ip.out.discards` | > 50 / 5 min | > 200 / 5 min | Congestion, pertes pour les services |
| Routeur | Bande passante entrante Gi0/1 | `ifInUtilizationGi0_1` (calculé) | > 60 % sur 5 min | > 85 % sur 5 min | Lien saturé = Internet lent |
| Routeur | Trafic entrant VLAN 1 | `ifInUtilization.if7` | > 500 000 octets/s | > 2 000 000 octets/s | VLAN serveurs trop chargé |
| Routeur | Latence ICMP | `icmppingsec` | > 100 ms sur 5 min | > 300 ms ou délai dépassé | Internet lent ou en panne |
| Routeur | Perte de paquets ICMP | `icmppingloss[192.168.5.1]` | > 10 % | > 50 % | Qualité du lien dégradée |
| Routeur | Uptime | `snmp.sysUpTime` | < 1 h | < 5 min | Redémarrage imprévu |
| Serveurs | CPU (agent) | `system.cpu.util` | > 70 % | > 90 % | Performance des services |
| Serveurs | Espace disque `/` | `vfs.fs.size[/,pfree]` | < 20 % libre | < 10 % libre | Risque de panne |

### Exemples d'items

**Erreurs sortantes sur Gi0/1** : nombre de paquets que l'interface WAN a essayé d'envoyer mais
qui ont été perdus à cause d'une erreur (câble défectueux, congestion, port défaillant). Une
interface stable devrait rester à 0 : c'est un des meilleurs indicateurs d'un problème physique.

![Item erreurs sortantes](images/zabbix-item-erreurs-wan.png)

**Uptime du routeur** : depuis combien de temps le routeur fonctionne sans interruption. Une valeur
faible signifie un redémarrage récent (crash, coupure de courant, problème matériel).

![Item uptime](images/zabbix-item-uptime.png)

**Bande passante entrante en %** : la valeur brute (octets reçus sur Gi0/1, OID `1.3.6.1.2.1.2.2.1.10.3`)
sert à calculer un pourcentage, plus parlant pour un administrateur que des octets :

```
100 * change(//ifInUtilization.if3) * 8 / (60 * 1000000000)
```

(octets reçus en une minute, convertis en bits, divisés par la capacité du lien de 1 Gbit/s sur 60 secondes)

![Item calculé](images/zabbix-item-bande-passante-calculee.png)

### Limite à connaître : le compteur de 32 bits

L'OID utilisé (`ifInOctets`) est un compteur de 32 bits : après 4 294 967 296 octets, il repart à zéro.
Le calcul montre pourquoi c'est un problème sur un lien rapide :

| Vitesse réelle | Temps pour un tour complet du compteur | Avec une lecture par minute |
|---|---|---|
| 100 Mbit/s | environ 344 s | Mesure juste, sauf la minute où le compteur repart à zéro |
| 573 Mbit/s | 60 s | Limite : un tour entre deux lectures |
| 1 Gbit/s | environ 34 s | Mesure fausse : au moins un tour est perdu |

573 Mbit/s représentent 57 % d'un lien de 1 Gbit/s : les seuils de 60 % et 85 % tombent donc dans la
zone où la mesure n'est plus fiable. Pendant le test du laboratoire, le trafic est resté sous 100 Mbit/s
(voir le [tableau de bord Grafana](../06-dashboards-grafana/README.md#mon-tableau-de-bord)), donc dans la zone juste.

La [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863) demande des compteurs d'octets de **64 bits** pour
toute interface plus rapide que 20 Mbit/s :

| Mesure | Compteur 32 bits | Compteur 64 bits |
|---|---|---|
| Octets entrants | `1.3.6.1.2.1.2.2.1.10.3` (`ifInOctets`) | `1.3.6.1.2.1.31.1.1.1.6.3` (`ifHCInOctets`) |
| Octets sortants | `1.3.6.1.2.1.2.2.1.16.3` (`ifOutOctets`) | `1.3.6.1.2.1.31.1.1.1.10.3` (`ifHCOutOctets`) |

Il suffit de changer l'OID de l'item : la formule reste la même. Ces compteurs ne sont pas lisibles en
SNMPv1, mais ils le sont en SNMPv2c, la version utilisée ici.

> [!TIP]
> La formule suppose un lien de 1 Gbit/s. Si le port négocie 100 Mbit/s, un lien plein affiche seulement
> 10 % et aucune alerte ne sonne. Vérifier la vitesse réelle avec `show interfaces GigabitEthernet0/1`
> et mettre cette valeur dans la formule.

## Mes déclencheurs (partie Réseau et sécurité)

| Déclencheur | Sévérité | Expression |
|---|---|---|
| Nombre de connexions TCP élevé | Warning / High | High : `avg(/Webdingotemplate/tcp.established.count,5m)>100` |
| Taux élevé de paquets rejetés sortants | Warning / High | sur `ip.out.discards` |
| Saturation du lien entrant (inbound) | Warning / High | sur `snmp.in_bytes.if3` |
| Taux d'erreurs entrantes sur l'interface | Warning / High | sur `snmp.in_errors.if3` |

## Autres déclencheurs de l'équipe

| Déclencheur | Sévérité | Expression |
|---|---|---|
| Erreurs sortantes > 5 | Warning | `last(/Webdingotemplate/snmp.out_errors.if3)>5` |
| Erreurs sortantes > 20 | High | `last(/Webdingotemplate/snmp.out_errors.if3)>20` |
| Perte de paquets ICMP élevée | Warning | `last(/Webdingotemplate/icmppingloss[192.168.5.1])>10` |
| Perte de paquets ICMP très élevée | High | `last(/Webdingotemplate/icmppingloss[192.168.5.1])>50` |
| Redémarrage récent (uptime < 1 h) | Warning | `last(/Webdingotemplate/snmp.sysUpTime)<3600` |
| Redémarrage critique (uptime < 5 min) | High | `last(/Webdingotemplate/snmp.sysUpTime)<300` |
| Bande passante entrante > 60 % / 5 min | Warning | `avg(/Webdingotemplate/ifInUtilizationGi0_1,5m)>60` |
| Bande passante entrante > 85 % / 5 min | High | `avg(/Webdingotemplate/ifInUtilizationGi0_1,5m)>85` |
| Trafic entrant VLAN 1 | Warning | `last(/Webdingotemplate/ifInUtilization.if7)>500000` |
| Trafic entrant VLAN 1 | High | `last(/Webdingotemplate/ifInUtilization.if7)>2000000` |

> Les expressions ci-dessus ont été harmonisées avec les seuils justifiés (10 % et 50 % de perte,
> 60 % et 85 % de bande passante) : l'item de bande passante est déjà en pourcentage.

## Tests

Les déclencheurs ont été testés en provoquant la condition (par exemple en saturant le lien
entrant), puis en vérifiant le problème dans *Monitoring > Problems* : les alertes Warning,
puis High, apparaissent sur Routeur 1 et Routeur 2.

---

[← Précédent : 4. GLPI](../04-itsm-glpi/README.md) · [Sommaire](../README.md#documentation) · [Suivant : 6. Tableaux de bord Grafana →](../06-dashboards-grafana/README.md)
