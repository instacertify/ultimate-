# Instacertify Development Master Plan

Status: approved in principle, amended before stage 1. This document is the plan the stage 1 skeleton follows. It is not a claim that any module has been installed, migrated, or exercised on a Frappe site.

Repository: `instacertify/ultimate-`. Custom app name: `instacertify`. Framework pin: Frappe v16.63.0 and ERPNext v16.63.0. Zoho Books stays the accounting source of truth. Frappe and ERPNext core files stay unmodified.

## 1. Existing repository inventory

Before this branch, the repository contained:

| Path | What it is |
|---|---|
| `README.md` | Title only, on `CURSOR` at `7b5782d` |
| `qa-ops/qa-backup.sh`, `qa-restore-test.sh`, `qa-rollback.sh`, `qa-deploy.sh` | Recovery scripts, contract `2026-12-13.2`, on PR #1 (`bad531d`) |
| `qa-ops/execution-pack/` and `qa-ops/runbooks/Capacity-QA-Runbook.md` | QA execution pack, on PR #2 (`7610390`) |

There was no Frappe app, DocType, frontend, or Zoho client. PR #1 and PR #2 stay open and are not the base of application work. This branch is cut from `CURSOR` and does not contain `qa-ops/`.

## 2. Current development status

Stage 1 is the app skeleton, the initial masters, roles, one Desk workspace, and structural tests. CRM, customers, quotations, laboratories, samples, projects, documents, HRMS screens, dashboards, and Zoho synchronisation are specified below and are not implemented.

The QA scripts have been statically reviewed. They have not been executed on a QA server from this workspace. Nothing in this repository has been installed on the Hostinger VPS.

## 3. Existing code and reusable components

No business code existed to reuse. Stage 1 adds the first application code. Later modules reuse ERPNext `Lead`, `Opportunity`, `Customer`, `Contact`, `Address`, `Item`, `Quotation`, `Project`, and `Task`, plus Frappe HR for employees. Domain records that ERPNext does not model live in this app.

## 4. Application architecture

One custom app, `instacertify`, installed beside ERPNext. `required_apps = ["erpnext"]`.

| Concern | Where it lives |
|---|---|
| Leads, customers, contacts, addresses, items, quotations, project tasks | ERPNext DocTypes, extended later by custom fields from this app |
| Service catalogue, laboratories, samples, certification projects, controlled documents, forecast snapshots, Zoho mirrors | DocTypes in `instacertify` |
| Employees, attendance, leave | Frappe HR, when `hrms` is installed on a bench |
| Long sync and forecast jobs | Frappe background jobs |
| Secrets | Password fields on `Zoho Books Settings`. Never in Git |

ERPNext General Ledger, Sales Invoice, and Payment Entry are not the books. Invoiced and collected amounts come from Zoho mirrors.

Python on a Frappe v16.63.0 bench is `>=3.14`, which is what `frappe/utils/boilerplate.py` at tag `v16.63.0` declares. The app declares `requires-python >= 3.14`. GitHub Actions runs the structural tests on Python 3.14. This cloud workspace is Python 3.12.3, so a local run here uses 3.12 only because that is the interpreter installed. Python 3.12 is not a second CI version. Neither run installs the app.

## 5. DocTypes and relationships

### Stage 1, implemented in this branch

| DocType | Purpose | Relationships |
|---|---|---|
| Service Category | Catalogue of BIS, CRS, ISI, FMCS, WPC, IMEI-DOT, GSMA TAC, EPR, LMPC, SABER, SFDA, Product Testing, Testing Equipment | Parent of Standard and Certification Service Profile |
| Standard | Regulation or test standard | Required link to Service Category |
| Certification Service Profile | Sellable service definition | Required Service Category. Child table Certification Service Standard, at least one Standard. Optional link to ERPNext Item. `default_internal_cost` at permlevel 1 |
| Zoho Books Settings | Single. Sandbox or mock flags and empty credential fields | No operational sync |

