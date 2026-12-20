# Sécurité

[![Français](https://img.shields.io/badge/Langue-Français-3fe0a0?style=for-the-badge)](SECURITY.md)
[![English](https://img.shields.io/badge/Language-English-2b9dff?style=for-the-badge)](SECURITY.en.md)

Ce dépôt documente un **laboratoire** : adresses privées, domaine fictif (`webdingo.ca`),
aucun service exposé sur Internet.

- Aucun secret n'est publié. Les configurations utilisent des valeurs `<À_REMPLACER>` et les
  scripts lisent leurs secrets dans des variables d'environnement (voir `.env.example`).
- À chaque push, la CI vérifie qu'aucun mot de passe, jeton, communauté SNMP ou clé privée
  n'a été commité.
- Le même contrôle refuse toute adresse courriel hors du domaine fictif du laboratoire (sauf le
  contact public ci-dessous) et toute adresse de VPN maillé (`100.64/10`).

## Signaler un problème

Si vous trouvez une information sensible ou une faille dans ce dépôt, merci de la signaler en
privé, pas dans une issue publique :

- [Signaler une vulnérabilité](https://github.com/Bazeeza/webdingo-noc-lab/security/advisories/new) (avis de sécurité privé GitHub)
- Courriel : info@bazeeza.ca
