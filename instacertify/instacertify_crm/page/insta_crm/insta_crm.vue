<script setup>
import { computed, onMounted, watch } from "vue";
import { Button, DesktopShell, Sidebar, SidebarHeader, SidebarItem, SidebarLabel } from "frappe-ui";

import CrmArea from "./CrmArea.vue";
import CrmDashboard from "./CrmDashboard.vue";
import CrmLeads from "./CrmLeads.vue";
import CrmRequirements from "./CrmRequirements.vue";
import CrmSources from "./CrmSources.vue";

const props = defineProps({
	route: { type: Array, default: () => [] },
	query: { type: Object, default: () => ({}) },
});
const emit = defineEmits(["title", "actions"]);

const screen = computed(() => props.route[0] || "overview");
const record = computed(() => props.route[1] || "");
const extra = computed(() => props.route[2] || "");

const work = [
	{ id: "overview", label: "Dashboard", icon: "lucide-layout-dashboard" },
	{ id: "leads", label: "Leads", icon: "lucide-users" },
	{ id: "customers", label: "Customers", icon: "lucide-building-2" },
	{ id: "quotations", label: "Quotations", icon: "lucide-file-text" },
	{ id: "projects", label: "Projects", icon: "lucide-briefcase" },
	{ id: "testing", label: "Testing", icon: "lucide-flask-conical" },
	{ id: "kanban", label: "Project kanban", icon: "lucide-kanban" },
];

const operations = [
	{ id: "laboratories", label: "Laboratories", icon: "lucide-microscope" },
	{ id: "documents", label: "Document requests", icon: "lucide-files" },
	{ id: "helpdesk", label: "Helpdesk", icon: "lucide-life-buoy" },
	{ id: "calendar", label: "Team calendar", icon: "lucide-calendar" },
];

const people = [{ id: "hr", label: "HR", icon: "lucide-id-card" }];

const records = [
	{ id: "requirements", label: "Certification requirements", icon: "lucide-badge-check" },
	{ id: "sources", label: "Lead sources", icon: "lucide-radio" },
];

const areas = {
	customers: {
		title: "Customers",
		summary: "One profile for each customer: company, contacts, quotes, projects, and files.",
		points: ["Assigned salesperson and account manager", "Factory address, GST, and preferred currency", "The customer room collects everything done for that customer"],
		deskRoute: "List/Customer",
		deskLabel: "Open customer list",
	},
	quotations: {
		title: "Quotations",
		summary: "Quotes are prepared from the quotation library and sent to the customer.",
		points: ["Consulting, testing, and renewal formats", "Cost lines grouped by who is paid", "The customer copy never shows laboratory purchase prices"],
		deskRoute: "List/Quotation",
		deskLabel: "Open quotation list",
	},
	projects: {
		title: "Projects",
		summary: "An approved quote becomes a consulting project, a testing project, or both.",
		points: ["Owner, operations person, and certificate dates", "Progress updates and files stay on the project", "Renewal dates are tracked here"],
		deskRoute: "List/Project",
		deskLabel: "Open project list",
	},
	testing: {
		title: "Testing",
		summary: "Test requests and samples for laboratory work.",
		points: ["Product, standard, and tests", "Laboratory allocation", "Sample status from dispatch through the final report"],
	},
	kanban: {
		title: "Project kanban",
		summary: "Projects arranged by stage, so the team can see what is moving and what is stuck.",
		points: ["One column per project stage", "Drag is added when project stages are in place", "This board does not invent project records"],
	},
	laboratories: {
		title: "Laboratories",
		summary: "The laboratory library: accreditation, scope, and test rates.",
		points: ["Accreditation validity", "Standards and tests each laboratory can run", "Purchase prices stay off customer and sales screens"],
	},
	documents: {
		title: "Document requests",
		summary: "Ask a customer for the documents a service needs, using a link that shows only their checklist.",
		points: ["Pending, uploaded, rejected, and frozen rows", "A rejection asks the customer to upload again", "A frozen request locks the customer link"],
	},
	helpdesk: {
		title: "Helpdesk",
		summary: "Customer and internal tickets, separate from the sales pipeline.",
		points: ["Ticket, requester, and status", "Replies stay on the ticket", "This desk does not create tickets yet"],
	},
	calendar: {
		title: "Team calendar",
		summary: "Follow-ups, sample dates, and renewal reminders for the team.",
		points: ["Lead follow-ups when a follow-up date exists", "Certificate renewal dates", "Shared team events"],
		deskRoute: "List/Event",
		deskLabel: "Open events",
	},
	hr: {
		title: "HR",
		summary: "Where an employee sees their own HR records.",
		points: ["Salary slips", "Attendance and leave", "Joining letter and profile"],
	},
};

