"""Validation for standard ERPNext Lead custom fields.

Does not replace Lead, and does not create Customers or Opportunities.
"""

import frappe

from instacertify.crm_rules import (
	InactiveLeadSource,
	RequirementCategoryMismatch,
	RequirementLinkMismatch,
	require_active_lead_source,
	require_matching_service_category,
	require_same_lead,
)


def validate_lead(doc, method=None):
	if doc.get("insta_lead_source"):
		active = frappe.db.get_value("Lead Source", doc.insta_lead_source, "active")
		if active is None:
			frappe.throw("Lead Source was not found.", frappe.ValidationError)
		try:
			require_active_lead_source(active)
		except InactiveLeadSource as error:
			frappe.throw(str(error), frappe.ValidationError)

	requirement_name = doc.get("insta_certification_requirement")
	if not requirement_name:
		return

	requirement = frappe.db.get_value(
		"Certification Requirement",
		requirement_name,
		["service_category", "lead"],
		as_dict=True,
	)
	if not requirement:
		frappe.throw("Certification Requirement was not found.", frappe.ValidationError)
	try:
		require_matching_service_category(doc.get("insta_service_category"), requirement.service_category)
		require_same_lead(requirement.lead, doc.name)
	except (RequirementCategoryMismatch, RequirementLinkMismatch) as error:
		frappe.throw(str(error), frappe.ValidationError)
