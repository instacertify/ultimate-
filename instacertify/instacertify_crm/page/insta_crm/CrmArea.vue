<script setup>
import { Button } from "frappe-ui";

const props = defineProps({
	title: { type: String, required: true },
	summary: { type: String, required: true },
	points: { type: Array, default: () => [] },
	deskRoute: { type: String, default: "" },
	deskLabel: { type: String, default: "" },
});

function openDesk() {
	if (props.deskRoute) {
		window.frappe.set_route(props.deskRoute);
	}
}
</script>

<template>
	<section class="flex flex-col gap-3 p-4">
		<h2 class="text-lg font-semibold text-ink-gray-9">{{ title }}</h2>
		<p class="max-w-2xl text-sm text-ink-gray-6">{{ summary }}</p>
		<ul class="max-w-2xl list-disc space-y-1 pl-5 text-sm text-ink-gray-7">
			<li v-for="point in points" :key="point">{{ point }}</li>
		</ul>
		<div v-if="deskRoute">
			<Button variant="solid" @click="openDesk">{{ deskLabel }}</Button>
		</div>
	</section>
</template>
