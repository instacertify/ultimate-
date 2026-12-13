<script setup>
import { onMounted, ref } from "vue";
import { Badge, Button, FormControl, Spinner } from "frappe-ui";

import { call, errorText } from "./crm_api.js";

const loading = ref(true);
const error = ref("");
const notice = ref("");
const sources = ref([]);
const source_name = ref("");
const description = ref("");
const canWrite = ref(false);

async function load() {
	loading.value = true;
	error.value = "";
	try {
		const access = await call("instacertify.crm.lead_source.lead_source_access");
		canWrite.value = Boolean(access.can_write);
		sources.value = await call("frappe.client.get_list", {
			doctype: "Lead Source",
			fields: ["name", "active", "description"],
			order_by: "name asc",
			limit_page_length: 100,
		});
	} catch (caught) {
		error.value = errorText(caught);
	} finally {
		loading.value = false;
	}
}

async function createSource() {
	error.value = "";
	notice.value = "";
	if (!source_name.value.trim()) {
		error.value = "Enter a source name.";
		return;
	}
	try {
		await call("frappe.client.insert", {
			doc: { doctype: "Lead Source", source_name: source_name.value.trim(), description: description.value, active: 1 },
		});
		source_name.value = "";
		description.value = "";
		notice.value = "Lead source saved.";
		await load();
	} catch (caught) {
		error.value = errorText(caught);
	}
}

async function toggle(source) {
	try {
		await call("frappe.client.set_value", {
			doctype: "Lead Source",
			name: source.name,
			fieldname: "active",
			value: source.active ? "0" : "1",
		});
		await load();
	} catch (caught) {
		error.value = errorText(caught);
	}
}

onMounted(load);
</script>

<template>
	<div class="flex flex-col gap-3 p-4">
		<h2 class="text-lg font-semibold">Lead sources</h2>
		<p class="text-sm text-ink-gray-5">UTM Source stays a separate ERPNext link. These are Instacertify lead sources.</p>
		<p v-if="!canWrite" class="text-sm text-ink-gray-5">Creating, activating, and deactivating lead sources is limited to Instacertify Management and System Manager.</p>
		<div v-if="error" class="rounded-lg border border-outline-red-2 bg-surface-red-1 p-3 text-sm text-ink-red-3">{{ error }}</div>
		<div v-if="notice" class="rounded-lg border border-outline-green-2 bg-surface-green-1 p-3 text-sm text-ink-green-3">{{ notice }}</div>
		<div v-if="canWrite" class="grid max-w-xl gap-2">
			<FormControl v-model="source_name" label="Source name" type="text" />
			<FormControl v-model="description" label="Description" type="text" />
			<Button variant="solid" class="w-fit" @click="createSource">Save source</Button>
		</div>
		<div v-if="loading" class="flex items-center gap-2 text-sm"><Spinner class="h-4 w-4" /> Loading sources</div>
		<p v-else-if="!sources.length" class="text-sm text-ink-gray-5">No lead sources yet.</p>
		<div v-for="source in sources" :key="source.name" class="flex items-center justify-between rounded-xl border bg-surface-white px-3 py-2">
			<span>
				<span class="block text-sm font-medium">{{ source.name }}</span>
				<span class="block text-xs text-ink-gray-5">{{ source.description || "No description" }}</span>
			</span>
			<span class="flex items-center gap-2">
				<Badge :theme="source.active ? 'green' : 'gray'" :label="source.active ? 'Active' : 'Inactive'" />
				<Button v-if="canWrite" @click="toggle(source)">{{ source.active ? "Deactivate" : "Activate" }}</Button>
			</span>
		</div>
	</div>
</template>
