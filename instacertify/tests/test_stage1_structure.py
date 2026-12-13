import ast
import json
import unittest
from pathlib import Path

from instacertify.rules import (
	COST_FIELD,
	COST_PERMLEVEL,
	COST_READ_ROLES,
	ROLES,
	SECRET_FIELDS,
	WORKSPACE_LINKS,
	WORKSPACE_ROLES,
)

ROOT = Path(__file__).resolve().parents[2]
PACKAGE = ROOT / "instacertify"
MODULE = PACKAGE / "instacertify"
DOCTYPE_DIR = MODULE / "doctype"

FORBIDDEN_DOCTYPES = {
	"Lead",
	"Opportunity",
	"Customer",
	"Quotation",
	"Laboratory",
	"Lab Capability",
	"Sample",
	"Certification Project",
	"Revenue Snapshot",
	"Zoho Invoice",
	"Zoho Payment",
	"Zoho Credit Note",
}

STAGE1_DOCTYPES = {
	"Service Category",
	"Standard",
	"Certification Service Standard",
	"Certification Service Profile",
	"Zoho Books Settings",
}

READ_ROLES = (
	"Instacertify Management",
	"Instacertify Lab",
	"Instacertify Sales",
	"Instacertify Projects",
)


def load_json(path):
	with path.open(encoding="utf-8") as handle:
		return json.load(handle)


def doctype_json():
	found = {}
	for path in DOCTYPE_DIR.glob("*/*.json"):
		payload = load_json(path)
		found[payload["name"]] = payload
	return found


class TestAppSkeleton(unittest.TestCase):
	def test_qa_files_are_not_on_this_branch(self):
		self.assertFalse((ROOT / "qa-ops").exists())

	def test_hooks_require_erpnext_and_install_hooks(self):
		tree = ast.parse((PACKAGE / "hooks.py").read_text(encoding="utf-8"))
		assigned = {}
		for node in tree.body:
			if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
				try:
					assigned[node.targets[0].id] = ast.literal_eval(node.value)
				except ValueError:
					continue
		self.assertEqual(assigned["required_apps"], ["erpnext"])
		self.assertEqual(assigned["after_install"], "instacertify.install.after_install")
		self.assertEqual(assigned["after_migrate"], "instacertify.install.after_migrate")
		self.assertEqual(assigned["app_name"], "instacertify")

	def test_python_requirement_matches_frappe_v16_boilerplate(self):
		text = (ROOT / "pyproject.toml").read_text(encoding="utf-8")
		self.assertIn('requires-python = ">=3.14"', text)

	def test_roles_are_the_five_custom_roles(self):
		names = [row["role_name"] for row in ROLES]
		self.assertEqual(
			names,
			[
				"Instacertify Sales",
				"Instacertify Lab",
				"Instacertify Projects",
				"Instacertify Documents",
				"Instacertify Management",
			],
		)
		for row in ROLES:
			self.assertEqual(row["desk_access"], 1)
			self.assertEqual(row["disabled"], 0)


