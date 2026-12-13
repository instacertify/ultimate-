"""Read-only CRM counts for the Instacertify page island.

Counts use get_list, which applies DocType and user permissions. A role that
cannot read Certification Requirement gets an explicit unavailable report,
not a zero. Lead has no follow-up date, so that report stays unavailable.
Internal notes are not selected.
"""

import frappe

from instacertify.crm_rules import follow_up_report, requirement_report


def _lead_rows():
	return frappe.get_list(
		"Lead",
		fields=["name", "lead_name", "company_name", "status", "insta_lead_source", "modified"],
		order_by="modified desc",
		limit_page_length=0,
	)


def _counts(rows, field):
	counts = {}
	for row in rows:
		label = row.get(field) or "Not set"
		counts[label] = counts.get(label, 0) + 1
	return [{"label": label, "total": total} for label, total in sorted(counts.items(), key=lambda item: (-item[1], item[0]))]


@frappe.whitelist()
def crm_overview():
	if not frappe.has_permission("Lead", "read"):
		frappe.throw("You cannot read Leads.", frappe.PermissionError)

	rows = _lead_rows()
	can_read_requirements = bool(frappe.has_permission("Certification Requirement", "read"))
	categories = []
	if can_read_requirements:
		requirement_rows = frappe.get_list(
			"Certification Requirement",
			fields=["service_category"],
			limit_page_length=0,
		)
		categories = _counts(requirement_rows, "service_category")
	report = requirement_report(can_read_requirements, categories)
	open_count = sum(1 for row in rows if row.get("status") in ("Lead", "Open"))
	payload = {
		"total_leads": len(rows),
		"new_leads": sum(1 for row in rows if row.get("status") == "Lead"),
		"by_status": _counts(rows, "status"),
		"by_source": _counts(rows, "insta_lead_source"),
		"recent": rows[:8],
	}
	payload.update(report)
	payload.update(follow_up_report(open_count))
	return payload
