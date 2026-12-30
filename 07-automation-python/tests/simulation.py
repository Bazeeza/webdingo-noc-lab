"""API GLPI et Active Directory simulés : les tests n'ont besoin d'aucun serveur.

Importer ce module AVANT les scripts : il remplace requests, ldap3 et unidecode
par de petites imitations, donc aucun paquet à installer pour lancer les tests.
"""
import os
import pathlib
import sys
import types
import unicodedata

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

BASE_URL = "http://glpi.test/apirest.php/"
os.environ.update({
    "GLPI_URL": BASE_URL,
    "GLPI_APP_TOKEN": "app",
    "GLPI_USER_TOKEN": "user",
    "GLPI_VERIFY_TLS": "1",
    "AD_SERVER_IP": "192.168.5.50",
    "AD_DOMAIN": "webdingo.ca",
    "AD_BASE_DN": "DC=webdingo,DC=ca",
    "AD_USER": "svc",
    "AD_PASSWORD": "test",
})


class NetworkError(Exception):
    """Tient la place de requests.RequestException."""


class Response:
    def __init__(self, status_code, body=None):
        self.status_code = status_code
        self.body = body
        self.text = str(body)

    def json(self):
        return self.body


class FakeGlpi:
    """Garde les requêtes reçues et répond comme l'API REST de GLPI (201 à la création)."""

    def __init__(self, users=None, groups=None):
        self.lists = {"User": users or [], "Group": groups or []}
        self.created = []           # (type, contenu de "input")
        self.refused = {}           # type -> statut à renvoyer au lieu de 201
        self.unreachable = set()    # types dont la création donne une erreur réseau
        self.login_status = 200
        self.closed = False
        self.next_id = 500

    def get(self, url, **_):
        path = url[len(BASE_URL):]
        if path == "initSession":
            return Response(self.login_status, {"session_token": "session"})
        if path == "killSession":
            self.closed = True
            return Response(200)
        return Response(200, self.lists[path.split("?")[0]])

    def post(self, url, json=None, **_):
        kind = url[len(BASE_URL):]
        if kind in self.unreachable:
            raise NetworkError("délai dépassé")
        self.created.append((kind, json["input"]))
        if kind in self.refused:
            return Response(self.refused[kind], ["ERROR_GLPI_ADD"])
        self.next_id += 1
        return Response(201, {"id": self.next_id})

    def inputs(self, kind):
        return [content for name, content in self.created if name == kind]


class FakeConnection:
    """Tient la place de ldap3.Connection ; les comptes sont dans FakeConnection.accounts."""
    accounts = []

    def __init__(self, *_, **__):
        self.entries = []

    def search(self, *_, **__):
        self.entries = list(self.accounts)


def account(login, sn, given_name, ou):
    return types.SimpleNamespace(
        sAMAccountName=login, sn=sn, givenName=given_name,
        distinguishedName=f"CN={login},OU={ou},DC=webdingo,DC=ca")


def without_accents(text):
    return unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode("ascii")


fake_requests = types.ModuleType("requests")
fake_requests.RequestException = NetworkError
sys.modules["requests"] = fake_requests

fake_ldap3 = types.ModuleType("ldap3")
fake_ldap3.ALL = "ALL"
fake_ldap3.SIMPLE = "SIMPLE"
fake_ldap3.Connection = FakeConnection
fake_ldap3.Server = lambda *_, **__: None
sys.modules["ldap3"] = fake_ldap3

fake_unidecode = types.ModuleType("unidecode")
fake_unidecode.unidecode = without_accents
sys.modules["unidecode"] = fake_unidecode


def install(glpi):
    """Branche les scripts sur cette instance de FakeGlpi."""
    fake_requests.get = glpi.get
    fake_requests.post = glpi.post
    return glpi
