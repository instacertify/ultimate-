"""Branded login page controller.

Frappe binds the Python file beside ``www/login.html`` as the page controller.
This module only calls the core login context. Authentication, CSRF, password
handling, and sessions stay in Frappe.
"""

from frappe.www.login import get_context as get_frappe_login_context

no_cache = True

BRAND_LOGO = "/assets/instacertify/images/instacertify-logo.png"


def get_context(context):
	get_frappe_login_context(context)
	context.logo = BRAND_LOGO
	context.title = "Instacertify"
	context.full_width = True
	return context
