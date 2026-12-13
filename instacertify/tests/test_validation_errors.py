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
from instacertify.crm.lead import validate_lead  # noqa: E402
from instacertify.instacertify.doctype.zoho_books_settings.zoho_books_settings import (  # noqa: E402
	ZohoBooksSettings,
)
from instacertify.instacertify_crm.doctype.certification_requirement.certification_requirement import (  # noqa: E402
	CertificationRequirement,
)
from instacertify.crm_rules import ProductNameRequired, RequirementCategoryRequired  # noqa: E402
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


class _DB:
	def __init__(self):
		self.rows = {}

	def get_value(self, doctype, name, fields, as_dict=False):
		row = self.rows.get((doctype, name))
		if row is None:
			return None
		if isinstance(fields, str):
			return row.get(fields)
		picked = {field: row.get(field) for field in fields}
		if as_dict:
			return types.SimpleNamespace(**picked)
		return tuple(picked[field] for field in fields)


class _Doc:
	def __init__(self, **kwargs):
		self.__dict__.update(kwargs)

	def get(self, name):
		return getattr(self, name, None)


class TestCrmValidationError(unittest.TestCase):
	def setUp(self):
		frappe_mod.db = _DB()

	def test_requirement_without_category_is_a_validation_error(self):
		doc = CertificationRequirement()
		doc.service_category = ""
		doc.lead = None
		with self.assertRaises(ValidationError) as caught:
			doc.validate()
		self.assertNotIsInstance(caught.exception, RequirementCategoryRequired)
		self.assertEqual(str(caught.exception), "Service Category is required.")

	def test_requirement_without_lead_does_not_call_the_database(self):
		doc = CertificationRequirement()
		doc.service_category = "CDSCO"
		doc.lead = None
		doc.products = [{"product_name": "Meter"}, {"product_name": "Probe"}]
		doc.validate()
		self.assertEqual(doc.status, "Open")

	def test_blank_product_name_is_a_validation_error(self):
		doc = CertificationRequirement()
		doc.service_category = "BIS"
		doc.status = "Open"
		doc.products = [{"product_name": ""}]
		with self.assertRaises(ValidationError) as caught:
			doc.validate()
		self.assertNotIsInstance(caught.exception, ProductNameRequired)
		self.assertEqual(str(caught.exception), "Product name is required.")

	def test_missing_lead_is_a_validation_error(self):
		doc = CertificationRequirement()
		doc.service_category = "WPC"
		doc.status = "Open"
		doc.lead = "LEAD-MISSING"
		with self.assertRaises(ValidationError) as caught:
			doc.validate()
		self.assertEqual(str(caught.exception), "Lead was not found.")

	def test_lead_rejects_a_missing_source(self):
		doc = _Doc(insta_lead_source="Missing Source")
		with self.assertRaises(ValidationError) as caught:
			validate_lead(doc)
		self.assertEqual(str(caught.exception), "Lead Source was not found.")

	def test_lead_rejects_an_inactive_source(self):
		frappe_mod.db.rows[("Lead Source", "Walk-in")] = {"active": 0}
		doc = _Doc(insta_lead_source="Walk-in")
		with self.assertRaises(ValidationError) as caught:
			validate_lead(doc)
		self.assertEqual(str(caught.exception), "Lead Source is inactive.")

	def test_lead_ignores_removed_requirement_fields(self):
		doc = _Doc(
			name="LEAD-00001",
			insta_lead_source=None,
			insta_service_category="CDSCO",
			insta_certification_requirement="BIS file",
		)
		validate_lead(doc)
