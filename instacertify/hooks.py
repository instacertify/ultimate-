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
