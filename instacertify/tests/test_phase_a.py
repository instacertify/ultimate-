"""Phase A conversion and rollback plans. No site is booted."""

import unittest

from instacertify.crm.phase_a import plan_phase_a, plan_rollback


class TestPhaseAPlan(unittest.TestCase):
	def test_linked_requirement_is_kept_and_a_second_category_is_added(self):
		plan = plan_phase_a(
			[
				{
					"name": "LEAD-1",
					"service_category": "CDSCO",
					"requirement": "Phase A BIS file",
				}
			],
			[
				{
					"name": "Phase A BIS file",
					"lead": "",
					"service_category": "BIS",
				}
			],
		)
		self.assertEqual(plan["updates"], [{"name": "Phase A BIS file", "values": {"lead": "LEAD-1"}}])
		self.assertEqual(len(plan["creates"]), 1)
		self.assertEqual(plan["creates"][0]["service_category"], "CDSCO")
		self.assertEqual(plan["creates"][0]["lead"], "LEAD-1")
		self.assertEqual(plan["skipped"], [])

	def test_category_only_lead_creates_one_requirement(self):
		plan = plan_phase_a(
			[{"name": "LEAD-2", "service_category": "CDSCO", "requirement": None}],
			[],
		)
		self.assertEqual(plan["updates"], [])
		self.assertEqual(plan["creates"][0]["requirement_name"], "CDSCO")
		self.assertEqual(plan["creates"][0]["service_category"], "CDSCO")

	def test_running_the_plan_again_does_not_duplicate(self):
		existing = [
			{"name": "Phase A BIS file", "lead": "LEAD-1", "service_category": "BIS"},
			{"name": "REQ-00001", "lead": "LEAD-1", "service_category": "CDSCO"},
			{"name": "REQ-00002", "lead": "LEAD-2", "service_category": "CDSCO"},
		]
		plan = plan_phase_a(
			[
				{"name": "LEAD-1", "service_category": "CDSCO", "requirement": "Phase A BIS file"},
				{"name": "LEAD-2", "service_category": "CDSCO", "requirement": None},
			],
			existing,
		)
		self.assertEqual(plan["creates"], [])
		self.assertEqual(plan["updates"], [])

	def test_rollback_stops_when_a_lead_has_two_requirements(self):
		plan = plan_rollback(
			[
				{"name": "REQ-1", "lead": "LEAD-1", "service_category": "BIS"},
				{"name": "REQ-2", "lead": "LEAD-1", "service_category": "CDSCO"},
				{"name": "REQ-3", "lead": "LEAD-2", "service_category": "WPC"},
			]
		)
		self.assertFalse(plan["ok"])
		self.assertEqual(plan["blocked_leads"], ["LEAD-1"])
		self.assertEqual(plan["restorations"], [])

	def test_rollback_restores_a_single_requirement_without_deleting_it(self):
		plan = plan_rollback(
			[
				{"name": "Phase A BIS file", "lead": "LEAD-1", "service_category": "BIS"},
				{"name": "REQ-9", "lead": "", "service_category": "WPC"},
			]
		)
		self.assertTrue(plan["ok"])
		self.assertEqual(
			plan["restorations"],
			[{"lead": "LEAD-1", "service_category": "BIS", "requirement": "Phase A BIS file"}],
		)
