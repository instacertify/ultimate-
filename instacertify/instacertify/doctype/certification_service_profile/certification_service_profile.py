import frappe
from frappe.model.document import Document

from instacertify.rules import require_profile_links


class CertificationServiceProfile(Document):
	def validate(self):
		require_profile_links(
			self.service_category,
			[{"standard": row.standard} for row in (self.standards or [])],
		)
