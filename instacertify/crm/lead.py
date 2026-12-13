"""Validation and export control for the standard ERPNext Lead.

Does not replace Lead, and does not create Customers or Opportunities.
"""

import frappe

from instacertify.crm_rules import InactiveLeadSource, lead_export_allowed, require_active_lead_source


def validate_lead(doc, method=None):
	if not doc.get("insta_lead_source"):
		return
	active = frappe.db.get_value("Lead Source", doc.insta_lead_source, "active")
	if active is None:
		frappe.throw("Lead Source was not found.", frappe.ValidationError)
	try:
		require_active_lead_source(active)
	except InactiveLeadSource as error:
		frappe.throw(str(error), frappe.ValidationError)


def has_lead_permission(doc=None, ptype="read", user=None, debug=False):
	"""Allow every permission the role row already grants, except Lead export.

	Returning True does not grant a permission. Returning False denies it.
	System Manager and Instacertify Management keep export. Other roles,
	including ERPNext Sales Manager and Instacertify Sales, do not.
	"""
	del doc, debug
	if ptype != "export":
		return True
	return lead_export_allowed(frappe.get_roles(user))
