"""Give series names to requirements created before autoname was naming_series:.

Documents whose name is still the original requirement title are left as they
are. Those titles were the document name in the first CRM increment.
"""

import frappe
from frappe.model.naming import make_autoname


def execute():
	frappe.set_user("Administrator")
	rows = frappe.get_all("Certification Requirement", fields=["name", "requirement_name"])
	renamed = 0
	for row in rows:
		if not row.name or row.name == row.requirement_name or row.name.startswith("REQ-"):
			continue
		new_name = make_autoname("REQ-.YYYY.-.#####")
		frappe.rename_doc("Certification Requirement", row.name, new_name, force=True)
		renamed += 1
	print(f"Phase A assigned naming series to {renamed} Certification Requirements")
