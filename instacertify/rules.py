"""Stage 1 catalogue, roles, and validation rules.

These functions do not import Frappe. Document controllers call them so the
same rules can be tested without a site.
"""

from __future__ import annotations


SERVICE_CATEGORIES = (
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
)

ROLES = (
	{"role_name": "Instacertify Sales", "desk_access": 1, "is_custom": 1, "disabled": 0},
	{"role_name": "Instacertify Lab", "desk_access": 1, "is_custom": 1, "disabled": 0},
	{"role_name": "Instacertify Projects", "desk_access": 1, "is_custom": 1, "disabled": 0},
	{"role_name": "Instacertify Documents", "desk_access": 1, "is_custom": 1, "disabled": 0},
	{"role_name": "Instacertify Management", "desk_access": 1, "is_custom": 1, "disabled": 0},
)

COST_FIELD = "default_internal_cost"
COST_PERMLEVEL = 1
COST_READ_ROLES = frozenset(
	{
		"System Manager",
		"Instacertify Management",
		"Instacertify Lab",
	}
)

WORKSPACE_ROLES = (
	"System Manager",
	"Instacertify Management",
	"Instacertify Sales",
	"Instacertify Lab",
	"Instacertify Projects",
)

WORKSPACE_LINKS = (
	"Service Category",
	"Standard",
	"Certification Service Profile",
)

SECRET_FIELDS = frozenset({"client_id", "client_secret", "refresh_token", "organization_id", "api_domain"})


class SandboxRequired(Exception):
	"""Raised when Zoho Books Settings would allow a live organization."""


class ProfileLinkRequired(Exception):
	"""Raised when a service profile is missing its required masters."""


def _flag(value) -> bool:
	if value is None or value is False:
		return False
	if isinstance(value, str):
		return value.strip().lower() in {"1", "true", "yes"}
	return bool(int(value))


def require_sandbox_or_mock(sandbox_mode, mock_mode) -> None:
	"""Reject settings that would talk to live Zoho Books."""
	if _flag(sandbox_mode) or _flag(mock_mode):
		return
	raise SandboxRequired("Live Zoho Books is not permitted. Enable sandbox mode or mock mode.")


def require_profile_links(service_category, standards) -> None:
	"""A profile must name one service category and at least one standard."""
	if not str(service_category or "").strip():
		raise ProfileLinkRequired("Service Category is required.")
	linked = []
	for row in standards or []:
		if isinstance(row, str):
			code = row
		elif isinstance(row, dict):
			code = row.get("standard")
		else:
			code = getattr(row, "standard", None)
		if str(code or "").strip():
			linked.append(code)
	if not linked:
		raise ProfileLinkRequired("At least one Standard is required.")
