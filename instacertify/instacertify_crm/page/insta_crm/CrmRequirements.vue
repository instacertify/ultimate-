<script setup>
import { onMounted, ref, watch } from "vue";
import { Badge, Button, FormControl, Select, Spinner, Textarea } from "frappe-ui";

import { REQUIREMENT_STATUSES, call, errorText, requirementTheme } from "./crm_api.js";

const props = defineProps({
	record: { type: String, default: "" },
	lead: { type: String, default: "" },
});
const emit = defineEmits(["open"]);

const loading = ref(false);
const error = ref("");
const notice = ref("");
const rows = ref([]);
const doc = ref(null);
const canSeeInternal = ref(false);
const categories = ref([]);
const standards = ref([]);
const form = ref(blank());

function blank() {
	return {
		requirement_name: "",
		service_category: "",
		status: "Open",
		lead: props.lead || "",
		assigned_employee: "",
		target_market: "",
		notes: "",
		internal_notes: "",
		products: [{ product_name: "", brand: "", model: "", quantity: 1, manufacturer: "" }],
		standards: [{ standard: "" }],
	};
}

async function loadLists() {
	categories.value = await call("frappe.client.get_list", {
		doctype: "Service Category",
		fields: ["name"],
		limit_page_length: 50,
		order_by: "name asc",
	});
	standards.value = await call("frappe.client.get_list", {
		doctype: "Standard",
		fields: ["name", "standard_name"],
		limit_page_length: 100,
		order_by: "name asc",
	});
}

async function loadBoard() {
	loading.value = true;
	error.value = "";
	try {
		rows.value = await call("frappe.client.get_list", {
			doctype: "Certification Requirement",
			fields: ["name", "requirement_name", "service_category", "status", "lead", "assigned_employee", "target_market", "modified"],
			order_by: "modified desc",
			limit_page_length: 200,
		});
	} catch (caught) {
		error.value = errorText(caught);
	} finally {
		loading.value = false;
	}
}

async function loadOne(name) {
	loading.value = true;
	error.value = "";
	try {
		const loaded = await call("frappe.client.get", { doctype: "Certification Requirement", name });
		doc.value = loaded;
		canSeeInternal.value = typeof loaded.internal_notes === "string";
		form.value = {
			requirement_name: loaded.requirement_name || "",
			service_category: loaded.service_category || "",
			status: loaded.status || "Open",
			lead: loaded.lead || "",
			assigned_employee: loaded.assigned_employee || "",
			target_market: loaded.target_market || "",
			notes: loaded.notes || "",
			internal_notes: canSeeInternal.value ? loaded.internal_notes || "" : "",
			products: (loaded.products || []).map((row) => ({
				name: row.name,
				product_name: row.product_name || "",
				brand: row.brand || "",
				model: row.model || "",
				quantity: row.quantity || 1,
				manufacturer: row.manufacturer || "",
			})),
			standards: (loaded.standards || []).map((row) => ({ name: row.name, standard: row.standard || "" })),
		};
		if (!form.value.products.length) form.value.products.push({ product_name: "", brand: "", model: "", quantity: 1, manufacturer: "" });
		if (!form.value.standards.length) form.value.standards.push({ standard: "" });
	} catch (caught) {
		error.value = errorText(caught);
	} finally {
		loading.value = false;
	}
}

function payload() {
	const docPayload = {
		doctype: "Certification Requirement",
		requirement_name: form.value.requirement_name,
		service_category: form.value.service_category,
		status: form.value.status,
		lead: form.value.lead,
		assigned_employee: form.value.assigned_employee,
		target_market: form.value.target_market,
		notes: form.value.notes,
		products: form.value.products,
		standards: form.value.standards,
	};
	if (props.record && props.record !== "new") docPayload.name = props.record;
	if (canSeeInternal.value) docPayload.internal_notes = form.value.internal_notes;
	return docPayload;
}

async function save() {
	error.value = "";
	notice.value = "";
	if (!form.value.requirement_name.trim()) {
		error.value = "Enter a requirement title.";
		return;
	}
	if (!form.value.service_category) {
		error.value = "Choose a service category.";
		return;
	}
	if (!form.value.lead.trim()) {
		error.value = "Enter the Lead this requirement belongs to.";
		return;
	}
	try {
		const saved = await call("instacertify.crm.requirement_form.save_requirement", { doc: payload() });
		notice.value = "Requirement saved.";
		if (props.record && props.record !== "new") await loadOne(props.record);
		else emit("open", ["requirements", saved.name]);
	} catch (caught) {
		error.value = errorText(caught);
	}
}

function refresh() {
	if (!props.record) loadBoard();
	else if (props.record === "new") {
		doc.value = null;
		canSeeInternal.value = true;
		form.value = blank();
		form.value.lead = props.lead || "";
	} else loadOne(props.record);
}

watch(() => [props.record, props.lead], refresh, { immediate: true });
onMounted(loadLists);
</script>

