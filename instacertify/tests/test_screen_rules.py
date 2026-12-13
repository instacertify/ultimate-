"""Screen checks for the CRM page. No site is booted."""

import unittest
from pathlib import Path

from instacertify.crm_rules import (
	LEAD_STATUSES,
	DuplicateLeadEmail,
	InactiveLeadSource,
	LeadIdentityRequired,
	LeadSourceMissing,
	LeadStatusInvalid,
	check_lead_submission,
	child_rows_for_save,
	follow_up_report,
	lead_source_write_allowed,
	reopen_children,
	requirement_report,
	status_change_plan,
)

ROOT = Path(__file__).resolve().parents[2]
PAGE = ROOT / "instacertify" / "instacertify_crm" / "page" / "insta_crm"
CRM = ROOT / "instacertify" / "crm"


class TestLeadSourceWrite(unittest.TestCase):
	def test_sales_cannot_change_a_lead_source(self):
		self.assertFalse(lead_source_write_allowed(["Instacertify Sales"]))
		self.assertFalse(lead_source_write_allowed([]))

	def test_management_and_system_manager_can_change_a_lead_source(self):
		self.assertTrue(lead_source_write_allowed(["Instacertify Management"]))
		self.assertTrue(lead_source_write_allowed(["System Manager"]))
		self.assertTrue(lead_source_write_allowed(["Instacertify Sales", "Instacertify Management"]))


class TestLeadForm(unittest.TestCase):
	def test_missing_identity_is_rejected(self):
		with self.assertRaises(LeadIdentityRequired):
			check_lead_submission(
				{"status": "Lead"},
				source_row=None,
				other_leads_with_email=[],
				duplication_allowed=False,
			)

	def test_inactive_and_missing_sources_are_rejected(self):
		with self.assertRaises(InactiveLeadSource):
			check_lead_submission(
				{"first_name": "Asha", "status": "Lead", "insta_lead_source": "Walk-in"},
				source_row={"active": 0},
				other_leads_with_email=[],
				duplication_allowed=False,
			)
		with self.assertRaises(LeadSourceMissing):
			check_lead_submission(
				{"company_name": "Acme", "status": "Open", "insta_lead_source": "Missing"},
				source_row=None,
				other_leads_with_email=[],
				duplication_allowed=True,
			)

	def test_duplicate_email_is_rejected_unless_duplication_is_allowed(self):
		values = {"email_id": "ada@example.com", "status": "Lead", "first_name": "Ada"}
		with self.assertRaises(DuplicateLeadEmail):
			check_lead_submission(values, None, ["CRM-LEAD-2026-00001"], False)
		check_lead_submission(values, None, ["CRM-LEAD-2026-00001"], True)
		check_lead_submission(values, None, [], False)

	def test_invalid_status_is_rejected(self):
		with self.assertRaises(LeadStatusInvalid):
			check_lead_submission(
				{"first_name": "Asha", "status": "Waiting"},
				source_row=None,
				other_leads_with_email=[],
				duplication_allowed=False,
			)

	def test_status_change_saves_the_document_and_keeps_a_note_without_track_changes(self):
		with self.assertRaises(PermissionError):
			status_change_plan("Lead", "Open", can_write=False, track_changes=False)
		with self.assertRaises(LeadStatusInvalid):
			status_change_plan("Lead", "Not a status", can_write=True, track_changes=True)
		tracked = status_change_plan("Lead", "Open", can_write=True, track_changes=True)
		self.assertTrue(tracked["save"])
		self.assertFalse(tracked["ignore_version"])
		self.assertIsNone(tracked["activity_note"])
		untracked = status_change_plan("Lead", "Open", can_write=True, track_changes=False)
		self.assertIn("Open", untracked["activity_note"])
		self.assertFalse(untracked["ignore_version"])
		same = status_change_plan("Open", "Open", can_write=True, track_changes=False)
		self.assertIsNone(same["activity_note"])

	def test_screen_statuses_match_the_rule_list(self):
		script = (PAGE / "crm_api.js").read_text(encoding="utf-8")
		for status in LEAD_STATUSES:
			self.assertIn(f'"{status}"', script)
		source = (CRM / "lead_form.py").read_text(encoding="utf-8")
		self.assertIn("doc.save()", source)
		self.assertIn("doc.insert()", source)
		self.assertIn("ignore_version = False", source)
		self.assertNotIn("frappe.db.set_value", source)
		self.assertIn("has_permission", source)


