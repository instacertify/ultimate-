<script setup>
import { computed, onMounted, ref, watch } from "vue";
import { Badge, Button, FormControl, Select, Spinner } from "frappe-ui";

import { LEAD_LIST_FIELDS, LEAD_STATUSES, call, errorText, leadTheme, requirementTheme } from "./crm_api.js";

const props = defineProps({
	record: { type: String, default: "" },
	editing: { type: Boolean, default: false },
});
const emit = defineEmits(["open"]);

const loading = ref(false);
const error = ref("");
const notice = ref("");
const leads = ref([]);
const query = ref("");
const view = ref("list");
const detail = ref(null);
const requirements = ref([]);
const sources = ref([]);
const form = ref(blankLead());

function blankLead() {
	return {
		first_name: "",
		company_name: "",
		email_id: "",
		mobile_no: "",
		status: "Lead",
		insta_lead_source: "",
		city: "",
		country: "",
	};
}

const filtered = computed(() => {
	const text = query.value.trim().toLowerCase();
	if (!text) return leads.value;
	return leads.value.filter((lead) =>
		[lead.lead_name, lead.company_name, lead.email_id, lead.insta_lead_source, lead.name]
			.join(" ")
			.toLowerCase()
			.includes(text)
	);
});

const columns = computed(() =>
	LEAD_STATUSES.map((status) => ({
		status,
		leads: filtered.value.filter((lead) => lead.status === status),
	})).filter((column) => column.leads.length || ["Lead", "Open", "Replied", "Opportunity", "Converted"].includes(column.status))
);

async function loadList() {
	loading.value = true;
	error.value = "";
	try {
		leads.value = await call("frappe.client.get_list", {
			doctype: "Lead",
			fields: LEAD_LIST_FIELDS,
			order_by: "modified desc",
			limit_page_length: 200,
		});
	} catch (caught) {
		error.value = errorText(caught);
	} finally {
		loading.value = false;
	}
}

async function loadSources() {
	sources.value = await call("frappe.client.get_list", {
		doctype: "Lead Source",
		fields: ["name"],
		filters: { active: 1 },
		limit_page_length: 100,
		order_by: "name asc",
	});
}

async function loadDetail(name) {
	loading.value = true;
	error.value = "";
	try {
		detail.value = await call("frappe.client.get", { doctype: "Lead", name });
		requirements.value = await call("frappe.client.get_list", {
			doctype: "Certification Requirement",
			fields: ["name", "requirement_name", "service_category", "status", "assigned_employee", "target_market"],
			filters: { lead: name },
			order_by: "modified desc",
			limit_page_length: 50,
		});
		form.value = {
			first_name: detail.value.first_name || "",
			company_name: detail.value.company_name || "",
			email_id: detail.value.email_id || "",
			mobile_no: detail.value.mobile_no || "",
			status: detail.value.status || "Lead",
			insta_lead_source: detail.value.insta_lead_source || "",
			city: detail.value.city || "",
			country: detail.value.country || "",
		};
	} catch (caught) {
		error.value = errorText(caught);
	} finally {
		loading.value = false;
	}
}

async function saveLead() {
	error.value = "";
	notice.value = "";
	if (!form.value.first_name.trim() && !form.value.company_name.trim()) {
		error.value = "Enter a name or a company.";
		return;
	}
	try {
		if (props.record && props.record !== "new") {
			await call("frappe.client.set_value", {
				doctype: "Lead",
				name: props.record,
				fieldname: form.value,
			});
			notice.value = "Lead saved.";
			emit("open", ["leads", props.record]);
		} else {
			const created = await call("frappe.client.insert", {
				doc: {
					doctype: "Lead",
					naming_series: "CRM-LEAD-.YYYY.-",
					lead_name: form.value.first_name || form.value.company_name,
					...form.value,
				},
			});
			notice.value = "Lead created.";
			emit("open", ["leads", created.name]);
		}
	} catch (caught) {
		error.value = errorText(caught);
	}
}