<template>
	<div class="flex h-full min-h-0 flex-col gap-3 overflow-auto p-4">
		<div v-if="error" class="rounded-lg border border-outline-red-2 bg-surface-red-1 p-3 text-sm text-ink-red-3">{{ error }}</div>
		<div v-if="notice" class="rounded-lg border border-outline-green-2 bg-surface-green-1 p-3 text-sm text-ink-green-3">{{ notice }}</div>
		<template v-if="!record">
			<div class="flex items-center justify-between">
				<h2 class="text-lg font-semibold">Certification requirements</h2>
				<Button variant="solid" @click="emit('open', ['requirements', 'new'])">New requirement</Button>
			</div>
			<div v-if="loading" class="flex items-center gap-2 text-sm"><Spinner class="h-4 w-4" /> Loading requirements</div>
			<p v-else-if="!rows.length" class="text-sm text-ink-gray-5">No requirements yet.</p>
			<button
				v-for="item in rows"
				:key="item.name"
				class="rounded-xl border bg-surface-white p-3 text-left"
				@click="emit('open', ['requirements', item.name])"
			>
				<span class="flex items-center justify-between gap-3">
					<span class="font-medium">{{ item.requirement_name }}</span>
					<Badge :theme="requirementTheme(item.status)" :label="item.status" />
				</span>
				<span class="mt-1 block text-xs text-ink-gray-5">{{ item.service_category }} · {{ item.lead }} · {{ item.assigned_employee || "Unassigned" }} · {{ item.target_market || "No target market" }}</span>
			</button>
		</template>
		<template v-else>
			<div v-if="loading && record !== 'new'" class="flex items-center gap-2 text-sm"><Spinner class="h-4 w-4" /> Loading requirement</div>
			<template v-else>
				<h2 class="text-lg font-semibold">{{ record === "new" ? "New requirement" : form.requirement_name }}</h2>
				<div class="grid max-w-4xl gap-3 md:grid-cols-2">
					<FormControl v-model="form.requirement_name" label="Title" type="text" />
					<FormControl v-model="form.lead" label="Lead" type="text" />
					<Select
						:model-value="form.service_category"
						:options="categories.map((row) => ({ label: row.name, value: row.name }))"
						@update:model-value="form.service_category = $event"
					/>
					<Select
						:model-value="form.status"
						:options="REQUIREMENT_STATUSES.map((status) => ({ label: status, value: status }))"
						@update:model-value="form.status = $event"
					/>
					<FormControl v-model="form.assigned_employee" label="Assigned employee" type="text" />
					<FormControl v-model="form.target_market" label="Target market" type="text" />
				</div>
				<label class="block max-w-4xl text-sm">
					<span class="mb-1 block text-ink-gray-6">Customer notes</span>
					<Textarea v-model="form.notes" />
				</label>
				<label v-if="canSeeInternal" class="block max-w-4xl text-sm">
					<span class="mb-1 block text-ink-violet-2">Internal notes</span>
					<Textarea v-model="form.internal_notes" />
				</label>
				<section class="max-w-4xl">
					<div class="mb-2 flex items-center justify-between">
						<h3 class="font-semibold">Products</h3>
						<Button @click="form.products.push({ product_name: '', brand: '', model: '', quantity: 1, manufacturer: '' })">Add product</Button>
					</div>
					<div v-for="(product, index) in form.products" :key="product.name || index" class="mb-2 grid gap-2 md:grid-cols-6">
						<FormControl v-model="product.product_name" type="text" placeholder="Product" />
						<FormControl v-model="product.brand" type="text" placeholder="Brand" />
						<FormControl v-model="product.model" type="text" placeholder="Model" />
						<FormControl v-model="product.quantity" type="number" placeholder="Qty" />
						<FormControl v-model="product.manufacturer" type="text" placeholder="Manufacturer" />
						<Button @click="form.products.splice(index, 1)">Remove</Button>
					</div>
				</section>
				<section class="max-w-4xl">
					<div class="mb-2 flex items-center justify-between">
						<h3 class="font-semibold">Standards</h3>
						<Button @click="form.standards.push({ standard: '' })">Add standard</Button>
					</div>
					<div v-for="(row, index) in form.standards" :key="row.name || index" class="mb-2 flex gap-2">
						<Select
							class="flex-1"
							:model-value="row.standard"
							:options="[{ label: 'None', value: '' }, ...standards.map((item) => ({ label: item.standard_name ? item.name + ' — ' + item.standard_name : item.name, value: item.name }))]"
							@update:model-value="row.standard = $event"
						/>
						<Button @click="form.standards.splice(index, 1)">Remove</Button>
					</div>
				</section>
				<div class="flex gap-2">
					<Button variant="solid" @click="save">Save</Button>
					<Button v-if="form.lead" @click="emit('open', ['leads', form.lead])">Back to lead</Button>
				</div>
			</template>
		</template>
	</div>
</template>
