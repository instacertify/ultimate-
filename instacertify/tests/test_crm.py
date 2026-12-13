"""First CRM increment: masters, Lead fields, and rules. No site is booted."""

import ast
import json
import unittest
from pathlib import Path

from instacertify.crm_rules import (
	InactiveLeadSource,
	RequirementCategoryMismatch,
	RequirementCategoryRequired,
	RequirementLinkMismatch,
	require_active_lead_source,
	require_matching_service_category,
	require_same_lead,
	require_same_requirement,
	require_service_category,
)

ROOT = Path(__file__).resolve().parents[2]
PACKAGE = ROOT / "instacertify"
CRM = PACKAGE / "instacertify_crm"
CATALOGUE = PACKAGE / "instacertify" / "doctype"


def load_json(path):
	return json.loads(path.read_text(encoding="utf-8"))


class TestCrmRules(unittest.TestCase):
	def test_inactive_source_is_rejected(self):
		for active in (None, 0, False, "0"):
			with self.subTest(active=active):
				with self.assertRaises(InactiveLeadSource):
					require_active_lead_source(active)
		require_active_lead_source(1)
		require_active_lead_source("1")

	def test_requirement_category_and_links(self):
		with self.assertRaises(RequirementCategoryRequired):
			require_service_category("")
		require_service_category("CDSCO")
		with self.assertRaises(RequirementCategoryMismatch):
			require_matching_service_category("BIS", "CDSCO")
		require_matching_service_category("BIS", "BIS")
		require_matching_service_category("", "CDSCO")
		with self.assertRaises(RequirementLinkMismatch):
			require_same_lead("LEAD-00001", "LEAD-00002")
		require_same_lead("", "LEAD-00002")
		with self.assertRaises(RequirementLinkMismatch):
			require_same_requirement("BIS registration", "WPC registration")
		require_same_requirement("BIS registration", "BIS registration")


class TestCrmStructure(unittest.TestCase):
	def test_crm_doctypes_are_separate_from_the_catalogue(self):
		catalogue = {path.parent.name for path in CATALOGUE.glob("*/*.json")}
		self.assertEqual(
			catalogue,
			{
				"service_category",
				"standard",
				"certification_service_standard",
				"certification_service_profile",
				"zoho_books_settings",
			},
		)
		crm = {path.parent.name for path in (CRM / "doctype").glob("*/*.json")}
		self.assertEqual(crm, {"lead_source", "certification_requirement"})

	def test_lead_source_permissions_exclude_cost_roles(self):
		payload = load_json(CRM / "doctype" / "lead_source" / "lead_source.json")
		self.assertEqual(payload["name"], "Lead Source")
		self.assertEqual(payload["module"], "Instacertify CRM")
		roles = {row["role"] for row in payload["permissions"]}
		self.assertEqual(roles, {"System Manager", "Instacertify Management", "Instacertify Sales"})
		sales = next(row for row in payload["permissions"] if row["role"] == "Instacertify Sales")
		self.assertEqual(sales["read"], 1)
		self.assertEqual(sales["write"], 1)
		self.assertNotIn("delete", sales)

	def test_requirement_links_standard_documents_without_replacing_them(self):
		payload = load_json(CRM / "doctype" / "certification_requirement" / "certification_requirement.json")
		fields = {field["fieldname"]: field for field in payload["fields"]}
		self.assertEqual(fields["service_category"]["options"], "Service Category")
		self.assertEqual(fields["service_category"]["reqd"], 1)
		self.assertEqual(fields["lead"]["options"], "Lead")
		self.assertEqual(fields["opportunity"]["options"], "Opportunity")
		self.assertNotIn("reqd", fields["opportunity"])
		self.assertEqual(fields["customer"]["options"], "Customer")
		self.assertNotIn("reqd", fields["customer"])
		self.assertNotIn("default_internal_cost", fields)

	def test_lead_custom_fields_keep_utm_source(self):
		payload = load_json(CRM / "custom" / "lead.json")
		self.assertEqual(payload["doctype"], "Lead")
		self.assertEqual(payload["sync_on_migrate"], 1)
		self.assertEqual(payload["property_setters"], [])
		names = [field["fieldname"] for field in payload["custom_fields"]]
		self.assertEqual(
			names,
			["insta_lead_source", "insta_service_category", "insta_certification_requirement"],
		)
		self.assertEqual(payload["custom_fields"][0]["insert_after"], "status")
		self.assertNotIn("utm_source", names)
		self.assertNotIn("utm_source", {field.get("insert_after") for field in payload["custom_fields"]})
		roles = {row["role"] for row in payload["custom_perms"]}
		self.assertEqual(roles, {"Instacertify Sales", "Instacertify Management"})
		for row in payload["custom_perms"]:
			self.assertEqual(row["parent"], "Lead")
			self.assertEqual(row["permlevel"], 0)

	def test_crm_workspace_does_not_replace_the_catalogue(self):
		workspace = load_json(CRM / "workspace" / "instacertify_crm" / "instacertify_crm.json")
		self.assertEqual(workspace["module"], "Instacertify CRM")
		self.assertEqual(workspace["title"], "Instacertify CRM")
		links = [row["link_to"] for row in workspace["links"] if row.get("link_to")]
		self.assertEqual(links, ["Lead", "Lead Source", "Certification Requirement"])
		roles = [row["role"] for row in workspace["roles"]]
		self.assertEqual(roles, ["System Manager", "Instacertify Management", "Instacertify Sales"])
		catalogue = load_json(PACKAGE / "instacertify" / "workspace" / "instacertify" / "instacertify.json")
		catalogue_links = [row["link_to"] for row in catalogue["links"] if row.get("link_to")]
		self.assertEqual(
			catalogue_links,
			["Service Category", "Standard", "Certification Service Profile"],
		)

	def test_no_conversion_helpers_were_added(self):
		for path in PACKAGE.rglob("*.py"):
			if "__pycache__" in path.parts or "tests" in path.parts:
				continue
			source = path.read_text(encoding="utf-8")
			self.assertNotIn("make_opportunity", source, msg=str(path))
			self.assertNotIn("make_customer", source, msg=str(path))

	def test_sales_still_cannot_open_zoho_or_read_cost(self):
		zoho = load_json(
			PACKAGE / "instacertify" / "doctype" / "zoho_books_settings" / "zoho_books_settings.json"
		)
		self.assertEqual({row["role"] for row in zoho["permissions"]}, {"System Manager"})
		profile = load_json(
			PACKAGE
			/ "instacertify"
			/ "doctype"
			/ "certification_service_profile"
			/ "certification_service_profile.json"
		)
		sales = [row for row in profile["permissions"] if row["role"] == "Instacertify Sales"]
		self.assertEqual([row.get("permlevel", 0) for row in sales], [0])
		tree = ast.parse((PACKAGE / "hooks.py").read_text(encoding="utf-8"))
		assigned = {}
		for node in tree.body:
			if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
				try:
					assigned[node.targets[0].id] = ast.literal_eval(node.value)
				except ValueError:
					continue
		self.assertEqual(
			assigned["doc_events"],
			{"Lead": {"validate": "instacertify.crm.lead.validate_lead"}},
		)
		self.assertEqual(assigned["app_include_css"], ["/assets/instacertify/css/brand.css"])

