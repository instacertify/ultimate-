"""Move singular Lead fields onto Certification Requirement, then remove them.

Runs after DocType sync, while the old Lead columns still exist, and before
customisation sync. Safe to run again: a Lead category that already has a
requirement is not copied twice.

Rollback is instacertify.instacertify_crm.patches.rollback_phase_a. It is not
listed in patches.txt. It stops when any Lead has more than one requirement.
"""

import frappe

from instacertify.crm.phase_a import MIGRATION_NOTE, plan_phase_a

LEGACY_FIELDS = ("insta_service_category", "insta_certification_requirement")


def execute():
	frappe.set_user("Administrator")
	present = [field for field in LEGACY_FIELDS if frappe.db.has_column("Lead", field)]
	leads = []
	if present:
		columns = ", ".join(f"`{field}`" for field in present)
		rows = frappe.db.sql(f"select `name`, {columns} from `tabLead`", as_dict=True)
		for row in rows:
			leads.append(
				{
					"name": row.name,
					"service_category": row.get("insta_service_category"),
					"requirement": row.get("insta_certification_requirement"),
				}
			)
	requirements = frappe.get_all(
		"Certification Requirement",
		fields=["name", "lead", "service_category"],
	)
	plan = plan_phase_a(leads, requirements)
	for change in plan["updates"]:
		frappe.db.set_value(
			"Certification Requirement",
			change["name"],
			change["values"],
			update_modified=False,
		)
	for spec in plan["creates"]:
		frappe.get_doc(
			{
				"doctype": "Certification Requirement",
				"naming_series": "REQ-.YYYY.-",
				"requirement_name": spec["requirement_name"],
				"service_category": spec["service_category"],
				"lead": spec["lead"],
				"status": spec["status"],
				"notes": spec.get("notes") or MIGRATION_NOTE,
			}
		).insert(ignore_permissions=True)
	if plan["skipped"]:
		names = ", ".join(row["lead"] for row in plan["skipped"])
		print(f"Phase A skipped Leads with a missing requirement and no category: {names}")
	frappe.db.sql(
		"""update `tabCertification Requirement`
		set status = 'Open'
		where ifnull(status, '') = ''"""
	)
	for fieldname in LEGACY_FIELDS:
		custom_field = frappe.db.get_value("Custom Field", {"dt": "Lead", "fieldname": fieldname})
		if custom_field:
			frappe.delete_doc("Custom Field", custom_field, force=True, ignore_permissions=True)
	remaining = [field for field in LEGACY_FIELDS if frappe.db.has_column("Lead", field)]
	if remaining:
		frappe.db.drop_columns("Lead", remaining)
	frappe.clear_cache(doctype="Lead")
	print(
		"Phase A converted Lead requirements: "
		f"{len(plan['creates'])} created, {len(plan['updates'])} updated, {len(plan['skipped'])} skipped"
	)
