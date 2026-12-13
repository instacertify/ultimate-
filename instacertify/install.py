"""Idempotent role and service-category setup. Runs inside a Frappe site."""

from __future__ import annotations


def after_install():
	sync_roles()
	seed_service_categories()


def after_migrate():
	sync_roles()
	seed_service_categories()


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
