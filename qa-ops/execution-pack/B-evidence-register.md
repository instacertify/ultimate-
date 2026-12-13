# Evidence register

Fill one row per checklist ID in `B-evidence-register.csv`. The CSV is the register. This note is the rule for filling it.

Every test starts as `not-executed`. Do not change a row to `passed` until the command or documented manual action from `A-qa-execution-checklist.md` has been run on the QA host and the transcript is stored.

| Column | What to record |
|---|---|
| test_id | The checklist ID. Do not add IDs. |
| date_time_asia_kolkata | When the command finished, labeled Asia/Kolkata. |
| host_identity | `hostname` and `hostname -f` from ID-01. |
| script_commit | `bad531d84d5add02d15eb14952fcf24d7551c89b` unless ID-01's host is running different bytes. Then stop and record the mismatch. Do not substitute. |
| script_sha256 | The baseline hash of the script that ran, or `n/a` for a manual read. |
| command_executed | The command from the checklist, unchanged. |
| exit_code | The process exit code, or `n/a`. |
| actual_result | What the host printed or what `systemctl show` returned. Redact secrets. |
| expected_result | Copy the expected result from the checklist. |
| log_file_location | Operator transcript path. The scripts do not define a log file. Also name any state file that was read, such as `/var/lib/instacertify/recovery/operation.record`. |
| screenshots_or_supporting_evidence | Path or `none`. |
| pass_fail_status | `not-executed`, `passed`, `failed`, or `blocked`. |
| reviewer_comments | Empty until a reviewer writes. |

`recovery-finished` with exit 1 is the script's recovery result. Record the exit code as 1 and do not relabel it as a crash when stderr is that line.

Do not store `.my.cnf`, age identity contents, `db_password`, Zoho data, or `SHOW GRANTS` output in this register.
