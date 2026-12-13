import frappe
from frappe.model.document import Document

from instacertify.crm_rules import (
	RequirementCategoryMismatch,
	RequirementCategoryRequired,
	RequirementLinkMismatch,
	require_matching_service_category,
	require_same_requirement,
	require_service_category,
)


class CertificationRequirement(Document):
	def validate(self):
		try:
			require_service_category(self.service_category)
		except RequirementCategoryRequired as error:
			frappe.throw(str(error), frappe.ValidationError)

		if not self.lead:
			return

		lead = frappe.db.get_value(
			"Lead",
			self.lead,
			["insta_service_category", "insta_certification_requirement"],
			as_dict=True,
		)
		if not lead:
			frappe.throw("Lead was not found.", frappe.ValidationError)
		try:
			require_matching_service_category(lead.insta_service_category, self.service_category)
			require_same_requirement(lead.insta_certification_requirement, self.name)
		except (RequirementCategoryMismatch, RequirementLinkMismatch) as error:
			frappe.throw(str(error), frappe.ValidationError)