`Certification Service Profile.item` stays optional until the quotation module exists, because requiring an Item would block the master on an empty Item list.

### Later, not implemented

| DocType | Relationships |
|---|---|
| Laboratory | Optional Supplier. Accreditation rows. Capability rows |
| Lab Accreditation | Laboratory, body, number, scope, valid from, valid to |
| Lab Capability | Laboratory, Standard, test name, product category, buy rate, sell rate, turnaround. Many laboratories may share one standard and test |
| Certification Project | Customer, Quotation, Opportunity, ERPNext Project, chosen Laboratory and Lab Capability |
| Sample and Sample Movement | Certification Project and Customer |
| Controlled Document | File, version, expiry, link to Customer, Certification Project, or Laboratory |
| Revenue Snapshot | One row per source record, layer, period, service category, and currency |
| Forecast Target | Period, service category, target amount, currency |
| Zoho Sync Log | Local document, Zoho id, payload hash, status, error, attempt, next retry |
| Zoho Invoice, Zoho Payment, Zoho Credit Note | Mirrors keyed by Zoho id |

Quotation revisions use ERPNext amend. Milestones use ERPNext Task on the linked Project. A Certification Project does not copy Zoho invoices into ERPNext accounting tables.

## 6. Module roadmap

A module is complete only when its server logic, permissions, workflow, and tests exist. Screens alone do not count.

| Module | Stage 1 | Later work |
|---|---|---|
| A. CRM | Not started | Lead and Opportunity extensions, service category, assignment, follow-up, conversion |
| B. Customer | Not started | GST and registration fields, document links, history |
| C. Quotation | Not started | See section 7 |
| D. Laboratory | Not started | See section 8 |
| E. Sample | Not started | Identity, movements, courier, receipt, return or disposal |
| F. Project | Not started | See section 9 |
| G. Documents | Not started | Controlled Document, versions, expiry, role access |
| H. HRMS | Not started | Frappe HR. Assignment and a workload report |
| I. Dashboards | Workspace links only | Charts after Revenue Snapshot exists |
| Zoho | Settings Single and the rules in section 10 | Client, OAuth, sync, retry, reconciliation |
| Forecast | Not started | Five layers in section 11 |

## 7. Quotation and profitability

Not implemented. Specified now so the later DocType fields and permissions have a fixed meaning.

One ERPNext Quotation holds many service lines. Each line stores:

- Service, from Certification Service Profile, and the ERPNext Item.
- Laboratory, when a test is priced from a Lab Capability.
- Internal laboratory buy cost. Permission level above the sales form.
- Selling price.
- Discount.
- Taxes, using ERPNext tax templates.
- Line gross margin and margin percent.

Definitions:

- Net selling amount is the line amount after discount and before tax.
- Internal cost is the buy cost recorded for that line.
- Gross margin is net selling amount minus internal cost.
- Margin percent is gross margin divided by net selling amount. A zero net selling amount stores a null percent and does not divide.
- Tax is reported beside the quotation. It is not part of gross margin.

Revisions use ERPNext amendment. The amended document keeps the previous name.

Workflow to implement with that module: Draft, Pending Internal Approval, Internally Approved, Sent to Customer, Accepted, Rejected. Customer acceptance creates the Certification Project. It does not create a Sales Invoice.

The branded PDF is an ERPNext print format. The print format omits internal cost and margin unless the printed copy is an internal copy restricted to roles that can read those fields.

Sales users do not receive read permission on cost and margin fields. Hiding the fields in JavaScript is not the control.

## 8. Laboratory management

Not implemented.

A test requirement is a Standard plus a test name. Lab Capability may exist many times for that pair, once per laboratory. Comparison is a query of those rows showing buy rate, sell rate, turnaround, and whether the laboratory has an accreditation whose scope covers the standard and whose valid-to date is on or after the quotation date.

