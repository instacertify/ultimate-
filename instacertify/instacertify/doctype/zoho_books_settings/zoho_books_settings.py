import frappe
from frappe.model.document import Document

from instacertify.rules import SandboxRequired, require_sandbox_or_mock


class ZohoBooksSettings(Document):
	def validate(self):
		try:
			require_sandbox_or_mock(self.sandbox_mode, self.mock_mode)
		except SandboxRequired as error:
			frappe.throw(str(error), frappe.ValidationError)
