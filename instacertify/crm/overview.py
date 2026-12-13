"""Read-only CRM counts for the Instacertify page island.

Does not add fields or change how Lead and Certification Requirement are stored.
Counts run only after a DocType read check. Internal notes are not selected.
"""

import frappe


@frappe.whitelist()
def crm_overview():
	if not frappe.has_permission("Lead", "read"):
		frappe.throw("You cannot read Leads.", frappe.PermissionError)

	by_status = frappe.db.sql(
		"""select ifnull(status, '') as label, count(*) as total
		from `tabLead` group by status order by total desc""",
		as_dict=True,
	)
	by_source = frappe.db.sql(
		"""select ifnull(nullif(insta_lead_source, ''), 'Not set') as label, count(*) as total
		from `tabLead` group by insta_lead_source order by total desc""",
		as_dict=True,
	)
	recent = frappe.get_all(
		"Lead",
		fields=["name", "lead_name", "company_name", "status", "insta_lead_source", "modified"],
		order_by="modified desc",
		limit=8,
	)
	open_leads = frappe.db.count("Lead", {"status": ["in", ["Lead", "Open"]]})
	payload = {
		"total_leads": frappe.db.count("Lead"),
		"new_leads": frappe.db.count("Lead", {"status": "Lead"}),
		"open_leads": open_leads,
		"follow_up_note": "Lead has no follow-up date. Open leads are those still marked Lead or Open.",
		"by_status": by_status,
		"by_source": by_source,
		"by_category": [],
		"recent": recent,
	}
	if frappe.has_permission("Certification Requirement", "read"):
		payload["by_category"] = frappe.db.sql(
			"""select service_category as label, count(*) as total
			from `tabCertification Requirement`
			group by service_category order by total desc""",
			as_dict=True,
		)
	return payload