Assignment stores the chosen Laboratory and Lab Capability on the Certification Project or the quotation line. Historical performance is computed from completed projects: promised turnaround against actual completion, and a count of completed assignments. It is not a free-text score entered at directory setup.

Accreditation validity is data on Lab Accreditation. A capability whose accreditation is expired remains visible and is marked ineligible for new assignment.

## 9. Project profitability

Not implemented. Certification Project will store operational numbers, not Zoho ledger rows.

| Field | Meaning |
|---|---|
| Quotation value | Accepted quotation grand total before using it as revenue accounts |
| Estimated laboratory cost | Sum of buy costs from the assigned capabilities at acceptance |
| Actual laboratory cost | Sum of buy costs recorded when the lab invoice or agreed actual is entered on the project |
| Other project expenses | Child rows for non-lab costs. They are not Journal Entries |
| Project owner | User |
| Employee assignments | Child rows of employee and responsibility |
| Milestones | ERPNext Tasks on the linked Project |
| Delivery deadline | Date |
| Profitability | Quotation value minus actual laboratory cost minus other expenses, once actuals exist. Before that, the estimate uses estimated laboratory cost and is labelled as an estimate |
| Completion status | Open, In progress, Delivered, Closed, Cancelled |

Invoiced and collected amounts are read from Zoho mirrors in reports. They are not copied into ERPNext Payment Entry or Sales Invoice.

## 10. Zoho Books integration

Stage 1 stores settings and rejects a record that has both sandbox mode and mock mode off. No OAuth flow, HTTP client, or sync job exists.

Rules for the later client:

**Customer matching.** Stop at the first unique match, in this order: stored Zoho contact id, GSTIN, primary email, exact customer name. If more than one local customer matches, do not create or update either row. If Zoho already has that GSTIN, store the existing Zoho id. Never insert a second Zoho contact for the same GSTIN.

**Zoho id mapping.** `zoho_contact_id` on Customer, `zoho_estimate_id` on Quotation, and Zoho id as the key of each mirror. Zoho Sync Log stores local DocType, local name, Zoho module, Zoho id, and a hash of the payload that last succeeded.

**OAuth.** Authorization code against the sandbox accounts host. Client id, client secret, and refresh token live in Password fields on Zoho Books Settings. Only System Manager can read that DocType. Tokens are excluded from logs, snapshots, and Git. A 401 refreshes once. A second 401 fails that attempt.

**Conflicts.** Zoho wins for invoice, payment, credit note, outstanding, and invoice status. The local quotation wins until the estimate push succeeds. After that, a revision updates the same estimate while it is not invoiced, and creates a new estimate after invoicing. If GSTIN changed on both sides since the last successful sync, log a conflict and do not overwrite.

**Idempotency.** Upsert by the stored Zoho id. Mirror names are the Zoho id, so a second pull updates one row. A sync whose payload hash equals the last successful hash is a no-op.

**Retries.** Five attempts. Delays of 1 minute, 5 minutes, 15 minutes, 1 hour, and 6 hours. HTTP 429 and 5xx retry. Other 4xx do not. Each failure appends a Zoho Sync Log row with the error text and the next attempt time.

**Manual sync and reconciliation.** A later action queues one document. A reconciliation report lists accepted quotations without an estimate id, Zoho invoices without a mirror, and amount mismatches. The report does not silently repair them.

Development uses sandbox mode or mock mode. Live credentials are rejected by `Zoho Books Settings` validation.

## 11. Revenue reporting

Five layers stay in separate rows. They are never added into one unlabeled total.

| Layer | Source | Amount |
|---|---|---|
| Potential | Open Opportunity | Opportunity value |
| Weighted | Same Opportunity | Value times probability. Stored as its own amount |
| Accepted | Accepted Quotation | Quotation value |
| Invoiced | Zoho Invoice mirror | Zoho invoice total |
| Collected | Zoho Payment mirror | Payment amount |

An accepted quotation removes its opportunity from potential and weighted. Invoiced does not replace accepted. Collected does not replace invoiced. Outstanding is invoiced minus collected minus credit notes, reported as a balance, not as a sixth revenue class.

