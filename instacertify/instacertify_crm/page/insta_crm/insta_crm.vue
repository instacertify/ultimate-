<script setup>
import { computed, onMounted, watch } from "vue";
import { Button, DesktopShell, Sidebar, SidebarHeader, SidebarItem, SidebarLabel } from "frappe-ui";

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

const items = [
	{ id: "overview", label: "Overview", icon: "lucide-layout-dashboard" },
	{ id: "leads", label: "Leads", icon: "lucide-users" },
	{ id: "requirements", label: "Certification requirements", icon: "lucide-badge-check" },
	{ id: "sources", label: "Lead sources", icon: "lucide-radio" },
	{ id: "settings", label: "Settings", icon: "lucide-settings" },
];

function open(parts) {
	window.frappe.set_route("insta-crm", ...parts);
}

const titles = {
	overview: "Overview",
	leads: "Leads",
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
				<SidebarLabel>CRM</SidebarLabel>
				<SidebarItem
					v-for="item in items"
					:key="item.id"
					:label="item.label"
					:icon="item.icon"
					:active="screen === item.id"
					@click="open(item.id === 'overview' ? [] : [item.id])"
				/>
				<SidebarLabel class="hidden sm:flex">Later</SidebarLabel>
				<p class="hidden px-3 py-2 text-xs text-ink-gray-5 sm:block">Customers, projects, laboratories, documents, and reports come later. They are not part of this screen.</p>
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
