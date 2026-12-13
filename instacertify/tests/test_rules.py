import unittest

from instacertify.rules import (
	COST_READ_ROLES,
	SERVICE_CATEGORIES,
	ProfileLinkRequired,
	SandboxRequired,
	require_profile_links,
	require_sandbox_or_mock,
)


class TestSandboxRule(unittest.TestCase):
	def test_both_flags_off_are_rejected(self):
		for sandbox, mock in (
			(0, 0),
			(False, False),
			(None, None),
			("0", "0"),
			("", ""),
		):
			with self.subTest(sandbox=sandbox, mock=mock):
				with self.assertRaises(SandboxRequired):
					require_sandbox_or_mock(sandbox, mock)

	def test_sandbox_or_mock_is_accepted(self):
		for sandbox, mock in ((1, 0), (0, 1), (1, 1), ("1", "0"), (True, False)):
			with self.subTest(sandbox=sandbox, mock=mock):
				require_sandbox_or_mock(sandbox, mock)


class TestProfileLinks(unittest.TestCase):
	def test_category_and_standard_are_required(self):
		with self.assertRaises(ProfileLinkRequired):
			require_profile_links("", [{"standard": "IS 13252"}])
		with self.assertRaises(ProfileLinkRequired):
			require_profile_links("BIS", [])
		with self.assertRaises(ProfileLinkRequired):
			require_profile_links("BIS", [{"standard": ""}])
		require_profile_links("BIS", [{"standard": "IS 13252"}])
		require_profile_links("BIS", ["IS 13252"])


class TestCatalogue(unittest.TestCase):
	def test_service_categories_match_the_approved_list(self):
		self.assertEqual(
			SERVICE_CATEGORIES,
			(
				"BIS",
				"CRS",
				"ISI",
				"FMCS",
				"WPC",
				"IMEI-DOT",
				"GSMA TAC",
				"EPR",
				"LMPC",
				"SABER",
				"SFDA",
				"Product Testing",
				"Testing Equipment",
				"CDSCO",
			),
		)
		self.assertEqual(len(SERVICE_CATEGORIES), len(set(SERVICE_CATEGORIES)))

	def test_sales_cannot_read_internal_cost(self):
		self.assertNotIn("Instacertify Sales", COST_READ_ROLES)
		self.assertNotIn("Instacertify Projects", COST_READ_ROLES)
		self.assertNotIn("Instacertify Documents", COST_READ_ROLES)
		self.assertIn("Instacertify Management", COST_READ_ROLES)
		self.assertIn("Instacertify Lab", COST_READ_ROLES)
