"""Tests des scripts d'automatisation, sans serveur ni paquet à installer.

Depuis la racine du dépôt :
    python3 -m unittest discover -s 07-automation-python/tests -v
"""
import contextlib
import io
import unittest

import simulation  # à importer avant les scripts
from simulation import FakeConnection, FakeGlpi, account, install

import fix_emails
import glpi_automation
import import_ad_users
import link_users_groups


def run(function, *args):
    """Lance une fonction ; renvoie son résultat et ce qu'elle a affiché."""
    output = io.StringIO()
    with contextlib.redirect_stdout(output):
        result = function(*args)
    return result, output.getvalue()


def alert(host="Routeur 1", severity="High"):
    return ["glpi_automation.py", host, "Saturation du lien entrant", "92", severity]


class TicketTest(unittest.TestCase):

    def test_high_alert_creates_an_assigned_ticket(self):
        glpi = install(FakeGlpi())
        code, _ = run(glpi_automation.main, alert())
        self.assertEqual(code, 0)
        ticket = glpi.inputs("Ticket")[0]
        self.assertEqual(ticket["name"], "ALERTE RÉSEAU : Routeur 1 - Saturation du lien entrant")
        self.assertEqual(ticket["priority"], 4)
        self.assertEqual(ticket["_groups_id_assign"], glpi_automation.DEFAULT_GROUP_ID)
        self.assertEqual(ticket["items_id"], {"NetworkEquipment": [7]})
        self.assertTrue(glpi.closed)

    def test_other_host_is_never_linked_to_router_1(self):
        glpi = install(FakeGlpi())
        run(glpi_automation.main, alert(host="Routeur 2"))
        self.assertNotIn("items_id", glpi.inputs("Ticket")[0])
        self.assertIn("Routeur 2", glpi.inputs("TicketTask")[0]["content"])

    def test_number_of_tasks_follows_the_severity(self):
        for severity, expected in (("Disaster", 3), ("High", 3), ("Average", 2), ("Warning", 0)):
            with self.subTest(severity=severity):
                glpi = install(FakeGlpi())
                run(glpi_automation.main, alert(severity=severity))
                tasks = glpi.inputs("TicketTask")
                self.assertEqual(len(tasks), expected)
                self.assertTrue(all(task["state"] == glpi_automation.TASK_TODO for task in tasks))

    def test_refused_ticket_is_an_error(self):
        glpi = install(FakeGlpi())
        glpi.refused["Ticket"] = 400
        code, output = run(glpi_automation.main, alert())
        self.assertEqual(code, 1)
        self.assertIn("ÉCHEC", output)
        self.assertEqual(glpi.inputs("TicketTask"), [])
        self.assertTrue(glpi.closed)

    def test_unreachable_glpi_is_an_error_without_traceback(self):
        glpi = install(FakeGlpi())
        glpi.unreachable.add("Ticket")
        code, output = run(glpi_automation.main, alert())
        self.assertEqual(code, 1)
        self.assertIn("délai dépassé", output)

    def test_failed_tasks_do_not_make_zabbix_retry(self):
        # Code 1 = Zabbix relance le script = deuxième ticket pour la même panne
        for failure in ("refused", "unreachable"):
            with self.subTest(failure=failure):
                glpi = install(FakeGlpi())
                if failure == "refused":
                    glpi.refused["TicketTask"] = 400
                else:
                    glpi.unreachable.add("TicketTask")
                code, output = run(glpi_automation.main, alert())
                self.assertEqual(code, 0)
                self.assertEqual(output.count("Tâche non créée"), 3)

    def test_bad_token_or_missing_argument(self):
        glpi = install(FakeGlpi())
        glpi.login_status = 401
        self.assertEqual(run(glpi_automation.main, alert())[0], 1)
        self.assertEqual(run(glpi_automation.main, alert()[:3])[0], 1)
        self.assertEqual(glpi.created, [])


class ActiveDirectoryTest(unittest.TestCase):

    def setUp(self):
        for cache in (import_ad_users.GROUPS_CACHE, import_ad_users.USERS_CACHE,
                      link_users_groups.USERS, link_users_groups.GROUPS, fix_emails.USERS):
            cache.clear()
        FakeConnection.accounts = [
            account("employe1", "Tremblay", "Élise", "Ventes"),
            account("POSTE-01$", "Poste", None, "Ventes"),
            account("Administrateur", "Admin", None, "Informatique"),
        ]

    def test_new_user_group_email_and_link(self):
        glpi = install(FakeGlpi())
        _, output = run(import_ad_users.main)
        self.assertEqual([g["name"] for g in glpi.inputs("Group")], ["Ventes"])
        self.assertEqual([u["name"] for u in glpi.inputs("User")], ["employe1"])
        self.assertEqual(glpi.inputs("UserEmail")[0]["email"], "elise.tremblay@webdingo.ca")
        self.assertEqual(glpi.inputs("Group_User"), [{"users_id": 502, "groups_id": 501}])
        self.assertIn("1 utilisateurs traités, 1 nouvelles liaisons", output)

    def test_existing_user_is_linked_by_number_not_by_login(self):
        for name in ("employe1", "employe1@webdingo.ca"):
            with self.subTest(name=name):
                self.setUp()
                glpi = install(FakeGlpi(users=[{"name": name, "id": 42}], groups=[{"name": "Ventes", "id": 9}]))
                run(import_ad_users.main)
                self.assertEqual(glpi.inputs("User"), [])
                self.assertEqual(glpi.inputs("Group_User"), [{"users_id": 42, "groups_id": 9}])

    def test_link_that_exists_is_not_counted_as_new(self):
        glpi = install(FakeGlpi(users=[{"name": "employe1", "id": 42}], groups=[{"name": "Ventes", "id": 9}]))
        glpi.refused["Group_User"] = 400
        _, output = run(import_ad_users.main)
        self.assertIn("1 utilisateurs traités, 0 nouvelles liaisons", output)

    def test_email_without_first_name(self):
        self.assertEqual(import_ad_users.build_email("", "De La Tour"), "delatour@webdingo.ca")
        self.assertEqual(import_ad_users.build_email("Jean Marc", "Côté"), "jeanmarc.cote@webdingo.ca")

    def test_link_script_skips_computers_and_administrator(self):
        glpi = install(FakeGlpi(
            users=[{"name": "employe1", "id": 42}, {"name": "Administrateur", "id": 2}, {"name": "POSTE-01$", "id": 3}],
            groups=[{"name": "Ventes", "id": 9}, {"name": "Informatique", "id": 10}]))
        run(link_users_groups.main)
        self.assertEqual(glpi.inputs("Group_User"), [{"users_id": 42, "groups_id": 9}])

    def test_email_script_reports_what_really_changed(self):
        users = [{"name": "employe1", "id": 42}]
        glpi = install(FakeGlpi(users=users))
        _, output = run(fix_emails.main)
        self.assertEqual(glpi.inputs("UserEmail")[0]["email"], "employe1@webdingo.ca")
        self.assertIn("1 courriels ajoutés", output)

        glpi = install(FakeGlpi(users=users))
        glpi.refused["UserEmail"] = 400
        _, output = run(fix_emails.main)
        self.assertIn("0 courriels ajoutés", output)


if __name__ == "__main__":
    unittest.main()
