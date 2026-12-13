# Coverage review

This review compares the execution checklist with the four scripts at `bad531d84d5add02d15eb14952fcf24d7551c89b` and with `qa-ops/runbooks/Capacity-QA-Runbook.md`. No new test procedure was added to fill a gap.

## Runbook version

The script contract on all four files is `2026-12-13.2`. Commit `bad531d` still contains no runbook. The accepted Capacity text is now stored unchanged at `qa-ops/runbooks/Capacity-QA-Runbook.md`.

| Field | Value |
|---|---|
| Revision | `transcript-1789` |
| SHA-256 | `b103618d1a78586d29a7fc1ae5d8ec906de57d564fc33dc00460c6447f6d74ae` |

That file is the execution reference for maintenance-window, boot-gate, permit, journal, nftables, socket, and capability checks. It was not rewritten.

## What the checklist covers from the scripts

| Concern | Where the script defines it | Checklist |
|---|---|---|
| Install `qa-backup.sh` without running it | checklist `INST-01`; source blob `bad531d:qa-ops/qa-backup.sh` | INST-01 |
| Backup creation | `qa-backup.sh` with no arguments; stdout `backup-ok` | BAK-01 |
| Interrupted backup recovery | `qa-backup.sh --recover-partial`; stdout `backup-partial-recovered` or `backup-partial-retained` | BAK-02 |
| Age archive publish and hash | record fields `age_file`, `age_sha256`; `sha256sum` of the published file | BAK-03 |
| Restore of a backup record, then restore of the safety backup | `qa-restore-test.sh <backup-record>`; stdout `restore-test-ok` | RST-01 |
| Interrupted restore recovery | re-invoke the same command while `operation.record` is `in-progress` or `needs-recovery`; stderr `recovery-finished` and exit 1 | RST-02 |
| Deploy | `qa-deploy.sh --confirm <commit>`; stdout `deploy-ok` | DEP-01 |
| Interrupted deploy recovery | re-invoke the same command; stderr `recovery-finished` and exit 1 | DEP-02 |
| Rollback after a completed deploy | `qa-rollback.sh --confirm <from_commit>`; stdout `rollback-ok` | RBK-01 |
| Interrupted rollback recovery | re-invoke while rollback or deploy is `in-progress` or `needs-recovery` | RBK-02 |
| Root, bash 4.4, bench ownership, versions 16.63.0 and 5.31.1 | `require_runtime` and `assert_architecture` | OS-02, SITE-02, SITE-03 |
| Redis cache `13000`, queue `11000`, socketio on the cache | `common_site_config.json` assertion | RD-01 |
| Backup mount UUID, source, distinct device, free space `df` greater than `du -sb` of the site | `assert_mount` | STOR-01, STOR-02 |
| `/run` is tmpfs | `assert_run_tmpfs` | STOR-03 |
| age recipient and identity modes | `assert_architecture` | STOR-04 |
| MariaDB client file mode and `SELECT 1` | `require_runtime` in the three site scripts | DB-01 |
| No procedures, functions, or events | count queries in all four scripts | DB-04 |
| Grant snapshot bound to the operation record | comments and `retire_grant_snapshot` | DB-05 |
| Operation record durability | `operation.record` flushed with `sync` | JRN-02 |
| Plaintext cleanup | `plaintext.list` and `backup-attempt.record` must be gone | BAK-04 |

## What the checklist covers from the Capacity runbook

These checks are manual. The four scripts do not install or call the maintenance-window units.

| Concern | Checklist | Execution status in this pack |
|---|---|---|
| `event_scheduler` read; `DISABLED` stops before any change | DB-02, DB-03 | Not executed |
| Gate `Wants=` and `After=` the restricted unit | SYS-01, SYS-02 | Not executed |
| Condition skip versus success versus never-executed | SYS-03 | Not executed |
| Direct `systemctl start mariadb.service` still queues the restricted unit | SYS-04 | Not executed |
| `released` journal recreates `/run/instacertify-recovery/mariadb-mode` | BOOT-02 | Not executed |
| Rejected or `recovery-failed` journal creates no normal permit | BOOT-03, JRN-03 | Not executed |
| Handoff with `result=applied` enters recovery | BOOT-04 | Not executed |
| nft table `inet instacertify_window` | NET-01 | Not executed |
| Socket directory and inode ownership | NET-02 | Not executed |
| Capability bounding sets and quiet audit | CAP-01 | Not executed |
| Datadir flock and `fcntl` before a guarded start | SYS-05 | Not executed |
| Reboot clears `/run` and the journal remains | BOOT-01 | Not executed |

## Gaps (not turned into new tests)

1. The Capacity runbook blob is `qa-ops/runbooks/Capacity-QA-Runbook.md`, revision `transcript-1789`, SHA-256 `b103618d1a78586d29a7fc1ae5d8ec906de57d564fc33dc00460c6447f6d74ae`. It was not part of `bad531d`.
2. The scripts do not check Ubuntu 24.04 or MariaDB 11.8. Those remain baseline pins. OS-01 and DB-06 record the strings and do not pretend the scripts enforce them.
3. No script and no runbook states a signal or other interruption command. BAK-02, RST-02, DEP-02, and RBK-02 are the documented recovery invocations after an interruption already exists. Creating that interruption is not specified. Do not invent one.
4. The systemd unit texts exist only in the review. They are not in `bad531d`. This pack does not install them.
5. The Capacity runbook's six-archive capacity formula is not what `qa-backup.sh` enforces. The script requires `df -B1` available bytes on `/var/backups/instacertify` to be greater than `du -sb` of the site directory. `capacity.txt` is not written by any of the four scripts. STOR-05 records the script check. The formula is not reimplemented here.
6. Metadata-lock proof is `performance_schema.metadata_locks` in the runbook and `mdl-instrument.record` in the scripts. The script does not print that table. DB-07 is the runbook read. It is host-specific and was not run.
7. Scheduler restoration after cleanup is a runbook step. The four scripts do not read or set `event_scheduler`.

Static reading of this repository is not runtime evidence for any row above.
