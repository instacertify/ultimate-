export function desk() {
	return window.frappe;
}

export function call(method, args) {
	return desk().xcall(method, args);
}

export function errorText(error) {
	if (!error) return "Something went wrong.";
	if (typeof error === "string") return error;
	const messages = error._server_messages;
	if (messages) {
		try {
			const parsed = JSON.parse(messages);
			const first = parsed[0] && JSON.parse(parsed[0]);
			if (first && first.message) return first.message;
		} catch (ignored) {
			return String(messages);
		}
	}
	return error.message || "Something went wrong.";
}

export const LEAD_STATUSES = [
	"Lead",
	"Open",
	"Replied",
	"Opportunity",
	"Quotation",
	"Lost Quotation",
	"Interested",
	"Converted",
	"Do Not Contact",
];

export const REQUIREMENT_STATUSES = ["Open", "In Progress", "Waiting", "Won", "Lost", "Cancelled"];

export function leadTheme(status) {
	if (status === "Converted") return "green";
	if (status === "Lost Quotation" || status === "Do Not Contact") return "red";
	if (status === "Quotation" || status === "Interested" || status === "Open") return "amber";
	if (status === "Replied" || status === "Opportunity") return "violet";
	return "blue";
}

export function requirementTheme(status) {
	if (status === "Won") return "green";
	if (status === "Lost" || status === "Cancelled") return "red";
	if (status === "Waiting") return "amber";
	if (status === "In Progress") return "violet";
	return "blue";
}

export const LEAD_LIST_FIELDS = [
	"name",
	"lead_name",
	"company_name",
	"email_id",
	"mobile_no",
	"phone",
	"status",
	"city",
	"country",
	"insta_lead_source",
	"utm_source",
	"lead_owner",
	"modified",
];