class TestRequirementChildren(unittest.TestCase):
	def test_add_edit_and_remove_then_reopen(self):
		rows = [
			{"name": "p1", "product_name": "Adapter", "brand": "Acme", "model": "A1", "quantity": 2, "manufacturer": "Acme"},
			{"name": "p2", "product_name": "Cable", "brand": "Acme", "model": "C2", "quantity": 5, "manufacturer": "Acme"},
		]
		rows[0]["product_name"] = "Adapter Pro"
		rows.pop(1)
		rows.append({"product_name": "Meter", "brand": "Lab", "model": "M1", "quantity": 1, "manufacturer": "Lab"})
		rows.append({"product_name": "  ", "brand": "Skip"})
		fields = ["product_name", "brand", "model", "quantity", "manufacturer"]
		saved = child_rows_for_save(rows, fields, "product_name")
		self.assertEqual([row["product_name"] for row in saved], ["Adapter Pro", "Meter"])
		self.assertEqual(saved[0]["name"], "p1")
		self.assertNotIn("name", saved[1])
		reopened = reopen_children(saved, fields)
		self.assertEqual(reopened[0]["name"], "p1")
		self.assertEqual(reopened[1]["product_name"], "Meter")

	def test_standards_keep_their_names_when_edited(self):
		rows = [{"name": "s1", "standard": "IS-PHASE-A-BIS"}, {"name": "s2", "standard": "IS-PHASE-A-CDSCO"}]
		rows[1]["standard"] = "IS-PHASE-A-BIS"
		rows.append({"standard": ""})
		saved = child_rows_for_save(rows, ["standard"], "standard")
		self.assertEqual([row["name"] for row in saved], ["s1", "s2"])
		self.assertEqual(saved[1]["standard"], "IS-PHASE-A-BIS")
		self.assertEqual(reopen_children(saved, ["standard"]), saved)

	def test_save_path_uses_the_document_and_permlevel(self):
		source = (CRM / "requirement_form.py").read_text(encoding="utf-8")
		self.assertIn("child_rows_for_save", source)
		self.assertIn("saved.save()", source)
		self.assertIn("saved.insert()", source)
		self.assertIn("get_permlevel_access", source)
		self.assertIn("ignore_version = False", source)
		self.assertNotIn("frappe.db.set_value", source)
		screen = (PAGE / "CrmRequirements.vue").read_text(encoding="utf-8")
		self.assertIn("save_requirement", screen)
		self.assertIn("Remove", screen)
		self.assertIn("name: row.name", screen)


class TestDashboardReports(unittest.TestCase):
	def test_hidden_requirements_are_not_shown_as_zero(self):
		hidden = requirement_report(False, [])
		self.assertEqual(hidden["requirements_report"], "unavailable")
		self.assertIsNone(hidden["by_category"])
		empty = requirement_report(True, [])
		self.assertEqual(empty, {"requirements_report": "ready", "by_category": []})
		ready = requirement_report(True, [{"label": "BIS", "total": 2}])
		self.assertEqual(ready["by_category"][0]["total"], 2)

	def test_follow_up_report_is_a_status_count(self):
		report = follow_up_report(3)
		self.assertEqual(report["follow_up_report"], "unavailable")
		self.assertEqual(report["status_lead_or_open"], 3)
		self.assertIn("no follow-up date", report["follow_up_note"])
		self.assertNotIn("follow_ups_due", report)
		source = (CRM / "overview.py").read_text(encoding="utf-8")
		self.assertIn("frappe.get_list", source)
		self.assertNotIn("frappe.db.sql", source)
		self.assertIn("requirement_report", source)
		self.assertIn("follow_up_report", source)
		screen = (PAGE / "CrmDashboard.vue").read_text(encoding="utf-8")
		self.assertIn("requirements_report === 'unavailable'", screen)
		self.assertIn("Marked Lead or Open", screen)
		self.assertNotIn("follow-ups due", screen.lower())
