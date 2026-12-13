"""Idempotent role and service-category setup. Runs inside a Frappe site."""

from __future__ import annotations


BRAND_LOGO = "/assets/instacertify/images/instacertify-logo.png"
BRAND_FAVICON = "/assets/instacertify/images/instacertify-favicon.png"
STOCK_LOGOS = {
	None,
	"",
	"/assets/frappe/images/frappe-framework-logo.svg",
	"/assets/erpnext/images/erpnext-logo.svg",
}
STOCK_FAVICONS = {
	None,
	"",
	"/assets/frappe/images/frappe-favicon.svg",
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
	"""Use the wordmark where there is room, and the favicon in short slots.

	Website Settings keeps the wide wordmark for email. The navbar, and the
	browser tab when it still has the Frappe icon, use the circular mark.
	A logo or favicon chosen to something else is left alone.
	"""
	import frappe

	website_logo = frappe.db.get_single_value("Website Settings", "app_logo")
	if website_logo in STOCK_LOGOS:
		frappe.db.set_single_value("Website Settings", "app_logo", BRAND_LOGO)

	navbar_logo = frappe.db.get_single_value("Navbar Settings", "app_logo")
	if navbar_logo in STOCK_LOGOS or navbar_logo == BRAND_LOGO:
		frappe.db.set_single_value("Navbar Settings", "app_logo", BRAND_FAVICON)

	favicon = frappe.db.get_single_value("Website Settings", "favicon")
	if favicon in STOCK_FAVICONS:
		frappe.db.set_single_value("Website Settings", "favicon", BRAND_FAVICON)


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
