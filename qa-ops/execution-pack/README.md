# QA execution pack

Preparation only. Nothing in this directory was executed against a QA server, a database, or a bench.

| Item | Value |
|---|---|
| Repository | instacertify/ultimate- |
| Script commit | `bad531d84d5add02d15eb14952fcf24d7551c89b` |
| Script contract | `QA_SCRIPT_CONTRACT=2026-12-13.2` on all four scripts |
| Frappe / ERPNext / Bench | v16.63.0 / v16.63.0 / 5.31.1 |
| MariaDB / Ubuntu pins | 11.8 / 24.04 (baseline pins; the scripts do not assert these two strings) |
| Capacity runbook | `qa-ops/runbooks/Capacity-QA-Runbook.md` |
| Runbook revision | `transcript-1789` (the assistant text immediately before static review was accepted; bytes unchanged) |
| Runbook SHA-256 | `b103618d1a78586d29a7fc1ae5d8ec906de57d564fc33dc00460c6447f6d74ae` |

The four approved scripts are not modified by this pack. Runtime copies, if installed later, must be the bytes at this commit:

| File | SHA-256 |
|---|---|
| `qa-ops/qa-backup.sh` | `fc742d06289128c501a498335a6f495a5a2a37bd892a5a7de44295509fa9e928` |
| `qa-ops/qa-restore-test.sh` | `17b648102bc07390fa5df7fd0fa8f15ef3c0a29de4c0be5217dd3bd648674be2` |
| `qa-ops/qa-rollback.sh` | `015d1e6df2339e3cf3c21af565f2573bbd01a73c6cff00ade2339f5d96678dc1` |
| `qa-ops/qa-deploy.sh` | `b6d59855ea3576cd4c8d67797f61cc7b0002cd481c5650d262a0227b76126de5` |

`qa-restore-test.sh`, `qa-rollback.sh`, and `qa-deploy.sh` call `/opt/instacertify/qa-backup.sh`. Checklist `INST-01` is the only installation procedure. It copies `qa-ops/qa-backup.sh` from commit `bad531d84d5add02d15eb14952fcf24d7551c89b` after the hash matches `fc742d06289128c501a498335a6f495a5a2a37bd892a5a7de44295509fa9e928`. It does not run the script.

Documents:

- `A-qa-execution-checklist.md`
- `B-evidence-register.md`
- `C-qa-test-report-template.md`
- `D-rollback-incident-sheet.md`
- `coverage-review.md`

Record times in Asia/Kolkata. Do not mark a test passed without an evidence row. Do not record passwords, grant bodies, `.my.cnf`, or age private keys.