Each Revenue Snapshot row stores layer, period type (month, quarter, or year), period start, period end, service category, currency, amount, source DocType, source name, source line, and computed time. The unique key is layer, period type, period start, service category, currency, source DocType, source name, and source line. That key is what prevents double counting.

Forecast Target is compared with each layer on its own. Variance is labelled with the layer name.

Monthly rows are the base. Quarterly and annual reports sum snapshot rows inside the period for one layer, one category, and one currency. They do not sum across layers.

## 12. UI architecture

Evaluated before stage 1. No separate frontend is included. This was a source inspection, not a built or browser-tested UI.

Evidence read from the Frappe tag `v16.63.0`:

- The tag contains `island-toolchain/` and `ui/`.
- `island-toolchain/package.json` depends on `frappe-ui` at git commit `85de151a6937f61fc4bf46ff71a3ae40eb0ac2f0`, Vue `^3.5.41`, Tailwind CSS `^3.4.19`, and Vite `^8.1.5`.
- The v16.60.0 release (17 November 2026), which is earlier than the pin, added Vue Islands, a Vue Component field, Desk charts on frappe-ui charts, and a mobile Desk layout. The 16.63.0 tree still contains the island toolchain.
- npm `frappe-ui` 1.3.0 (4 December 2026) documents Node `>=20.19.0`, Vue `>=3.5`, Tailwind `>=3.4.2 <4`, and Vite `>=5`. It provides form controls, lists, charts, sidebars, and `useCall`, `useList`, and `useDoc` against the Frappe API. Those calls inherit DocType permissions. The framework pin is a git commit, not necessarily npm 1.3.0. The island toolchain also pins VueUse 11, while the npm 1.3.0 migration notes ask for VueUse 14. Mixing those lines is a drift risk.
- Node.js 24 meets the npm package's declared Node minimum. This workspace has Node v22.24.0. Neither Node 24 nor the island toolchain was installed here.

What Frappe UI can cover later, inside this app: quotation review screens, laboratory comparison, and the forecast dashboard, as Vue Islands or a Vue Component field on a Desk form. Navigation for masters is a Workspace. Data tables and forms for stage 1 are Desk list and form views, which already enforce permlevel.

What was rejected: a second SPA on the latest npm `frappe-ui`. It would reimplement child tables, workflows, permissions, and list filters, and it can drift from the Vue, Vite, and VueUse versions Desk already pins.

Maintainability rule: additive islands and workspaces stay in this app. Overriding Desk Form, List, or Grid is out of scope. A dock export needs a developer-mode site and is not in stage 1. Until that export exists, Desk shows the workspace through the standard switcher.

Stage 1 ships `Workspace` `Instacertify` with links to Service Category, Standard, and Certification Service Profile. Zoho Books Settings is omitted from the workspace so the credential screen is not advertised. System Manager reaches it by name.

## 13. Permissions and security

Server-side DocType permissions and field permlevel are the control. Client scripts are not used to hide cost or tokens.

### Stage 1 matrix

`C` create, `R` read, `W` write, `D` delete. Permlevel 1 on Certification Service Profile is `default_internal_cost` only. Zoho credential fields are permlevel 1, and the only role on that DocType is System Manager.

| Role | Service Category and Standard | Certification Service Profile | Internal cost | Zoho Books Settings | Workspace |
|---|---|---|---|---|---|
| System Manager | CRWD | CRWD at permlevel 0 and 1 | Read and write | CRWD, including secrets | Yes |
| Instacertify Management | Read | Read at permlevel 0 and 1 | Read | None | Yes |
| Instacertify Lab | Read | Read at permlevel 0 and 1 | Read | None | Yes |
| Instacertify Sales | Read | Read at permlevel 0. No export and no print | None | None | Yes |
| Instacertify Projects | Read | Read at permlevel 0 | None | None | Yes |
| Instacertify Documents | None | None | None | None | No |

