app_name = "instacertify"
app_title = "Instacertify"
app_publisher = "Instacertify Labs Private Limited"
app_description = "Certification, laboratory, and project operations for Instacertify Labs. Accounting stays in Zoho Books."
app_email = ""
app_license = "Proprietary"

# ERPNext is required. Frappe and ERPNext core files are not modified.
required_apps = ["erpnext"]

# Companion of ERPNext. A Desk dock export needs a developer-mode site and is
# intentionally absent in stage 1. The Instacertify workspace ships as JSON.

after_install = "instacertify.install.after_install"
after_migrate = "instacertify.install.after_migrate"

# Compact mark for the desk sidebar, dock, and apps screen. The wide wordmark stays on the login page.
app_logo_url = "/assets/instacertify/images/instacertify-favicon.png"
app_home = "/desk/instacertify"

# Desk stylesheet. The login page links its own stylesheet from www/login.html
# because app_include_css is only injected into Desk.
app_include_css = ["/assets/instacertify/css/brand.css"]

add_to_apps_screen = [
	{
		"name": "instacertify",
		"logo": "/assets/instacertify/images/instacertify-favicon.png",
		"title": "Instacertify",
		"route": "/desk/instacertify",
		"has_permission": "instacertify.permissions.check_app_permission",
		"sequence_id": 0,
	}
]

# Standard ERPNext Lead. These checks do not replace Lead, Customer, or Opportunity.
doc_events = {
	"Lead": {
		"validate": "instacertify.crm.lead.validate_lead",
	}
}

# Deny Lead export for every role except System Manager and Instacertify Management.
# Lead Source writes are denied for every role except those two. Other
# permissions stay on the role rows. Returning True does not grant access.
has_permission = {
	"Lead": "instacertify.crm.lead.has_lead_permission",
	"Lead Source": "instacertify.crm.lead_source.has_lead_source_permission",
}