async function moveLead(lead, status) {
	try {
		await call("frappe.client.set_value", { doctype: "Lead", name: lead.name, fieldname: "status", value: status });
		lead.status = status;
	} catch (caught) {
		error.value = errorText(caught);
	}
}

function refresh() {
	if (!props.record) loadList();
	else if (props.record !== "new") loadDetail(props.record);
	else form.value = blankLead();
}

watch(() => [props.record, props.editing], refresh, { immediate: true });
onMounted(loadSources);
</script>

<template>
	<div class="flex h-full min-h-0 flex-col gap-3 p-4">
		<div v-if="error" class="rounded-lg border border-outline-red-2 bg-surface-red-1 p-3 text-sm text-ink-red-3">{{ error }}</div>
		<div v-if="notice" class="rounded-lg border border-outline-green-2 bg-surface-green-1 p-3 text-sm text-ink-green-3">{{ notice }}</div>

		<template v-if="!record">
			<div class="flex flex-wrap items-center gap-2">
				<FormControl v-model="query" type="text" placeholder="Search name, company, email, or source" class="min-w-64 flex-1" />
				<Button :variant="view === 'list' ? 'solid' : 'subtle'" @click="view = 'list'">List</Button>
				<Button :variant="view === 'board' ? 'solid' : 'subtle'" @click="view = 'board'">Board</Button>
				<Button variant="solid" @click="emit('open', ['leads', 'new'])">New lead</Button>
			</div>
			<div v-if="loading" class="flex items-center gap-2 text-sm text-ink-gray-6"><Spinner class="h-4 w-4" /> Loading leads</div>
			<p v-else-if="!filtered.length" class="text-sm text-ink-gray-5">No leads match this search.</p>
			<div v-else-if="view === 'list'" class="min-h-0 flex-1 overflow-auto rounded-xl border bg-surface-white">
				<button
					v-for="lead in filtered"
					:key="lead.name"
					class="flex w-full items-center justify-between gap-3 border-b px-3 py-2 text-left last:border-b-0 hover:bg-surface-gray-1"
					@click="emit('open', ['leads', lead.name])"
				>
					<span>
						<span class="block text-sm font-medium">{{ lead.lead_name || lead.company_name || lead.name }}</span>
						<span class="block text-xs text-ink-gray-5">{{ lead.company_name || "No company" }} · {{ lead.email_id || "No email" }} · {{ lead.insta_lead_source || "No source" }}</span>
					</span>
					<Badge :theme="leadTheme(lead.status)" :label="lead.status" />
				</button>
			</div>
			<div v-else class="flex min-h-0 flex-1 gap-3 overflow-x-auto">
				<section v-for="column in columns" :key="column.status" class="flex w-64 shrink-0 flex-col rounded-xl border bg-surface-gray-1">
					<header class="flex items-center justify-between px-3 py-2">
						<Badge :theme="leadTheme(column.status)" :label="column.status" />
						<span class="text-xs text-ink-gray-5">{{ column.leads.length }}</span>
					</header>
					<div class="flex flex-col gap-2 overflow-auto p-2">
						<article v-for="lead in column.leads" :key="lead.name" class="rounded-lg bg-surface-white p-2 shadow-sm">
							<button class="block w-full text-left" @click="emit('open', ['leads', lead.name])">
								<span class="block text-sm font-medium">{{ lead.lead_name || lead.company_name }}</span>
								<span class="block text-xs text-ink-gray-5">{{ lead.insta_lead_source || "No source" }}</span>
							</button>
							<Select
								class="mt-2"
								:model-value="lead.status"
								:options="LEAD_STATUSES.map((status) => ({ label: status, value: status }))"
								@update:model-value="moveLead(lead, $event)"
							/>
						</article>
					</div>
				</section>
			</div>
		</template>

		<template v-else-if="record === 'new' || editing">
			<h2 class="text-lg font-semibold">{{ record === "new" ? "New lead" : "Edit lead" }}</h2>
			<div class="grid max-w-3xl gap-3 md:grid-cols-2">
				<FormControl v-model="form.first_name" label="First name" type="text" />
				<FormControl v-model="form.company_name" label="Company" type="text" />
				<FormControl v-model="form.email_id" label="Email" type="email" />
				<FormControl v-model="form.mobile_no" label="Mobile" type="text" />
				<FormControl v-model="form.city" label="City" type="text" />
				<FormControl v-model="form.country" label="Country" type="text" />
				<Select :model-value="form.status" :options="LEAD_STATUSES.map((status) => ({ label: status, value: status }))" @update:model-value="form.status = $event" />
				<Select
					:model-value="form.insta_lead_source"
					:options="[{ label: 'No source', value: '' }, ...sources.map((source) => ({ label: source.name, value: source.name }))]"
					@update:model-value="form.insta_lead_source = $event"
				/>
			</div>
			<div class="flex gap-2">
				<Button variant="solid" @click="saveLead">Save</Button>
				<Button @click="emit('open', record === 'new' ? ['leads'] : ['leads', record])">Cancel</Button>
			</div>
		</template>

		<template v-else>
			<div v-if="loading" class="flex items-center gap-2 text-sm"><Spinner class="h-4 w-4" /> Loading lead</div>
			<template v-else-if="detail">
				<div class="flex flex-wrap items-start justify-between gap-3">
					<div>
						<h2 class="text-lg font-semibold">{{ detail.lead_name || detail.company_name }}</h2>
						<p class="text-sm text-ink-gray-5">{{ detail.company_name }} · {{ detail.name }}</p>
					</div>
					<div class="flex gap-2">
						<Badge :theme="leadTheme(detail.status)" :label="detail.status" />
						<Button @click="emit('open', ['leads', detail.name, 'edit'])">Edit</Button>
					</div>
				</div>
				<div class="grid gap-3 md:grid-cols-2">
					<section class="rounded-xl border bg-surface-white p-4 text-sm">
						<h3 class="mb-2 font-semibold">Contact</h3>
						<p>{{ detail.email_id || "No email" }}</p>
						<p>{{ detail.mobile_no || detail.phone || "No phone" }}</p>
						<p>{{ [detail.city, detail.country].filter(Boolean).join(", ") || "No location" }}</p>
					</section>
					<section class="rounded-xl border bg-surface-white p-4 text-sm">
						<h3 class="mb-2 font-semibold">Attribution</h3>
						<p>Lead source: {{ detail.insta_lead_source || "Not set" }}</p>
						<p>UTM source: {{ detail.utm_source || "Not set" }}</p>
						<p>Owner: {{ detail.lead_owner || "Not set" }}</p>
					</section>
				</div>
				<section>
					<div class="mb-2 flex items-center justify-between">
						<h3 class="font-semibold">Certification requirements</h3>
						<Button variant="solid" @click="emit('open', ['requirements', 'new', detail.name])">Add requirement</Button>
					</div>
					<p v-if="!requirements.length" class="text-sm text-ink-gray-5">This lead has no requirements yet.</p>
					<div class="grid gap-3 md:grid-cols-2">
						<button
							v-for="item in requirements"
							:key="item.name"
							class="rounded-xl border bg-surface-white p-4 text-left"
							@click="emit('open', ['requirements', item.name])"
						>
							<span class="block font-medium">{{ item.requirement_name }}</span>
							<span class="mt-2 flex flex-wrap gap-2">
								<Badge theme="blue" :label="item.service_category" />
								<Badge :theme="requirementTheme(item.status)" :label="item.status" />
							</span>
							<span class="mt-2 block text-xs text-ink-gray-5">{{ item.assigned_employee || "Unassigned" }} · {{ item.target_market || "No target market" }}</span>
						</button>
					</div>
				</section>
			</template>
		</template>
	</div>
</template>
