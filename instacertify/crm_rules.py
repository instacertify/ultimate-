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

# Creating or changing a Lead Source, including Active, stays with these roles.
# Instacertify Sales can read the list and use an active source on a Lead.
LEAD_SOURCE_WRITE_ROLES = frozenset({"System Manager", "Instacertify Management"})

# ERPNext Lead status options. The screen offers only these values.
LEAD_STATUSES = (
	"Lead",
	"Open",
	"Replied",
	"Opportunity",
	"Quotation",
	"Lost Quotation",
	"Interested",
	"Converted",
	"Do Not Contact",
)


class InactiveLeadSource(Exception):
	"""Raised when a Lead uses a Lead Source that is not active."""


class RequirementCategoryRequired(Exception):
	"""Raised when a Certification Requirement has no Service Category."""


class RequirementStatusInvalid(Exception):
	"""Raised when a Certification Requirement status is not one of the known values."""


class ProductNameRequired(Exception):
	"""Raised when a product row has no product name."""


class LeadIdentityRequired(Exception):
	"""Raised when a Lead has no person, company, or email."""


class LeadStatusInvalid(Exception):
	"""Raised when a Lead status is outside the ERPNext options."""


class LeadSourceMissing(Exception):
	"""Raised when a Lead points at a Lead Source that does not exist."""


class DuplicateLeadEmail(Exception):
	"""Raised when another Lead already uses this email and duplication is off."""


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


def lead_source_write_allowed(roles) -> bool:
	return bool(set(roles or []) & LEAD_SOURCE_WRITE_ROLES)


def require_lead_identity(first_name, company_name, email_id=None) -> None:
	if str(first_name or "").strip() or str(company_name or "").strip() or str(email_id or "").strip():
		return
	raise LeadIdentityRequired("A Lead requires either a person's name or an organization's name.")


def require_lead_status(status) -> None:
	if status not in LEAD_STATUSES:
		raise LeadStatusInvalid("Lead status is not valid.")


def check_lead_submission(values, source_row, other_leads_with_email, duplication_allowed) -> None:
	"""Check a lead form before Document insert or save.

	Inactive and missing sources use the same rules as the Lead validate hook.
	Duplicate email follows CRM Settings: when duplication is allowed, other
	leads with the same email are ignored. The caller must exclude the lead
	being edited from other_leads_with_email.
	"""
	require_lead_identity(values.get("first_name"), values.get("company_name"), values.get("email_id"))
	require_lead_status(values.get("status") or "Lead")
	source = str(values.get("insta_lead_source") or "").strip()
	if source:
		if not source_row:
			raise LeadSourceMissing("Lead Source was not found.")
		active = source_row.get("active") if isinstance(source_row, dict) else source_row
		require_active_lead_source(active)
	email = str(values.get("email_id") or "").strip()
	if email and not duplication_allowed and other_leads_with_email:
		raise DuplicateLeadEmail("Email Address must be unique, it is already used on another Lead.")


def status_change_plan(current, new_status, *, can_write, track_changes) -> dict:
	"""Plan a Lead status change that goes through Document.save.

	ignore_version stays false so a DocType with track changes keeps a Version.
	When the DocType does not track changes, an activity note is recorded after
	save so the timeline still shows the change. A direct database update is
	not part of this plan.
	"""
	if not can_write:
		raise PermissionError("You cannot change this Lead.")
	require_lead_status(new_status)
	note = None
	if current != new_status and not track_changes:
		note = f"Status changed from {current or 'empty'} to {new_status}."
	return {"status": new_status, "save": True, "ignore_version": False, "activity_note": note}


def child_rows_for_save(rows, fields, required) -> list:
	"""Keep named child rows, drop blank ones, and leave new rows unnamed.

	A removed row is one the caller no longer includes. A blank required value
	is treated as removed so it is not saved as an empty product or standard.
	"""
	saved = []
	for row in rows or []:
		if isinstance(row, dict):
			value = row.get(required)
			name = row.get("name")
			item = {field: row.get(field) for field in fields}
		else:
			value = getattr(row, required, None)
			name = getattr(row, "name", None)
			item = {field: getattr(row, field, None) for field in fields}
		if not str(value or "").strip():
			continue
		if name:
			item["name"] = name
		saved.append(item)
	return saved


def reopen_children(saved_rows, fields) -> list:
	"""The rows a reopened document shows after save and refresh."""
	reopened = []
	for row in saved_rows or []:
		item = {field: row.get(field) for field in fields}
		if row.get("name"):
			item["name"] = row["name"]
		reopened.append(item)
	return reopened


def requirement_report(can_read, rows) -> dict:
	"""Separate a hidden requirement report from a real empty result."""
	if not can_read:
		return {"requirements_report": "unavailable", "by_category": None}
	return {"requirements_report": "ready", "by_category": list(rows or [])}


def follow_up_report(status_lead_or_open) -> dict:
	"""Lead has no follow-up date, so this is a status count only."""
	return {
		"status_lead_or_open": status_lead_or_open,
		"follow_up_report": "unavailable",
		"follow_up_note": "Lead has no follow-up date, so this screen does not report follow-ups due.",
	}
