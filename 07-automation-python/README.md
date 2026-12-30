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
3. crée le ticket d'incident, assigné au groupe *Admins* et lié au routeur dans l'inventaire
   (si l'hôte est dans `INVENTORY_IDS`) ;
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

> [!IMPORTANT]
> Dans `.env`, mettre le compte AD entre guillemets simples : `AD_USER='webdingo\svc-glpi'`. Sans eux, le
> shell retire la barre oblique inverse et le compte devient `webdingosvc-glpi`. Même règle pour un mot de
> passe qui contient `$`, `#`, `\` ou une espace.

## Lancer le script depuis Zabbix

Procédure générale, d'après la [documentation de Zabbix](https://www.zabbix.com/documentation/current/en/manual/config/notifications/media/script),
quand le script est installé sur le serveur Zabbix. Zabbix ne transmet **aucune variable d'environnement** aux
scripts d'alerte : lancé directement, `glpi_automation.py` s'arrête avec « Variable d'environnement
manquante ». Un petit script intermédiaire charge donc le fichier `.env` :

```sh
#!/bin/sh
# glpi_ticket.sh, dans le dossier indiqué par AlertScriptsPath (zabbix_server.conf)
set -a
. /opt/webdingo/.env
set +a
exec /opt/webdingo/07-automation-python/.venv/bin/python \
  /opt/webdingo/07-automation-python/glpi_automation.py "$@"
```

1. Rendre le script exécutable, et `.env` lisible seulement par root et le groupe `zabbix` (`chmod 640`).
2. Créer un type de média *Script* nommé `glpi_ticket.sh`, avec ces quatre paramètres, **dans cet ordre** :

   | Paramètre | Contenu |
   |---|---|
   | `{HOST.NAME}` | Nom visible de l'hôte, le même que dans `INVENTORY_IDS` |
   | `{EVENT.NAME}` | Nom du problème |
   | `{ITEM.VALUE}` | Valeur au moment de l'alerte |
   | `{EVENT.SEVERITY}` | Nom de la sévérité |

3. L'associer à un utilisateur Zabbix, puis à une action limitée aux sévérités *High* et *Disaster*.
4. En haute disponibilité, installer les mêmes fichiers sur les **deux** nœuds : c'est le nœud actif qui lance le script.

Un code de retour différent de 0 veut dire « échec » pour Zabbix, qui réessaie. Le script renvoie donc 1
seulement si le ticket n'a pas été créé.

## Dépannage

| Message ou symptôme | Cause probable | Quoi faire |
|---|---|---|
| `Variable d'environnement manquante : …` | `.env` non chargé ou incomplet | Charger `.env` avant le script (voir plus haut) |
| `Erreur de connexion au serveur GLPI` | Serveur arrêté, mauvaise adresse ou pare-feu | Tester `GLPI_URL` depuis la machine qui lance le script |
| `Erreur d'authentification GLPI (statut 400)` ou `401` | Jeton faux ou API désactivée | Vérifier les deux jetons et l'API dans la configuration de GLPI |
| `ÉCHEC de création du ticket` | Droits du compte de l'API | Lire le message de GLPI affiché après le statut |
| Ticket créé, mais priorité 3 | Nom de sévérité inconnu du script (noms modifiés dans Zabbix), ou droit manquant dans GLPI | Comparer avec `SEVERITY_TO_PRIORITY`, puis vérifier le droit de changer la priorité |
| Ticket créé sans équipement | Hôte absent de `INVENTORY_IDS`, ou numéro inexistant | Ajouter le nom exact de l'hôte Zabbix et le numéro de l'équipement dans GLPI |
| Deux tickets pour la même alerte | GLPI a créé le ticket, mais sa réponse n'est pas arrivée avant 15 secondes | Chercher pourquoi GLPI est lent, fermer le doublon |
| `ERREUR AD` avec un mot de passe juste | `\` ou `$` retiré par le shell | Mettre la valeur entre guillemets simples dans `.env` |

> [!WARNING]
> Les scripts AD ouvrent une session LDAP simple sur le port 389 : le mot de passe du compte de service
> circule **en clair** sur le réseau. Hors d'un laboratoire, utiliser LDAPS (port 636) avec un certificat vérifié.

## Améliorations apportées au code du rendu

- **Aucun secret dans le code** : les jetons GLPI et le compte AD étaient écrits en clair dans
  chaque script ; ils viennent maintenant de variables d'environnement (`.env`, ignoré par git).
- Code commun regroupé (`config.py`, `glpi_client.py`) au lieu d'être copié dans 4 fichiers.
- Délai maximal sur chaque requête, et vérification TLS activable (`GLPI_VERIFY_TLS=1`).
- Correction du point d'entrée (`if __name__ == "__main__"`) et de l'indentation.
- `glpi_automation.py` testé contre une API GLPI simulée : authentification, ticket, 3 tâches et
  fermeture de session ; il échoue proprement si les arguments ou les jetons sont mauvais.

### Corrections après lecture du code de GLPI

GLPI ignore sans erreur un champ qu'il ne connaît pas : le ticket est créé, mais il manque quelque chose.
Les noms de champs ont donc été comparés avec le code source de GLPI 10.0.

| Problème | Effet | Correction |
|---|---|---|
| `groups_id_assign` n'est pas lu | Ticket sans groupe assigné | `_groups_id_assign` |
| `_items_id_common` ne figure pas dans le code lu | Ticket sans équipement lié | `items_id` : `{"NetworkEquipment": [7]}` |
| Toute alerte visait l'équipement n° 7 | Une panne de Routeur 2 pointait vers Routeur 1 | Table `INVENTORY_IDS`, par nom d'hôte Zabbix |
| `tasktype` n'est pas une colonne des tâches | Valeur ignorée | `state` : 1 (À faire) |
| Une erreur réseau pendant l'ajout des tâches arrêtait le script | Zabbix relance le script : deuxième ticket | L'erreur est affichée, le script finit avec le code 0 |
| Pour un utilisateur existant, l'importation gardait son login au lieu de son numéro | Liaison au groupe refusée | Numéro lu dans la liste des utilisateurs GLPI |
| Prénom absent dans l'AD | Adresse invalide `.nom@webdingo.ca` | `nom@webdingo.ca` |
| Les réponses de GLPI n'étaient pas lues | « OK » affiché même après un refus | Seul le statut 201 compte comme un ajout |

> [!IMPORTANT]
> Ces corrections viennent d'une lecture du code de GLPI 10.0 et sont testées contre une API **simulée**,
> pas dans le laboratoire. Avec une autre version de GLPI, vérifier d'abord un ticket de test. GLPI garde la priorité envoyée seulement si le compte de l'API a le droit de changer la
> priorité ; sinon, il la recalcule à partir de l'urgence et de l'impact.

Sources : [Ticket.php](https://github.com/glpi-project/glpi/blob/10.0/bugfixes/src/Ticket.php),
[CommonITILObject.php](https://github.com/glpi-project/glpi/blob/10.0/bugfixes/src/CommonITILObject.php) et
[documentation de l'API REST](https://github.com/glpi-project/glpi/blob/10.0/bugfixes/apirest.md).

## Tests

GLPI et l'Active Directory sont simulés ([simulation.py](tests/simulation.py)) : il n'y a ni serveur, ni
paquet à installer. Depuis la racine du dépôt :

```bash
python3 -m unittest discover -s 07-automation-python/tests -v
```

Les [13 tests](tests/test_automation.py) couvrent la création du ticket, le nombre de tâches selon la
sévérité, les refus et les pannes de GLPI, puis l'importation, les liaisons et les courriels. La CI les lance à chaque push.

---

[← Précédent : 6. Tableaux de bord Grafana](../06-dashboards-grafana/README.md) · [Sommaire](../README.md#documentation) · [Suivant : Runbooks d'incident →](../08-runbooks/README.md)