function open(parts) {
	window.frappe.set_route("insta-crm", ...parts);
}

const titles = {
	overview: "Dashboard",
	leads: "Leads",
	customers: "Customers",
	quotations: "Quotations",
	projects: "Projects",
	testing: "Testing",
	kanban: "Project kanban",
	laboratories: "Laboratories",
	documents: "Document requests",
	helpdesk: "Helpdesk",
	calendar: "Team calendar",
	hr: "HR",
	requirements: "Certification requirements",
	sources: "Lead sources",
	settings: "Settings",
};

function publish() {
	emit("title", titles[screen.value] || "Overview");
	emit("actions", [{ label: "New lead", onClick: () => open(["leads", "new"]) }]);
}

onMounted(publish);
watch(() => props.route, publish);

function desk(route) {
	window.frappe.set_route(route);
}

const logo = "/assets/instacertify/images/" + "instacertify-favicon.png";
</script>

<template>
	<DesktopShell :scroll="false">
		<template #sidebar>
			<Sidebar width="248px">
				<SidebarHeader title="Instacertify" subtitle="CRM">
					<template #prefix>
						<img :src="logo" alt="" class="h-full w-full object-contain" />
					</template>
				</SidebarHeader>
				<SidebarLabel>Work</SidebarLabel>
				<SidebarItem
					v-for="item in work"
					:key="item.id"
					:label="item.label"
					:icon="item.icon"
					:active="screen === item.id"
					@click="open(item.id === 'overview' ? [] : [item.id])"
				/>
				<SidebarLabel>Operations</SidebarLabel>
				<SidebarItem
					v-for="item in operations"
					:key="item.id"
					:label="item.label"
					:icon="item.icon"
					:active="screen === item.id"
					@click="open([item.id])"
				/>
				<SidebarLabel>People</SidebarLabel>
				<SidebarItem
					v-for="item in people"
					:key="item.id"
					:label="item.label"
					:icon="item.icon"
					:active="screen === item.id"
					@click="open([item.id])"
				/>
				<SidebarLabel>Records</SidebarLabel>
				<SidebarItem
					v-for="item in records"
					:key="item.id"
					:label="item.label"
					:icon="item.icon"
					:active="screen === item.id"
					@click="open([item.id])"
				/>
			</Sidebar>
		</template>
		<div class="flex h-full min-h-0 flex-col">
			<header class="flex items-center justify-between gap-3 border-b bg-surface-white px-4 py-2">
				<img :src="logo" alt="" class="hidden h-7 w-7 shrink-0 object-contain sm:block" />
				<div class="flex items-center gap-2">
					<Button @click="desk('notifications')">Notifications</Button>
					<Button @click="desk('instacertify')">Catalogue</Button>
				</div>
			</header>
			<div class="min-h-0 flex-1 overflow-auto bg-surface-gray-1">
				<CrmDashboard v-if="screen === 'overview'" @open="open" />
				<CrmLeads v-else-if="screen === 'leads'" :record="record" :editing="extra === 'edit'" @open="open" />
				<CrmRequirements v-else-if="screen === 'requirements'" :record="record" :lead="extra" @open="open" />
				<CrmSources v-else-if="screen === 'sources'" />
				<CrmArea v-else-if="areas[screen]" v-bind="areas[screen]" />
				<section v-else class="flex flex-col gap-3 p-4">
					<h2 class="text-lg font-semibold">Settings</h2>
					<p class="max-w-2xl text-sm text-ink-gray-6">Catalogue, branding, and Zoho Books settings stay on their existing Desk screens. This page does not change them.</p>
					<div class="flex gap-2">
						<Button variant="solid" @click="desk('instacertify')">Open catalogue</Button>
						<Button @click="desk('instacertify-crm')">Open standard CRM lists</Button>
					</div>
				</section>
			</div>
		</div>
	</DesktopShell>
</template>
