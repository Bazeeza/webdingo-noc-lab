# 7. Automation and incident management (Python)

[![Français](https://img.shields.io/badge/Langue-Français-3fe0a0?style=for-the-badge)](README.md)
[![English](https://img.shields.io/badge/Language-English-2b9dff?style=for-the-badge)](README.en.md)

To meet the responsiveness requirements of WebDingo, an automation layer runs on a
dedicated virtual machine (`srv-python`, 192.168.5.16). It has two functions:
user synchronization and automatic incident management.

> [!NOTE]
> **Key points**
>
> - A *High* or *Disaster* trigger runs `glpi_automation.py`, which creates the GLPI ticket with its priority and its diagnostic tasks.
> - The AD users are imported into GLPI and attached to the group of their OU.
> - The email addresses in GLPI are forced to the `login_AD@webdingo.ca` format so that Zimbra delivers the alerts.
> - No secret in the code: the tokens and the AD account come from environment variables (`.env`, ignored by git).

## Alert flow

```mermaid
flowchart TB
    subgraph P1[Phase 1: detection]
      A[Step 1: router failure or threshold crossed] -- SNMP / ping --> B[Step 2: Zabbix server]
      B -- High or Disaster trigger --> C{Step 3: Python script}
    end
    subgraph P2[Phase 2: ticket and notification]
      C -- JSON REST API --> D[Step 4: GLPI server]
      D -- SMTP --> E[Step 5: Zimbra server]
      E -- email --> F[Step 6: network administrator]
    end
```

## Scripts

| Script | Role |
|---|---|
| [glpi_automation.py](glpi_automation.py) | Zabbix to GLPI gateway: creates the incident ticket |
| [import_ad_users.py](import_ad_users.py) | Imports the AD users into GLPI and creates the groups based on the OUs |
| [link_users_groups.py](link_users_groups.py) | Attaches each user to the group of their OU |
| [fix_emails.py](fix_emails.py) | Forces the `login_AD@webdingo.ca` email so that Zimbra delivers the alerts |
| [config.py](config.py), [glpi_client.py](glpi_client.py) | Settings (environment variables) and GLPI API access |

### glpi_automation.py

When a trigger reaches the *High* or *Disaster* severity, a Zabbix action runs the script
with 4 arguments: host, trigger name, value, severity. The script:

1. authenticates to the GLPI REST API (App-Token and User-Token);
2. converts the Zabbix severity into a GLPI priority (Warning = 2 ... Disaster = 5);
3. creates the incident ticket, assigned to the *Admins* group and linked to the router in the inventory
   (if the host is in `INVENTORY_IDS`);
4. adds diagnostic tasks based on the priority, for example "Vérifier les logs du routeur"
   (check the router logs), "Confirmer le statut des interfaces Gi0/1 et Gi0/0" (confirm the
   status of the Gi0/1 and Gi0/0 interfaces), "Escalader l'incident" (escalate the incident).

### AD synchronization

- **Import and linking**: AD is read over LDAP, the groups (Ventes, Marketing...) are created
  in GLPI and the users are added according to their OU.
- **Email correction**: every address in GLPI is forced to the
  `login_AD@webdingo.ca` format, which guarantees that the alerts reach Zimbra.

## Usage

```bash
cd 07-automation-python
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
cp ../.env.example ../.env      # puis remplir les jetons et le compte de service
set -a; . ../.env; set +a
python3 glpi_automation.py "Routeur 1" "Saturation du lien entrant" "92" "High"
```

The comment in the `cp` line means: then fill in the tokens and the service account.

> [!IMPORTANT]
> In `.env`, put the AD account in single quotes: `AD_USER='webdingo\svc-glpi'`. Without them, the
> shell removes the backslash and the account becomes `webdingosvc-glpi`. Same rule for a password
> that contains `$`, `#`, `\` or a space.

## Running the script from Zabbix

General procedure, based on the [Zabbix documentation](https://www.zabbix.com/documentation/current/en/manual/config/notifications/media/script),
when the script is installed on the Zabbix server. Zabbix passes **no environment variable** to alert
scripts: run directly, `glpi_automation.py` stops with "Variable d'environnement manquante" (missing
environment variable). A small intermediate script therefore loads the `.env` file:

```sh
#!/bin/sh
# glpi_ticket.sh, in the folder given by AlertScriptsPath (zabbix_server.conf)
set -a
. /opt/webdingo/.env
set +a
exec /opt/webdingo/07-automation-python/.venv/bin/python \
  /opt/webdingo/07-automation-python/glpi_automation.py "$@"
```

1. Make the script executable, and `.env` readable only by root and the `zabbix` group (`chmod 640`).
2. Create a *Script* media type named `glpi_ticket.sh`, with these four parameters, **in this order**:

   | Parameter | Content |
   |---|---|
   | `{HOST.NAME}` | Visible name of the host, the same as in `INVENTORY_IDS` |
   | `{EVENT.NAME}` | Name of the problem |
   | `{ITEM.VALUE}` | Value at the time of the alert |
   | `{EVENT.SEVERITY}` | Name of the severity |

3. Assign it to a Zabbix user, then to an action limited to the *High* and *Disaster* severities.
4. In high availability, install the same files on **both** nodes: the active node runs the script.

A return code other than 0 means "failure" to Zabbix, which tries again. The script therefore returns 1
only if the ticket was not created.

## Troubleshooting

| Message or symptom | Probable cause | What to do |
|---|---|---|
| `Variable d'environnement manquante : …` | `.env` not loaded or incomplete | Load `.env` before the script (see above) |
| `Erreur de connexion au serveur GLPI` | Server stopped, wrong address or firewall | Test `GLPI_URL` from the machine that runs the script |
| `Erreur d'authentification GLPI (statut 400)` or `401` | Wrong token or API disabled | Check both tokens and the API in the GLPI configuration |
| `ÉCHEC de création du ticket` | Rights of the API account | Read the GLPI message displayed after the status |
| Ticket created, but priority 3 | Severity name unknown to the script (names changed in Zabbix), or missing right in GLPI | Compare with `SEVERITY_TO_PRIORITY`, then check the right to change the priority |
| Ticket created without a device | Host missing from `INVENTORY_IDS`, or number that does not exist | Add the exact name of the Zabbix host and the number of the device in GLPI |
| Two tickets for the same alert | GLPI created the ticket, but its reply did not arrive within 15 seconds | Find out why GLPI is slow, close the duplicate |
| `ERREUR AD` with a correct password | `\` or `$` removed by the shell | Put the value in single quotes in `.env` |

> [!WARNING]
> The AD scripts open a simple LDAP session on port 389: the password of the service account travels
> **in clear text** on the network. Outside a lab, use LDAPS (port 636) with a verified certificate.

## Improvements made to the submitted code

- **No secret in the code**: the GLPI tokens and the AD account were written in clear text in
  every script; they now come from environment variables (`.env`, ignored by git).
- Shared code grouped (`config.py`, `glpi_client.py`) instead of being copied into 4 files.
- Timeout on every request, and TLS verification that can be enabled (`GLPI_VERIFY_TLS=1`).
- Fixed the entry point (`if __name__ == "__main__"`) and the indentation.
- `glpi_automation.py` tested against a simulated GLPI API: authentication, ticket, 3 tasks and
  session closing; it fails cleanly if the arguments or the tokens are wrong.

### Corrections after reading the GLPI code

GLPI silently ignores a field it does not know: the ticket is created, but something is missing.
The field names were therefore compared with the source code of GLPI 10.0.

| Problem | Effect | Correction |
|---|---|---|
| `groups_id_assign` is not read | Ticket without an assigned group | `_groups_id_assign` |
| `_items_id_common` is not in the code that was read | Ticket without a linked device | `items_id`: `{"NetworkEquipment": [7]}` |
| Every alert targeted device no. 7 | A failure of Routeur 2 pointed to Routeur 1 | `INVENTORY_IDS` table, by Zabbix host name |
| `tasktype` is not a column of the tasks | Value ignored | `state`: 1 (To do) |
| A network error while adding the tasks stopped the script | Zabbix runs the script again: second ticket | The error is displayed, the script ends with code 0 |
| For an existing user, the import kept the login instead of the number | Link to the group refused | Number read from the list of GLPI users |
| First name missing in AD | Invalid address `.nom@webdingo.ca` | `nom@webdingo.ca` |
| The GLPI replies were not read | "OK" displayed even after a refusal | Only status 201 counts as an addition |

> [!IMPORTANT]
> These corrections come from reading the code of GLPI 10.0 and are tested against a **simulated** API,
> not in the lab. With another version of GLPI, check a test ticket first. GLPI keeps the priority sent only if the API account has the right to change the priority;
> otherwise, it calculates it again from the urgency and the impact.

Sources: [Ticket.php](https://github.com/glpi-project/glpi/blob/10.0/bugfixes/src/Ticket.php),
[CommonITILObject.php](https://github.com/glpi-project/glpi/blob/10.0/bugfixes/src/CommonITILObject.php) and
[REST API documentation](https://github.com/glpi-project/glpi/blob/10.0/bugfixes/apirest.md).

## Tests

GLPI and Active Directory are simulated ([simulation.py](tests/simulation.py)): there is no server and no
package to install. From the root of the repository:

```bash
python3 -m unittest discover -s 07-automation-python/tests -v
```

The [13 tests](tests/test_automation.py) cover the creation of the ticket, the number of tasks by severity,
the refusals and failures of GLPI, then the import, the links and the e-mails. The CI runs them on every push.

---

[← Previous: 6. Grafana dashboards](../06-dashboards-grafana/README.en.md) · [Contents](../README.en.md#documentation) · [Next: Incident runbooks →](../08-runbooks/README.en.md)
