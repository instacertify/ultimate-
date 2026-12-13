"""Save a Lead and change its status through the document, not a direct update.

Document.insert and Document.save run the Phase A Lead hook, ERPNext
validation, and version tracking when the DocType tracks changes.
"""

import frappe

from instacertify.crm_rules import (
	DuplicateLeadEmail,
	LeadIdentityRequired,
	LeadSourceMissing,
	LeadStatusInvalid,
	InactiveLeadSource,
	check_lead_submission,
	status_change_plan,
)

_FIELDS = (
	"first_name",
	"company_name",
	"email_id",
	"mobile_no",
	"status",
	"insta_lead_source",
	"city",
	"country",
)


def _source_row(source):
	if not str(source or "").strip():
		return None
	return frappe.db.get_value("Lead Source", source, ["name", "active"], as_dict=True)


def _other_leads(email, name):
	if not str(email or "").strip():
		return [], False
	allowed = bool(frappe.db.get_single_value("CRM Settings", "allow_lead_duplication_based_on_emails"))
	others = frappe.get_all(
		"Lead",
		filters={"email_id": email, "name": ["!=", name or ""]},
		pluck="name",
	)
	return others, allowed


@frappe.whitelist()
def save_lead(values, name=None):
	values = frappe.parse_json(values)
	creating = not name
	if not frappe.has_permission("Lead", "create" if creating else "write"):
		frappe.throw("You cannot save this Lead.", frappe.PermissionError)
	try:
		others, allowed = _other_leads(values.get("email_id"), name)
		check_lead_submission(
			values,
			_source_row(values.get("insta_lead_source")),
			others,
			allowed,
		)
	except (
		LeadIdentityRequired,
		LeadStatusInvalid,
		LeadSourceMissing,
		InactiveLeadSource,
		DuplicateLeadEmail,
	) as error:
		frappe.throw(str(error), frappe.ValidationError)

	if creating:
		doc = frappe.new_doc("Lead")
		doc.naming_series = "CRM-LEAD-.YYYY.-"
	else:
		doc = frappe.get_doc("Lead", name)
		doc.check_permission("write")
	for field in _FIELDS:
		doc.set(field, values.get(field) or None)
	if not doc.status:
		doc.status = "Lead"
	doc.flags.ignore_version = False
	if creating:
		doc.insert()
	else:
		doc.save()
	return {"name": doc.name}


@frappe.whitelist()
def set_lead_status(name, status):
	if not frappe.has_permission("Lead", "write"):
		frappe.throw("You cannot change this Lead.", frappe.PermissionError)
	doc = frappe.get_doc("Lead", name)
	doc.check_permission("write")
	try:
		plan = status_change_plan(
			doc.status,
			status,
			can_write=True,
			track_changes=bool(getattr(doc.meta, "track_changes", False)),
		)
	except LeadStatusInvalid as error:
		frappe.throw(str(error), frappe.ValidationError)
	doc.status = plan["status"]
	doc.flags.ignore_version = plan["ignore_version"]
	doc.save()
	if plan["activity_note"]:
		doc.add_comment("Edit", plan["activity_note"])
	return {"name": doc.name, "status": doc.status}
