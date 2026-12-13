"""Desk visibility for the Instacertify app icon."""


def check_app_permission():
	import frappe

	if frappe.session.user == "Administrator":
		return True

	user_type = frappe.db.get_value("User", frappe.session.user, "user_type")
	return user_type != "Website User"
