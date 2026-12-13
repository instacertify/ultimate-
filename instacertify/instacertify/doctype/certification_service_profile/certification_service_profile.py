import frappe
from frappe.model.document import Document

from instacertify.rules import ProfileLinkRequired, require_profile_links


class CertificationServiceProfile(Document):
	def validate(self):
		try:
			require_profile_links(
				self.service_category,
				[{"standard": row.standard} for row in (self.standards or [])],
			)
		except ProfileLinkRequired as error:
			frappe.throw(str(error), frappe.ValidationError)
