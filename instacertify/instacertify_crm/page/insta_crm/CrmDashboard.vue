<script setup>
import { onMounted, ref } from "vue";
import { Badge, Button, Spinner } from "frappe-ui";
import { DonutChart } from "frappe-ui/charts";

import { call, errorText, leadTheme } from "./crm_api.js";

const emit = defineEmits(["open"]);

const loading = ref(true);
const error = ref("");
const overview = ref(null);

async function load() {
	loading.value = true;
	error.value = "";
	try {
		overview.value = await call("instacertify.crm.overview.crm_overview");
	} catch (caught) {
		error.value = errorText(caught);
	} finally {
		loading.value = false;
	}
}

onMounted(load);

function rows(list) {
	return (list || []).map((row) => ({ label: row.label || "Not set", total: row.total }));
}
</script>

<template>
	<div class="flex flex-col gap-4 p-4">
		<div class="flex items-center justify-between gap-3">
			<div>
				<h2 class="text-lg font-semibold text-ink-gray-9">Dashboard</h2>
				<p class="text-sm text-ink-gray-5">What is happening across leads and certification requirements.</p>
			</div>
			<Button variant="solid" @click="emit('open', ['leads', 'new'])">New lead</Button>
		</div>

		<div v-if="loading" class="flex items-center gap-2 text-sm text-ink-gray-6">
			<Spinner class="h-4 w-4" />
			Loading the pipeline
		</div>
		<div v-else-if="error" class="rounded-lg border border-outline-red-2 bg-surface-red-1 p-3 text-sm text-ink-red-3">
			{{ error }}
			<Button class="ml-2" @click="load">Try again</Button>
		</div>
		<template v-else>
			<div class="grid grid-cols-2 gap-3 lg:grid-cols-4">
				<button class="rounded-xl border bg-surface-white p-4 text-left" @click="emit('open', ['leads'])">
					<div class="text-sm text-ink-gray-5">Total leads</div>
					<div class="mt-1 text-2xl font-semibold text-ink-blue-3">{{ overview.total_leads }}</div>
				</button>
				<button class="rounded-xl border bg-surface-white p-4 text-left" @click="emit('open', ['leads'])">
					<div class="text-sm text-ink-gray-5">New leads</div>
					<div class="mt-1 text-2xl font-semibold text-ink-blue-3">{{ overview.new_leads }}</div>
				</button>
				<button class="rounded-xl border bg-surface-white p-4 text-left" @click="emit('open', ['leads'])">
					<div class="text-sm text-ink-gray-5">Marked Lead or Open</div>
					<div class="mt-1 text-2xl font-semibold text-ink-amber-3">{{ overview.status_lead_or_open }}</div>
				</button>
				<button class="rounded-xl border bg-surface-white p-4 text-left" @click="emit('open', ['requirements'])">
					<div class="text-sm text-ink-gray-5">Service categories in use</div>
					<div v-if="overview.requirements_report === 'unavailable'" class="mt-1 text-lg font-semibold text-ink-gray-6">Not available</div>
					<div v-else class="mt-1 text-2xl font-semibold text-ink-violet-3">{{ overview.by_category.length }}</div>
				</button>
			</div>
			<p class="text-sm text-ink-gray-5">{{ overview.follow_up_note }}</p>
			<div class="grid gap-3 lg:grid-cols-2">
				<div class="h-72 rounded-xl border bg-surface-white p-2">
					<DonutChart title="Leads by status" :data="rows(overview.by_status)" category="label" value="total" />
				</div>
				<div class="h-72 rounded-xl border bg-surface-white p-2">
					<DonutChart title="Leads by source" :data="rows(overview.by_source)" category="label" value="total" />
				</div>
			</div>
			<div class="grid gap-3 lg:grid-cols-2">
				<section class="rounded-xl border bg-surface-white p-4">
					<h3 class="mb-3 text-sm font-semibold text-ink-gray-8">Leads by service category</h3>
					<p v-if="overview.requirements_report === 'unavailable'" class="text-sm text-ink-gray-6">Certification requirements are not available with your permissions.</p>
					<p v-else-if="!overview.by_category.length" class="text-sm text-ink-gray-5">No requirements yet.</p>
					<div v-for="row in overview.by_category || []" :key="row.label" class="mb-2 flex items-center justify-between gap-3 text-sm">
						<span>{{ row.label }}</span>
						<Badge theme="blue" :label="String(row.total)" />
					</div>
				</section>
				<section class="rounded-xl border bg-surface-white p-4">
					<h3 class="mb-3 text-sm font-semibold text-ink-gray-8">Happening now</h3>
					<p v-if="!overview.recent.length" class="text-sm text-ink-gray-5">No leads yet.</p>
					<button
						v-for="lead in overview.recent"
						:key="lead.name"
						class="mb-2 flex w-full items-center justify-between gap-3 rounded-lg px-2 py-1 text-left hover:bg-surface-gray-1"
						@click="emit('open', ['leads', lead.name])"
					>
						<span>
							<span class="block text-sm font-medium text-ink-gray-9">{{ lead.lead_name || lead.company_name || lead.name }}</span>
							<span class="block text-xs text-ink-gray-5">{{ lead.company_name }} · {{ lead.insta_lead_source || "No source" }}</span>
						</span>
						<Badge :theme="leadTheme(lead.status)" :label="lead.status" />
					</button>
				</section>
			</div>
		</template>
	</div>
</template>
