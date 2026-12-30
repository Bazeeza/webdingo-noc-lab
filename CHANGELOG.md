# Journal des modifications

[![Français](https://img.shields.io/badge/Langue-Français-3fe0a0?style=for-the-badge)](CHANGELOG.md)
[![English](https://img.shields.io/badge/Language-English-2b9dff?style=for-the-badge)](CHANGELOG.en.md)

## Non publié

- Réseau : `Test-HsrpPair.ps1` vérifie que les deux routeurs et le switch concordent (27 tests Pester, lancés en CI).
- Réseau : page sur les limites de la redondance (IP SLA, délai au retour, authentification HSRP, SNMPv3), non testée en laboratoire.
- Automatisation : noms des champs envoyés à GLPI corrigés (groupe assigné, équipement lié, état des tâches), et aucun ticket en double quand une tâche échoue.
- Automatisation : un hôte autre que Routeur 1 n'est plus lié à l'équipement de Routeur 1.
- Automatisation : utilisateurs GLPI existants liés par leur numéro, adresse valide sans prénom, messages fidèles aux réponses de GLPI.
- Automatisation : 13 tests avec GLPI et l'Active Directory simulés, lancés en CI ; procédure Zabbix et dépannage.
- Automatisation : compte AD à mettre entre guillemets simples dans `.env`, pour garder la barre oblique inverse.
- Supervision : limite des compteurs de 32 bits, contrôle de la haute disponibilité et effet de la liste d'accès SNMP.
- Runbooks : fiches 9 (alerte *High* sans ticket) et 10 (Zabbix ne collecte plus).
- CI : la détection de secrets refuse aussi les adresses courriel hors du domaine fictif du laboratoire (sauf le contact public) et les adresses de VPN maillé (`100.64/10`).

## 1.0.0 (2026-11-22)

Première publication du projet intégrateur.

- Réseau Cisco redondant : deux routeurs HSRP avec suivi du lien Internet, VLAN, NAT, SNMP restreint.
- Services : Active Directory, DNS, DHCP, messagerie Zimbra, GLPI.
- Supervision : Zabbix en haute disponibilité, métriques et seuils justifiés, tableaux de bord Grafana.
- Automatisation : tickets GLPI créés par Zabbix, synchronisation AD vers GLPI.
- Runbooks d'incident et plan de tests de bascule HSRP.
- CI : compilation Python, détection de secrets, liens Markdown.

Différences avec le rendu d'origine : secrets retirés, relais DHCP et passerelle HSRP corrigés,
adresses harmonisées avec les captures, scripts restructurés.