class TestDocTypes(unittest.TestCase):
	def setUp(self):
		self.doctypes = doctype_json()

	def test_only_stage1_doctypes_exist(self):
		self.assertEqual(set(self.doctypes), STAGE1_DOCTYPES)
		self.assertTrue(STAGE1_DOCTYPES.isdisjoint(FORBIDDEN_DOCTYPES))

	def test_catalogue_permissions(self):
		for name in ("Service Category", "Standard"):
			rows = self.doctypes[name]["permissions"]
			roles = {row["role"] for row in rows}
			self.assertEqual(roles, {"System Manager", *READ_ROLES})
			manager = next(row for row in rows if row["role"] == "System Manager")
			self.assertEqual(manager["create"], 1)
			self.assertEqual(manager["write"], 1)
			self.assertEqual(manager["delete"], 1)
			for role in READ_ROLES:
				role_rows = [row for row in rows if row["role"] == role]
				self.assertEqual(len(role_rows), 1)
				self.assertEqual(role_rows[0]["read"], 1)
				self.assertNotIn("write", role_rows[0])
				self.assertEqual(role_rows[0].get("permlevel", 0), 0)

	def test_standard_requires_service_category(self):
		fields = {field["fieldname"]: field for field in self.doctypes["Standard"]["fields"]}
		self.assertEqual(fields["service_category"]["options"], "Service Category")
		self.assertEqual(fields["service_category"]["reqd"], 1)

	def test_profile_links_and_internal_cost(self):
		profile = self.doctypes["Certification Service Profile"]
		fields = {field["fieldname"]: field for field in profile["fields"]}
		self.assertEqual(fields["service_category"]["reqd"], 1)
		self.assertEqual(fields["standards"]["options"], "Certification Service Standard")
		self.assertEqual(fields["standards"]["reqd"], 1)
		self.assertEqual(fields["item"]["options"], "Item")
		self.assertNotIn("reqd", fields["item"])
		self.assertEqual(fields[COST_FIELD]["permlevel"], COST_PERMLEVEL)
		self.assertNotEqual(fields[COST_FIELD].get("in_list_view", 0), 1)

		child = self.doctypes["Certification Service Standard"]
		self.assertEqual(child["istable"], 1)
		child_fields = {field["fieldname"]: field for field in child["fields"]}
		self.assertEqual(child_fields["standard"]["options"], "Standard")
		self.assertEqual(child_fields["standard"]["reqd"], 1)

		by_role = {}
		for row in profile["permissions"]:
			by_role.setdefault(row["role"], []).append(row)
		self.assertEqual(set(by_role), {"System Manager", *READ_ROLES})
		for role in ("Instacertify Sales", "Instacertify Projects"):
			self.assertEqual([row.get("permlevel", 0) for row in by_role[role]], [0])
			self.assertEqual(by_role[role][0].get("export", 0), 0)
			self.assertEqual(by_role[role][0].get("print", 0), 0)
		for role in COST_READ_ROLES:
			levels = {row.get("permlevel", 0) for row in by_role[role]}
			self.assertIn(COST_PERMLEVEL, levels)
		self.assertNotIn("Instacertify Documents", by_role)

	def test_zoho_settings_are_system_manager_only(self):
		settings = self.doctypes["Zoho Books Settings"]
		self.assertEqual(settings["issingle"], 1)
		roles = {row["role"] for row in settings["permissions"]}
		self.assertEqual(roles, {"System Manager"})
		fields = {field["fieldname"]: field for field in settings["fields"]}
		self.assertEqual(fields["sandbox_mode"]["default"], "1")
		self.assertEqual(fields["mock_mode"]["default"], "0")
		for name in SECRET_FIELDS:
			self.assertEqual(fields[name]["permlevel"], 1)
		self.assertEqual(fields["client_secret"]["fieldtype"], "Password")
		self.assertEqual(fields["refresh_token"]["fieldtype"], "Password")
		self.assertNotIn("allow_live", fields)
		for name in SECRET_FIELDS:
			self.assertNotIn("default", fields[name])


class TestWorkspace(unittest.TestCase):
	def test_workspace_lists_masters_only(self):
		workspace = load_json(MODULE / "workspace" / "instacertify" / "instacertify.json")
		self.assertEqual(workspace["name"], "Instacertify")
		self.assertEqual(workspace["module"], "Instacertify")
		links = [row["link_to"] for row in workspace["links"] if row.get("link_to")]
		self.assertEqual(tuple(links), WORKSPACE_LINKS)
		self.assertNotIn("Zoho Books Settings", links)
		roles = [row["role"] for row in workspace["roles"]]
		self.assertEqual(tuple(roles), WORKSPACE_ROLES)
		self.assertNotIn("Instacertify Documents", roles)
