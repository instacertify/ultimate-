import frappe
from frappe.model.document import Document

from instacertify.rules import require_sandbox_or_mock


class ZohoBooksSettings(Document):
	def validate(self):
		require_sandbox_or_mock(self.sandbox_mode, self.mock_mode)
