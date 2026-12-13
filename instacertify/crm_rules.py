"""CRM checks for Lead Source and Certification Requirement.

These functions do not import Frappe. Controllers and the Lead hook call them
so the same rules can be tested without a site. They do not create customers
or opportunities.
"""

from __future__ import annotations


REQUIREMENT_STATUSES = (
	"Open",
	"In Progress",
	"Waiting",
	"Won",
	"Lost",
	"Cancelled",
)

# Export stays with the administrator and management roles. ERPNext Sales
# Manager has export on the standard Lead permission row; the Lead custom
# permission replaces that row and omits export.
LEAD_EXPORT_ROLES = frozenset({"System Manager", "Instacertify Management"})


class InactiveLeadSource(Exception):
	"""Raised when a Lead uses a Lead Source that is not active."""


class RequirementCategoryRequired(Exception):
	"""Raised when a Certification Requirement has no Service Category."""


class RequirementStatusInvalid(Exception):
	"""Raised when a Certification Requirement status is not one of the known values."""


class ProductNameRequired(Exception):
	"""Raised when a product row has no product name."""


def require_active_lead_source(active) -> None:
	if active in (None, 0, False, "0"):
		raise InactiveLeadSource("Lead Source is inactive.")


def require_service_category(category) -> None:
	if not str(category or "").strip():
		raise RequirementCategoryRequired("Service Category is required.")


def require_requirement_status(status) -> None:
	if status not in REQUIREMENT_STATUSES:
		raise RequirementStatusInvalid("Requirement status is not valid.")


def require_product_names(rows) -> None:
	for row in rows or []:
		if isinstance(row, dict):
			name = row.get("product_name")
		else:
			name = getattr(row, "product_name", None)
		if not str(name or "").strip():
			raise ProductNameRequired("Product name is required.")


def lead_export_allowed(roles) -> bool:
	return bool(set(roles or []) & LEAD_EXPORT_ROLES)
