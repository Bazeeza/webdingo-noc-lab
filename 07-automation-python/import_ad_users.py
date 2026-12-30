#!/usr/bin/env python3
"""Importation Active Directory -> GLPI.

Se connecte au contrôleur de domaine en LDAP, lit les utilisateurs et leur
unité d'organisation (OU), puis crée dans GLPI les comptes et les groupes
correspondants. Évite la saisie manuelle de centaines de comptes.
"""
import re

from ldap3 import ALL, SIMPLE, Connection, Server
from unidecode import unidecode

import config
import glpi_client as glpi

GROUPS_CACHE = {}
USERS_CACHE = {}


def load_existing_groups(token):
    resp = glpi.get(token, "Group?range=0-500")
    if resp.status_code in (200, 206):
        for grp in resp.json():
            GROUPS_CACHE[grp["name"]] = grp["id"]
    print(f" [INFO] {len(GROUPS_CACHE)} groupes existants chargés en cache.")


def load_existing_users(token):
    resp = glpi.get(token, "User?range=0-5000")
    if resp.status_code in (200, 206):
        for user in resp.json():
            USERS_CACHE[user["name"]] = user["id"]
    print(f" [INFO] {len(USERS_CACHE)} utilisateurs existants chargés en cache.")


def get_group_id(token, group_name):
    if group_name in GROUPS_CACHE:
        return GROUPS_CACHE[group_name]
    print(f"   + Nouveau groupe détecté : création de '{group_name}'...")
    resp = glpi.post(token, "Group", {"input": {"name": group_name}})
    if resp.status_code == 201:
        GROUPS_CACHE[group_name] = resp.json()["id"]
        return GROUPS_CACHE[group_name]
    print(f"   [!] Groupe '{group_name}' refusé par GLPI (statut {resp.status_code}).")
    return None


def build_email(firstname, lastname):
    """Courriel prenom.nom@domaine, sans accents ni espaces (nom@domaine sans prénom)."""
    parts = [unidecode(part.lower().replace(" ", "")) for part in (firstname, lastname)]
    return f"{'.'.join(part for part in parts if part)}@{config.AD_DOMAIN}"


def get_or_create_user(token, user):
    """Renvoie le numéro GLPI de l'utilisateur, ou None si GLPI refuse la création."""
    login = user["name"]
    existing = USERS_CACHE.get(login) or USERS_CACHE.get(f"{login}@{config.AD_DOMAIN}")  # login simple ou UPN
    if existing:
        return existing

    print(f"   + Création utilisateur : {login}")
    resp = glpi.post(token, "User", {"input": {
        "name": login,
        "realname": user["lastname"],
        "firstname": user["firstname"],
        "is_active": 1,
    }})
    if resp.status_code != 201:
        print(f"   [!] Utilisateur {login} refusé par GLPI (statut {resp.status_code}).")
        return None
    USERS_CACHE[login] = resp.json()["id"]
    glpi.post(token, "UserEmail", {"input": {
        "users_id": USERS_CACHE[login], "email": user["email"], "is_default": 1}})
    return USERS_CACHE[login]


def main():
    config.require_ad()
    print("--- Importation AD -> GLPI ---")
    try:
        conn = Connection(Server(config.AD_SERVER_IP, get_info=ALL), user=config.AD_USER,
                          password=config.AD_PASSWORD, authentication=SIMPLE, auto_bind=True)
    except Exception as e:
        print(f"ERREUR AD : {e}")
        return

    token = glpi.open_session()
    if not token:
        return
    load_existing_groups(token)
    load_existing_users(token)

    conn.search(config.AD_BASE_DN, "(&(objectClass=user)(objectCategory=person)(sn=*))",
                attributes=["sAMAccountName", "sn", "givenName", "distinguishedName"])
    count = 0
    linked = 0
    for entry in conn.entries:
        login = str(entry.sAMAccountName)
        if login.endswith("$") or login in config.SKIP_ACCOUNTS:
            continue
        lastname = str(entry.sn)
        firstname = str(entry.givenName) if entry.givenName else ""

        group_name = "Utilisateurs AD"
        match = re.search(r"OU=([^,]+)", str(entry.distinguishedName))
        if match:
            group_name = match.group(1)
            if group_name in config.SKIP_OUS:
                continue

        group_id = get_group_id(token, group_name)
        user_id = get_or_create_user(token, {"name": login, "lastname": lastname, "firstname": firstname,
                                             "email": build_email(firstname, lastname)})
        if user_id and group_id:
            count += 1
            # GLPI refuse une liaison qui existe déjà : seules les nouvelles donnent 201
            resp = glpi.post(token, "Group_User", {"input": {"users_id": user_id, "groups_id": group_id}})
            if resp.status_code == 201:
                linked += 1

    glpi.close_session(token)
    print(f"\n--- Terminé ! {count} utilisateurs traités, {linked} nouvelles liaisons à un groupe. ---")


if __name__ == "__main__":
    main()
