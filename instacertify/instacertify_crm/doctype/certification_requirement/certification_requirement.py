import frappe
from frappe.model.document import Document

from instacertify.crm_rules import (
	ProductNameRequired,
	RequirementCategoryRequired,
	RequirementStatusInvalid,
	require_product_names,
	require_requirement_status,
	require_service_category,
)


class CertificationRequirement(Document):
	def validate(self):
		if not getattr(self, "status", None):
			self.status = "Open"
		try:
			require_service_category(self.service_category)
			require_requirement_status(self.status)
			require_product_names(getattr(self, "products", None))
		except (RequirementCategoryRequired, RequirementStatusInvalid, ProductNameRequired) as error:
			frappe.throw(str(error), frappe.ValidationError)

		lead = getattr(self, "lead", None)
		if lead and not frappe.db.get_value("Lead", lead, "name"):
			frappe.throw("Lead was not found.", frappe.ValidationError)
		employee = getattr(self, "assigned_employee", None)
		if employee and not frappe.db.get_value("Employee", employee, "name"):
			frappe.throw("Employee was not found.", frappe.ValidationError)
