"""Idempotent role and service-category setup. Runs inside a Frappe site."""

from __future__ import annotations


BRAND_LOGO = "/assets/instacertify/images/instacertify-logo.png"
STOCK_LOGOS = {
	None,
	"",
	"/assets/frappe/images/frappe-framework-logo.svg",
	"/assets/erpnext/images/erpnext-logo.svg",
}


def after_install():
	sync_roles()
	seed_service_categories()
	apply_brand_logo()


def after_migrate():
	sync_roles()
	seed_service_categories()
	apply_brand_logo()


def apply_brand_logo():
	"""Point an unset site logo at the Instacertify mark. A chosen logo is left alone."""
	import frappe

	for doctype in ("Website Settings", "Navbar Settings"):
		current = frappe.db.get_single_value(doctype, "app_logo")
		if current in STOCK_LOGOS:
			frappe.db.set_single_value(doctype, "app_logo", BRAND_LOGO)


def sync_roles():
	import frappe

	from instacertify.rules import ROLES

	for spec in ROLES:
		if frappe.db.exists("Role", spec["role_name"]):
			continue
		frappe.get_doc({"doctype": "Role", **spec}).insert(ignore_permissions=True)


def seed_service_categories():
	import frappe

	from instacertify.rules import SERVICE_CATEGORIES

	for name in SERVICE_CATEGORIES:
		if frappe.db.exists("Service Category", name):
			continue
		frappe.get_doc(
			{
				"doctype": "Service Category",
				"category_name": name,
				"active": 1,
			}
		).insert(ignore_permissions=True)
