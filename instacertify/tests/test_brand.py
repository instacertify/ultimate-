"""Stage 1.5 branding stays inside the app and keeps Frappe authentication."""

import ast
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PACKAGE = ROOT / "instacertify"

HEADLINE = "Simplifying Certification. Accelerating Business."
DESCRIPTION = (
	"Your unified workspace for certification, testing, laboratory coordination and business operations."
)
PALETTE = ("#065275", "#043C56", "#EF6B20", "#F7FAFA", "#17212B")


class TestBrandExtension(unittest.TestCase):
	def test_login_page_keeps_frappe_fields_and_script(self):
		html = (PACKAGE / "www" / "login.html").read_text(encoding="utf-8")
		self.assertIn(HEADLINE, html)
		self.assertIn(DESCRIPTION, html)
		self.assertIn('id="login_email"', html)
		self.assertIn('id="login_password"', html)
		self.assertIn('templates/includes/login/login.js', html)
		self.assertIn("login.bundle.css", html)
		self.assertNotIn("/api/method/login", html)

	def test_login_controller_delegates_to_frappe(self):
		source = (PACKAGE / "www" / "login.py").read_text(encoding="utf-8")
		tree = ast.parse(source)
		functions = [node.name for node in tree.body if isinstance(node, ast.FunctionDef)]
		self.assertEqual(functions, ["get_context"])
		self.assertIn("frappe.www.login", source)
		self.assertNotIn("frappe.whitelist", source)

	def test_styles_use_the_brand_palette(self):
		login_css = (PACKAGE / "public" / "css" / "login.css").read_text(encoding="utf-8")
		desk_css = (PACKAGE / "public" / "css" / "brand.css").read_text(encoding="utf-8")
		for colour in PALETTE:
			self.assertIn(colour.lower(), (login_css + desk_css).lower())

	def test_logo_is_a_png_in_the_app(self):
		logo = PACKAGE / "public" / "images" / "instacertify-logo.png"
		data = logo.read_bytes()
		self.assertTrue(data.startswith(b"\x89PNG\r\n\x1a\n"))
		# Colour type 6 is RGBA, so the wordmark is not flattened onto white.
		self.assertEqual(data[25], 6)
		favicon = PACKAGE / "public" / "images" / "instacertify-favicon.png"
		mark = favicon.read_bytes()
		self.assertTrue(mark.startswith(b"\x89PNG\r\n\x1a\n"))
		self.assertEqual(mark[25], 6)

	def test_compact_slots_use_the_favicon_and_login_keeps_the_wordmark(self):
		vue = (PACKAGE / "instacertify_crm" / "page" / "insta_crm" / "insta_crm.vue").read_text(encoding="utf-8")
		login = (PACKAGE / "www" / "login.py").read_text(encoding="utf-8")
		desk_css = (PACKAGE / "public" / "css" / "brand.css").read_text(encoding="utf-8")
		self.assertIn("instacertify-favicon.png", vue)
		self.assertNotIn("instacertify-logo.png", vue)
		self.assertIn("object-contain", vue)
		self.assertNotIn("object-cover", vue)
		self.assertIn("hidden h-7 w-7 shrink-0 object-contain sm:block", vue)
		for label in (
			"Dashboard",
			"Leads",
			"Customers",
			"Quotations",
			"Projects",
			"Testing",
			"Project kanban",
			"Laboratories",
			"Document requests",
			"Helpdesk",
			"Team calendar",
			"HR",
		):
			self.assertIn(label, vue)
		self.assertIn("instacertify-logo.png", login)
		self.assertNotIn("168px", desk_css)
		self.assertIn("object-fit: contain", desk_css)

	def test_hooks_brand_desk_without_a_second_frontend(self):
		tree = ast.parse((PACKAGE / "hooks.py").read_text(encoding="utf-8"))
		assigned = {}
		for node in tree.body:
			if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
				assigned[node.targets[0].id] = ast.literal_eval(node.value)
		self.assertEqual(assigned["app_logo_url"], "/assets/instacertify/images/instacertify-favicon.png")
		self.assertEqual(
			assigned["add_to_apps_screen"][0]["logo"],
			"/assets/instacertify/images/instacertify-favicon.png",
		)
		self.assertEqual(assigned["app_include_css"], ["/assets/instacertify/css/brand.css"])
		self.assertEqual(assigned["app_home"], "/desk/instacertify")
		screen = assigned["add_to_apps_screen"][0]
		self.assertEqual(screen["route"], "/desk/instacertify")
		self.assertEqual(screen["has_permission"], "instacertify.permissions.check_app_permission")
		self.assertNotIn("frappe-ui", json.dumps(assigned))

	def test_workspace_keeps_stage1_masters_and_states_its_scope(self):
		workspace = json.loads(
			(PACKAGE / "instacertify" / "workspace" / "instacertify" / "instacertify.json").read_text(
				encoding="utf-8"
			)
		)
		links = [row["link_to"] for row in workspace["links"] if row.get("link_to")]
		self.assertEqual(links, ["Service Category", "Standard", "Certification Service Profile"])
		content = json.loads(workspace["content"])
		texts = [block.get("data", {}).get("text", "") for block in content]
		self.assertIn("Certification catalogue", texts)
		self.assertTrue(any("Zoho Books" in text for text in texts))
		self.assertNotIn("Opportunity", json.dumps(content))
