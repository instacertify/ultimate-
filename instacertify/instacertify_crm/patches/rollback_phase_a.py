"""Restore the two singular Lead fields. Not listed in patches.txt.

Run only by hand:

    bench --site <site> execute instacertify.instacertify_crm.patches.rollback_phase_a.execute

The command stops, and changes nothing, when any Lead has more than one
Certification Requirement. Requirements are never deleted or merged.
A Lead with no requirement gets no restored category.
"""

import frappe

from instacertify.crm.phase_a import plan_rollback


def execute():
	frappe.set_user("Administrator")
	requirements = frappe.get_all(
		"Certification Requirement",
		fields=["name", "lead", "service_category"],
	)
	plan = plan_rollback(requirements)
	if not plan["ok"]:
		frappe.throw(
			"Phase A rollback stopped. These Leads have more than one Certification Requirement: "
			+ ", ".join(plan["blocked_leads"]),
			frappe.ValidationError,
		)
	_ensure_legacy_fields()
	for row in plan["restorations"]:
		frappe.db.set_value(
			"Lead",
			row["lead"],
			{
				"insta_service_category": row["service_category"] or None,
				"insta_certification_requirement": row["requirement"],
			},
			update_modified=False,
		)
	frappe.clear_cache(doctype="Lead")
	print(f"Phase A rollback restored {len(plan['restorations'])} Lead rows")


def _ensure_legacy_fields():
	specs = (
		{
			"dt": "Lead",
			"fieldname": "insta_service_category",
			"fieldtype": "Link",
			"insert_after": "insta_lead_source",
			"label": "Service Category",
			"options": "Service Category",
		},
		{
			"dt": "Lead",
			"fieldname": "insta_certification_requirement",
			"fieldtype": "Link",
			"insert_after": "insta_service_category",
			"label": "Certification Requirement",
			"options": "Certification Requirement",
		},
	)
	for spec in specs:
		if frappe.db.exists("Custom Field", {"dt": "Lead", "fieldname": spec["fieldname"]}):
			continue
		frappe.get_doc({"doctype": "Custom Field", **spec}).insert(ignore_permissions=True)
