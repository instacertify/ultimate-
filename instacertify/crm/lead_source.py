"""Lead Source permissions for the CRM screen.

Instacertify Sales stay read-only. The DocType permission row matches this,
and this hook denies create, write, and delete even if a role row is wider.
Returning True does not grant a permission.
"""

import frappe

from instacertify.crm_rules import lead_source_write_allowed

_WRITE = frozenset({"create", "write", "delete"})


def has_lead_source_permission(doc=None, ptype="read", user=None, debug=False):
	del doc, debug
	if ptype in _WRITE:
		return lead_source_write_allowed(frappe.get_roles(user))
	return True


@frappe.whitelist()
def lead_source_access():
	if not frappe.has_permission("Lead Source", "read"):
		frappe.throw("You cannot read Lead Sources.", frappe.PermissionError)
	return {"can_write": bool(frappe.has_permission("Lead Source", "write"))}