Sales does not receive management forecast records or Zoho configuration. Those DocTypes do not exist yet, and the role has no permission row that would grant them later by default. Forecast and Zoho mirror read is planned for Instacertify Management only, plus System Manager. Project profitability fields that expose cost are planned at permlevel 1 for Management, Lab, and Projects, still excluding Sales. That later split is not created in this branch.

Write access to the stage 1 masters is System Manager only. The other roles read.

Roles are created idempotently on install and migrate. They are not fixtures checked into a site export. Password fields stay empty. `sandbox_mode` defaults on.

Validation that still needs a bench before it can be called runtime-proven: print and export honor permlevel; workspace role rows hide the page; Password fields stay out of logs.

## 14. Testing strategy

Stage 1 tests are Python unit tests that load the app's rules and JSON. They do not boot Frappe, MariaDB, or Redis. They check:

- Sandbox or mock is required.
- A service profile requires a category and at least one standard.
- The thirteen service categories and five custom roles match the plan.
- Permission rows match the matrix, including the absence of Sales on cost and the absence of every non-System-Manager role on Zoho Books Settings.
- The workspace links are only the three catalogue DocTypes.
- CRM, quotation, laboratory, sample, and project DocTypes are absent.
- `qa-ops/` is absent on this branch.
- `CertificationServiceProfile.validate` and `ZohoBooksSettings.validate` turn `ProfileLinkRequired` and `SandboxRequired` into `frappe.throw(..., frappe.ValidationError)`. That test stubs `frappe` and does not boot a site.

A later bench run is still required for migrate, role creation, document insert, and permission checks inside Frappe. Those were not run. The QA execution pack remains the release-candidate procedure on the isolated QA server. It has not been executed.

## 15. Risks and limitations

- This workspace cannot migrate the app. Python here is 3.12.3. The framework pin requires 3.14 or newer.
- Node 24 and the island toolchain were not installed. UI compatibility is a package-file finding.
- `Item` on the service profile is optional until quotations exist.
- Dock JSON is not exported, because that export needs a site.
- Print and export behavior for permlevel was not observed on a site.
- PR #1 and PR #2 must stay free of application commits.
- Zoho live credentials are forbidden. The settings DocType rejects both flags off, and the client that would call Zoho does not exist yet.
- Mixing the five revenue layers, or copying Zoho invoices into ERPNext accounts, would break the accounting boundary. Those DocTypes are not in stage 1, so the boundary is a specification until the snapshot module is built.

## 16. Milestones

Stages, not dates.

| Stage | Outcome |
|---|---|
| 0 | Plan approved and amended |
| 1 | This branch. Skeleton, masters, roles, workspace, structural tests |
| 2 | CRM and customer extensions |
| 3 | Quotation cost, margin, approval, print, acceptance |
| 4 | Laboratory, accreditation, capability, comparison |
| 5 | Certification Project, tasks, profitability fields |
| 6 | Sample and movements |
| 7 | Controlled documents |
| 8 | Zoho sandbox or mock client, logs, retry, reconciliation |
| 9 | Five-layer snapshots and targets |
| 10 | Management workspace, islands only where Desk cannot show the forecast clearly |
| 11 | Frappe HR assignment report, after `hrms` is on a bench |
| 12 | Release candidate. QA scripts stay a separate authorized server exercise |

## 17. Implementation boundary

Stage 1 stops at the skeleton. The next implementation starts only after this skeleton is reviewed. It does not start CRM, quotations, laboratories, projects, or the Zoho client inside this stage.

First tasks after that review:

1. Confirm a Python 3.14 bench against Frappe v16.63.0 and ERPNext v16.63.0, outside this cloud workspace and outside Hostinger production.
2. Install the app, migrate, and rerun these tests plus Frappe's test runner.
3. Confirm permlevel on a site with one user per role.
4. Then start CRM extensions on a follow-up branch.
