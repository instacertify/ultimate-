"""The CRM page island stays on the Phase A DocTypes. No site is booted."""

import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PAGE = ROOT / "instacertify" / "instacertify_crm" / "page" / "insta_crm"
OVERVIEW = ROOT / "instacertify" / "crm" / "overview.py"
HOOKS = ROOT / "instacertify" / "hooks.py"


class TestCrmPageIsland(unittest.TestCase):
	def test_page_is_a_standard_frappe_ui_page(self):
		doc = json.loads((PAGE / "insta_crm.json").read_text(encoding="utf-8"))
		self.assertEqual(doc["doctype"], "Page")
		self.assertEqual(doc["type"], "Frappe UI")
		self.assertEqual(doc["name"], "insta-crm")
		self.assertEqual(doc["module"], "Instacertify CRM")
		self.assertEqual(doc["standard"], "Yes")
		self.assertNotIn("island", doc)
		roles = {row["role"] for row in doc["roles"]}
		self.assertEqual(roles, {"System Manager", "Instacertify Management", "Instacertify Sales"})
		entry = (PAGE / "insta_crm.island.js").read_text(encoding="utf-8")
		self.assertIn("mountVueIsland", entry)
		self.assertIn("insta_crm.vue", entry)

	def test_overview_reads_existing_records_and_skips_internal_notes(self):
		source = OVERVIEW.read_text(encoding="utf-8")
		self.assertIn("frappe.has_permission", source)
		self.assertIn("Certification Requirement", source)
		self.assertNotIn("internal_notes", source)
		self.assertNotIn("default_internal_cost", source)

	def test_hooks_stay_free_of_a_second_frontend_package(self):
		self.assertNotIn("frappe-ui", HOOKS.read_text(encoding="utf-8"))

	def test_screens_do_not_request_internal_notes_on_lists(self):
		leads = (PAGE / "CrmLeads.vue").read_text(encoding="utf-8")
		requirements = (PAGE / "CrmRequirements.vue").read_text(encoding="utf-8")
		self.assertNotIn("internal_notes", leads)
		self.assertIn('typeof loaded.internal_notes === "string"', requirements)
		self.assertIn('fields: ["name", "requirement_name"', requirements)
		list_call = requirements.split("loadBoard", 1)[1].split("loadOne", 1)[0]
		self.assertNotIn("internal_notes", list_call)
