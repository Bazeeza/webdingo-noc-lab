# 7. Automatisation et gestion des incidents (Python)

[![Français](https://img.shields.io/badge/Langue-Français-3fe0a0?style=for-the-badge)](README.md)
[![English](https://img.shields.io/badge/Language-English-2b9dff?style=for-the-badge)](README.en.md)

Pour répondre aux exigences de réactivité de WebDingo, une couche d'automatisation tourne sur
une machine virtuelle dédiée (`srv-python`, 192.168.5.16). Elle assure deux fonctions :
la synchronisation des utilisateurs et la gestion automatique des incidents.

> [!NOTE]
> **Points clés**
>
> - Un déclencheur *High* ou *Disaster* lance `glpi_automation.py`, qui crée le ticket GLPI avec sa priorité et ses tâches de diagnostic.
> - Les utilisateurs AD sont importés dans GLPI et rattachés au groupe de leur OU.
> - Les courriels dans GLPI sont forcés au format `login_AD@webdingo.ca` pour que Zimbra livre les alertes.
> - Aucun secret dans le code : les jetons et le compte AD viennent de variables d'environnement (`.env`, ignoré par git).

## Flux d'une alerte

```mermaid
flowchart TB
    subgraph P1[Phase 1 : détection]
      A[Étape 1 : routeur en panne ou seuil dépassé] -- SNMP / ping --> B[Étape 2 : serveur Zabbix]
      B -- déclencheur High ou Disaster --> C{Étape 3 : script Python}
    end
    subgraph P2[Phase 2 : ticket et notification]
      C -- API REST JSON --> D[Étape 4 : serveur GLPI]
      D -- SMTP --> E[Étape 5 : serveur Zimbra]
      E -- courriel --> F[Étape 6 : administrateur réseau]
    end
```

## Scripts

| Script | Rôle |
|---|---|
| [glpi_automation.py](glpi_automation.py) | Passerelle Zabbix vers GLPI : crée le ticket d'incident |
| [import_ad_users.py](import_ad_users.py) | Importe les utilisateurs AD dans GLPI et crée les groupes d'après les OU |
| [link_users_groups.py](link_users_groups.py) | Rattache chaque utilisateur au groupe de son OU |
| [fix_emails.py](fix_emails.py) | Force le courriel `login_AD@webdingo.ca` pour que Zimbra livre les alertes |
| [config.py](config.py), [glpi_client.py](glpi_client.py) | Paramètres (variables d'environnement) et accès à l'API GLPI |

### glpi_automation.py

Quand un déclencheur atteint la sévérité *High* ou *Disaster*, une action Zabbix lance le script
avec 4 arguments : hôte, nom du déclencheur, valeur, sévérité. Le script :

1. s'authentifie à l'API REST de GLPI (App-Token et User-Token) ;
2. convertit la sévérité Zabbix en priorité GLPI (Warning = 2 … Disaster = 5) ;
3. crée le ticket d'incident, assigné au groupe *Admins* et lié au routeur dans l'inventaire ;
4. ajoute des tâches de diagnostic selon la priorité, par exemple « Vérifier les logs du routeur »,
   « Confirmer le statut des interfaces Gi0/1 et Gi0/0 », « Escalader l'incident ».

### Synchronisation AD

- **Importation et liaison** : lecture de l'AD en LDAP, création des groupes (Ventes, Marketing…)
  dans GLPI et ajout des utilisateurs selon leur OU.
- **Correction des courriels** : chaque adresse dans GLPI est forcée au format
  `login_AD@webdingo.ca`, ce qui garantit que les alertes arrivent dans Zimbra.

## Utilisation

```bash
cd 07-automation-python
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
cp ../.env.example ../.env      # puis remplir les jetons et le compte de service
set -a; . ../.env; set +a
python3 glpi_automation.py "Routeur 1" "Saturation du lien entrant" "92" "High"
```

## Améliorations apportées au code du rendu

- **Aucun secret dans le code** : les jetons GLPI et le compte AD étaient écrits en clair dans
  chaque script ; ils viennent maintenant de variables d'environnement (`.env`, ignoré par git).
- Code commun regroupé (`config.py`, `glpi_client.py`) au lieu d'être copié dans 4 fichiers.
- Délai maximal sur chaque requête, et vérification TLS activable (`GLPI_VERIFY_TLS=1`).
- Correction du point d'entrée (`if __name__ == "__main__"`) et de l'indentation.
- `glpi_automation.py` testé contre une API GLPI simulée : authentification, ticket, 3 tâches et
  fermeture de session ; il échoue proprement si les arguments ou les jetons sont mauvais.

---

[← Précédent : 6. Tableaux de bord Grafana](../06-dashboards-grafana/README.md) · [Sommaire](../README.md#documentation) · [Suivant : Runbooks d'incident →](../08-runbooks/README.md)
