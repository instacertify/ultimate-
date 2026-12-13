"""Save Certification Requirement child rows through the document.

Blank products and standards are dropped. Named rows keep their names so an
edit updates the row, and a row left out of the payload is removed on save.
The saved document is reloaded for the caller.
"""

import frappe

from instacertify.crm_rules import child_rows_for_save

_PRODUCT_FIELDS = ("product_name", "brand", "model", "quantity", "manufacturer")
_STANDARD_FIELDS = ("standard",)


def _can_write_internal_notes():
	doc = frappe.new_doc("Certification Requirement")
	return 1 in doc.get_permlevel_access("write")


@frappe.whitelist()
def save_requirement(doc):
	doc = frappe.parse_json(doc)
	name = doc.get("name")
	creating = not name
	if not frappe.has_permission("Certification Requirement", "create" if creating else "write"):
		frappe.throw("You cannot save this Certification Requirement.", frappe.PermissionError)

	products = child_rows_for_save(doc.get("products"), _PRODUCT_FIELDS, "product_name")
	standards = child_rows_for_save(doc.get("standards"), _STANDARD_FIELDS, "standard")
	values = {
		"requirement_name": doc.get("requirement_name"),
		"service_category": doc.get("service_category"),
		"status": doc.get("status") or "Open",
		"lead": doc.get("lead"),
		"assigned_employee": doc.get("assigned_employee") or None,
		"target_market": doc.get("target_market"),
		"notes": doc.get("notes"),
		"products": products,
		"standards": standards,
	}
	if _can_write_internal_notes() and "internal_notes" in doc:
		values["internal_notes"] = doc.get("internal_notes")

	if creating:
		saved = frappe.get_doc({"doctype": "Certification Requirement", **values})
		saved.flags.ignore_version = False
		saved.insert()
	else:
		saved = frappe.get_doc("Certification Requirement", name)
		saved.check_permission("write")
		saved.update(values)
		saved.flags.ignore_version = False
		saved.save()
	return saved.copy_with_fieldlevel_read_permissions().as_dict()
