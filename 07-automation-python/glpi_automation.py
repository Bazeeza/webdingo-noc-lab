#!/usr/bin/env python3
"""Zabbix -> GLPI : création automatique de tickets d'incident.

Lancé par une action Zabbix quand un déclencheur atteint la sévérité « High »
ou « Disaster ». Reçoit les données de l'alerte en arguments, s'authentifie à
l'API GLPI, calcule la priorité, crée le ticket assigné au groupe « Admins »
et ajoute une liste de tâches de diagnostic pour guider les techniciens.

Usage : glpi_automation.py <hôte> <déclencheur> <valeur> <sévérité>
"""
import sys
from datetime import datetime

import glpi_client as glpi

# Identifiants numériques dans le GLPI du laboratoire
DEFAULT_GROUP_ID = 1003      # groupe « Admins » : notifie toute l'équipe
DEFAULT_ENTITY_ID = 0        # entité racine
# Nom de l'hôte dans Zabbix -> numéro de l'équipement réseau dans l'inventaire.
# Un hôte absent d'ici donne un ticket sans équipement lié, jamais lié au mauvais.
INVENTORY_IDS = {"Routeur 1": 7}

TASK_TODO = 1                # état « À faire » d'une tâche GLPI

SEVERITY_TO_PRIORITY = {"Information": 1, "Warning": 2, "Average": 3, "High": 4, "Disaster": 5}


def determine_priority(severity):
    return SEVERITY_TO_PRIORITY.get(severity, 3)


def create_tasks(token, ticket_id, priority, hostname):
    if priority >= 4:
        tasks = [
            f"Vérifier les logs du routeur Cisco ({hostname}).",
            "Confirmer le statut des interfaces Gi0/1 (WAN) et Gi0/0 (trunk).",
            "Escalader l'incident à l'équipe de direction.",
        ]
    elif priority == 3:
        tasks = ["Analyser les tendances CPU / mémoire.", "Vérifier le taux de perte de paquets."]
    else:
        tasks = []
    # Le ticket existe déjà : une tâche refusée est signalée, mais n'est jamais une
    # erreur du script. Sinon, Zabbix relancerait le script et créerait un doublon.
    for content in tasks:
        try:
            resp = glpi.post(token, "TicketTask", {"input": {
                "tickets_id": ticket_id, "content": content, "state": TASK_TODO}})
        except glpi.ApiError as e:
            print(f"Tâche non créée (ticket n° {ticket_id}) : {e}")
            continue
        if resp.status_code != 201:
            print(f"Tâche non créée (ticket n° {ticket_id}, statut {resp.status_code}).")


def create_ticket(token, subject, body, severity, hostname):
    priority = determine_priority(severity)
    ticket = {
        "name": subject,
        "content": body,
        "status": 1,            # Nouveau
        "priority": priority,
        "type": 1,              # Incident
        "entities_id": DEFAULT_ENTITY_ID,
        "_groups_id_assign": DEFAULT_GROUP_ID,
    }
    if hostname in INVENTORY_IDS:
        ticket["items_id"] = {"NetworkEquipment": [INVENTORY_IDS[hostname]]}
    resp = glpi.post(token, "Ticket", {"input": ticket})
    if resp.status_code != 201:
        print(f"ÉCHEC de création du ticket (statut {resp.status_code}) : {resp.text}")
        return None
    ticket_id = resp.json().get("id")
    print(f"SUCCÈS : ticket GLPI n° {ticket_id} créé (groupe {DEFAULT_GROUP_ID}).")
    create_tasks(token, ticket_id, priority, hostname)
    return ticket_id


def main(argv):
    if len(argv) < 5:
        print(__doc__)
        return 1
    hostname, trigger_name, item_value, severity = argv[1:5]
    subject = f"ALERTE RÉSEAU : {hostname} - {trigger_name}"
    body = (f"Alerte Zabbix.\n\nSujet : {trigger_name}\nValeur : {item_value}\n"
            f"Sévérité : {severity}\nDate : {datetime.now():%Y-%m-%d %H:%M:%S}")

    token = glpi.open_session()
    if not token:
        return 1
    try:
        return 0 if create_ticket(token, subject, body, severity, hostname) else 1
    except glpi.ApiError as e:
        print(f"ÉCHEC de création du ticket : {e}")
        return 1
    finally:
        glpi.close_session(token)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
