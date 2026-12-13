import { mountVueIsland } from "@framework/ui/island";

import Page from "./insta_crm.vue";

export const mount = (el, context) => mountVueIsland(el, { ...context, component: Page });
