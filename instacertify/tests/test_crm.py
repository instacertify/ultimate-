"""First CRM increment: masters, Lead fields, and rules. No site is booted."""

import ast
import json
import unittest
from pathlib import Path

from instacertify.crm_rules import (
	InactiveLeadSource,
	ProductNameRequired,
	RequirementCategoryRequired,
	RequirementStatusInvalid,
	REQUIREMENT_STATUSES,
	lead_export_allowed,
	require_active_lead_source,
	require_product_names,
	require_requirement_status,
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

	def test_requirement_category_status_and_products(self):
		with self.assertRaises(RequirementCategoryRequired):
			require_service_category("")
		require_service_category("CDSCO")
		require_requirement_status("Open")
		with self.assertRaises(RequirementStatusInvalid):
			require_requirement_status("Converted")
		self.assertIn("Won", REQUIREMENT_STATUSES)
		require_product_names([{"product_name": "Adapter"}, {"product_name": "Cable"}])
		with self.assertRaises(ProductNameRequired):
			require_product_names([{"product_name": "Adapter"}, {"product_name": ""}])

	def test_lead_export_is_limited_to_management_roles(self):
		self.assertTrue(lead_export_allowed(["System Manager"]))
		self.assertTrue(lead_export_allowed(["Instacertify Sales", "Instacertify Management"]))
		self.assertFalse(lead_export_allowed(["Instacertify Sales"]))
		self.assertFalse(lead_export_allowed(["Sales Manager"]))
		self.assertFalse(lead_export_allowed([]))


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
		self.assertEqual(
			crm,
			{
				"lead_source",
				"certification_requirement",
				"certification_requirement_product",
				"certification_requirement_standard",
			},
		)

	def test_lead_source_permissions_exclude_cost_roles(self):
		payload = load_json(CRM / "doctype" / "lead_source" / "lead_source.json")
		self.assertEqual(payload["name"], "Lead Source")
		self.assertEqual(payload["module"], "Instacertify CRM")
		roles = {row["role"] for row in payload["permissions"]}
		self.assertEqual(roles, {"System Manager", "Instacertify Management", "Instacertify Sales"})
		sales = next(row for row in payload["permissions"] if row["role"] == "Instacertify Sales")
		self.assertEqual(sales["read"], 1)
		self.assertEqual(sales["report"], 1)
		self.assertNotIn("write", sales)
		self.assertNotIn("create", sales)
		self.assertNotIn("delete", sales)
		management = next(row for row in payload["permissions"] if row["role"] == "Instacertify Management")
		self.assertEqual(management["create"], 1)
		self.assertEqual(management["write"], 1)

	def test_requirement_is_an_independent_document_with_many_products(self):
		payload = load_json(CRM / "doctype" / "certification_requirement" / "certification_requirement.json")
		self.assertNotIn("istable", payload)
		self.assertEqual(payload["autoname"], "naming_series:")
		fields = {field["fieldname"]: field for field in payload["fields"]}
		self.assertEqual(fields["naming_series"]["options"], "REQ-.YYYY.-")
		self.assertEqual(fields["service_category"]["options"], "Service Category")
		self.assertEqual(fields["service_category"]["reqd"], 1)
		self.assertEqual(fields["lead"]["options"], "Lead")
		self.assertEqual(fields["assigned_employee"]["options"], "Employee")
		self.assertEqual(fields["notes"]["label"], "Customer Notes")
		self.assertEqual(fields["internal_notes"]["permlevel"], 1)
		self.assertEqual(fields["products"]["options"], "Certification Requirement Product")
		self.assertEqual(fields["standards"]["options"], "Certification Requirement Standard")
		self.assertEqual(fields["opportunity"]["options"], "Opportunity")
		self.assertNotIn("reqd", fields["opportunity"])
		self.assertEqual(fields["customer"]["options"], "Customer")
		self.assertNotIn("default_internal_cost", fields)
		self.assertNotIn("unique", fields["requirement_name"])
		product = load_json(
			CRM / "doctype" / "certification_requirement_product" / "certification_requirement_product.json"
		)
		self.assertEqual(product["istable"], 1)
		product_fields = {field["fieldname"]: field for field in product["fields"]}
		self.assertEqual(product_fields["product_name"]["reqd"], 1)
		standard = load_json(
			CRM / "doctype" / "certification_requirement_standard" / "certification_requirement_standard.json"
		)
		self.assertEqual(standard["istable"], 1)
		self.assertEqual(standard["fields"][0]["options"], "Standard")
		sales = [row for row in payload["permissions"] if row["role"] == "Instacertify Sales"]
		self.assertEqual(sorted(row.get("permlevel", 0) for row in sales), [0, 1])
		self.assertNotIn("export", sales[0])
		self.assertNotIn("delete", sales[0])

	def test_lead_custom_fields_keep_utm_source(self):
		payload = load_json(CRM / "custom" / "lead.json")
		self.assertEqual(payload["doctype"], "Lead")
		self.assertEqual(payload["sync_on_migrate"], 1)
		self.assertEqual(payload["property_setters"], [])
		names = [field["fieldname"] for field in payload["custom_fields"]]
		self.assertEqual(names, ["insta_lead_source"])
		self.assertEqual(payload["custom_fields"][0]["insert_after"], "status")
		self.assertEqual(payload["custom_fields"][0]["options"], "Lead Source")
		self.assertNotIn("utm_source", names)
		self.assertNotIn("insta_service_category", names)
		self.assertNotIn("insta_certification_requirement", names)
		by_role = {}
		for row in payload["custom_perms"]:
			self.assertEqual(row["parent"], "Lead")
			by_role.setdefault(row["role"], []).append(row)
		self.assertEqual(
			set(by_role),
			{
				"Desk User",
				"Sales User",
				"Sales Manager",
				"System Manager",
				"Support Team",
				"Instacertify Sales",
				"Instacertify Management",
			},
		)
		sales = by_role["Instacertify Sales"][0]
		self.assertNotIn("export", sales)
		self.assertEqual(sales["read"], 1)
		self.assertEqual(sales["write"], 1)
		manager = next(row for row in by_role["Sales Manager"] if row.get("permlevel", 0) == 0)
		self.assertNotIn("export", manager)
		self.assertEqual(manager["read"], 1)
		self.assertEqual(manager["write"], 1)
		self.assertEqual(by_role["System Manager"][0]["export"], 1)
		self.assertEqual(by_role["Instacertify Management"][0]["export"], 1)

	def test_crm_workspace_does_not_replace_the_catalogue(self):
		workspace = load_json(CRM / "workspace" / "instacertify_crm" / "instacertify_crm.json")
		self.assertEqual(workspace["module"], "Instacertify CRM")
		self.assertEqual(workspace["title"], "Instacertify CRM")
		links = [row["link_to"] for row in workspace["links"] if row.get("link_to")]
		self.assertEqual(links, ["Lead", "Lead Source", "Certification Requirement", "insta-crm"])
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
		self.assertEqual(
			assigned["has_permission"],
			{
				"Lead": "instacertify.crm.lead.has_lead_permission",
				"Lead Source": "instacertify.crm.lead_source.has_lead_source_permission",
			},
		)
		self.assertEqual(assigned["app_include_css"], ["/assets/instacertify/css/brand.css"])

