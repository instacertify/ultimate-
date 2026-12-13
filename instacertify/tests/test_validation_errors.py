"""Controllers must surface rule failures as Frappe validation errors.

Frappe is not installed in this workspace. The stub provides throw() and
ValidationError only, so this does not boot a site.
"""

import sys
import types
import unittest

ValidationError = type("ValidationError", (Exception,), {})


def throw(msg, exc=ValidationError, **kwargs):
	raise exc(msg)


frappe_mod = types.ModuleType("frappe")
frappe_mod.ValidationError = ValidationError
frappe_mod.throw = throw
model_mod = types.ModuleType("frappe.model")
document_mod = types.ModuleType("frappe.model.document")


class Document:
	pass


document_mod.Document = Document
sys.modules.setdefault("frappe", frappe_mod)
sys.modules.setdefault("frappe.model", model_mod)
sys.modules.setdefault("frappe.model.document", document_mod)

from instacertify.instacertify.doctype.certification_service_profile.certification_service_profile import (  # noqa: E402
	CertificationServiceProfile,
)
from instacertify.instacertify.doctype.zoho_books_settings.zoho_books_settings import (  # noqa: E402
	ZohoBooksSettings,
)
from instacertify.rules import ProfileLinkRequired, SandboxRequired  # noqa: E402


class Row:
	def __init__(self, standard):
		self.standard = standard


class TestProfileValidationError(unittest.TestCase):
	def test_missing_links_become_validation_errors(self):
		doc = CertificationServiceProfile()
		doc.service_category = ""
		doc.standards = [Row("IS 13252")]
		with self.assertRaises(ValidationError) as caught:
			doc.validate()
		self.assertNotIsInstance(caught.exception, ProfileLinkRequired)
		self.assertEqual(str(caught.exception), "Service Category is required.")

		doc.service_category = "BIS"
		doc.standards = []
		with self.assertRaises(ValidationError) as caught:
			doc.validate()
		self.assertEqual(str(caught.exception), "At least one Standard is required.")

	def test_valid_profile_does_not_throw(self):
		doc = CertificationServiceProfile()
		doc.service_category = "BIS"
		doc.standards = [Row("IS 13252")]
		doc.validate()

	def test_other_errors_are_not_converted(self):
		doc = CertificationServiceProfile()
		doc.service_category = "BIS"
		doc.standards = object()
		with self.assertRaises(TypeError):
			doc.validate()


class TestZohoValidationError(unittest.TestCase):
	def test_live_mode_becomes_a_validation_error(self):
		doc = ZohoBooksSettings()
		doc.sandbox_mode = 0
		doc.mock_mode = 0
		with self.assertRaises(ValidationError) as caught:
			doc.validate()
		self.assertNotIsInstance(caught.exception, SandboxRequired)
		self.assertEqual(
			str(caught.exception),
			"Live Zoho Books is not permitted. Enable sandbox mode or mock mode.",
		)

	def test_sandbox_or_mock_does_not_throw(self):
		doc = ZohoBooksSettings()
		doc.sandbox_mode = 1
		doc.mock_mode = 0
		doc.validate()
		doc.sandbox_mode = 0
		doc.mock_mode = 1
		doc.validate()

	def test_other_errors_are_not_converted(self):
		doc = ZohoBooksSettings()
		doc.sandbox_mode = []
		doc.mock_mode = 0
		with self.assertRaises(TypeError):
			doc.validate()
