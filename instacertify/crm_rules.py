"""CRM checks for the first increment.

These functions do not import Frappe. Controllers and the Lead hook call them
so the same rules can be tested without a site. They do not create customers
or opportunities.
"""

from __future__ import annotations


class InactiveLeadSource(Exception):
	"""Raised when a Lead uses a Lead Source that is not active."""


class RequirementCategoryRequired(Exception):
	"""Raised when a Certification Requirement has no Service Category."""


class RequirementCategoryMismatch(Exception):
	"""Raised when a Lead and its Certification Requirement name different categories."""


class RequirementLinkMismatch(Exception):
	"""Raised when a Lead and a Certification Requirement point at different records."""


def require_active_lead_source(active) -> None:
	if active in (None, 0, False, "0"):
		raise InactiveLeadSource("Lead Source is inactive.")


def require_service_category(category) -> None:
	if not str(category or "").strip():
		raise RequirementCategoryRequired("Service Category is required.")


def require_matching_service_category(lead_category, requirement_category) -> None:
	if lead_category and requirement_category and lead_category != requirement_category:
		raise RequirementCategoryMismatch(
			"Lead and Certification Requirement must use the same Service Category."
		)


def require_same_lead(requirement_lead, lead_name) -> None:
	if requirement_lead and lead_name and requirement_lead != lead_name:
		raise RequirementLinkMismatch("Certification Requirement is linked to a different Lead.")


def require_same_requirement(lead_requirement, requirement_name) -> None:
	if lead_requirement and requirement_name and lead_requirement != requirement_name:
		raise RequirementLinkMismatch("Lead points at a different Certification Requirement.")
