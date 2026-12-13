"""Pure planning for the Phase A Lead conversion and its rollback.

The patch applies this plan. Tests call it without a site.
"""

from __future__ import annotations


MIGRATION_NOTE = "Created from Lead during Phase A migration."


def _clean(value) -> str:
	return str(value or "").strip()


def plan_phase_a(leads, requirements) -> dict:
	"""Copy singular Lead fields onto Certification Requirement rows.

	`leads` are `{name, service_category, requirement}`. `requirements` are
	`{name, lead, service_category}`. A Lead may already point at one
	requirement. That link is kept, and a second requirement is added when the
	Lead also carries a different category. Nothing is removed.
	"""
	records = {
		row["name"]: {
			"name": row["name"],
			"lead": _clean(row.get("lead")),
			"service_category": _clean(row.get("service_category")),
		}
		for row in requirements
	}
	creates = []
	updates = {}
	skipped = []

	def categories_for(lead_name):
		found = set()
		for row in records.values():
			if row["lead"] == lead_name and row["service_category"]:
				found.add(row["service_category"])
		for row in creates:
			if row["lead"] == lead_name and row["service_category"]:
				found.add(row["service_category"])
		return found

	def add_create(lead_name, category, title):
		if not category or category in categories_for(lead_name):
			return
		creates.append(
			{
				"lead": lead_name,
				"service_category": category,
				"requirement_name": title or category,
				"status": "Open",
				"notes": MIGRATION_NOTE,
			}
		)

	for lead in leads:
		lead_name = lead["name"]
		category = _clean(lead.get("service_category"))
		pointer = _clean(lead.get("requirement"))
		if pointer:
			record = records.get(pointer)
			if record is None:
				if category:
					add_create(lead_name, category, pointer)
				else:
					skipped.append({"lead": lead_name, "requirement": pointer})
				continue
			owner = record["lead"]
			if not owner:
				record["lead"] = lead_name
				updates.setdefault(pointer, {})["lead"] = lead_name
				owner = lead_name
			if owner == lead_name and category and not record["service_category"]:
				record["service_category"] = category
				updates.setdefault(pointer, {})["service_category"] = category
			if category and category not in categories_for(lead_name):
				add_create(lead_name, category, category)
		elif category:
			add_create(lead_name, category, category)

	return {
		"creates": creates,
		"updates": [{"name": name, "values": values} for name, values in updates.items()],
		"skipped": skipped,
	}


def plan_rollback(requirements) -> dict:
	"""Restore singular Lead fields only when every Lead has at most one requirement.

	Leads with two or more requirements block the whole rollback. Requirements
	are not deleted or merged.
	"""
	by_lead = {}
	for row in requirements:
		lead_name = _clean(row.get("lead"))
		if not lead_name:
			continue
		by_lead.setdefault(lead_name, []).append(row)
	blocked = sorted(lead for lead, rows in by_lead.items() if len(rows) > 1)
	if blocked:
		return {"ok": False, "blocked_leads": blocked, "restorations": []}
	restorations = []
	for lead_name, rows in by_lead.items():
		row = rows[0]
		restorations.append(
			{
				"lead": lead_name,
				"service_category": _clean(row.get("service_category")),
				"requirement": row["name"],
			}
		)
	return {"ok": True, "blocked_leads": [], "restorations": restorations}
