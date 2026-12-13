# QA test report

Complete this report only after the evidence register has been filled from QA-server execution. This copy is the blank template. Every test is `not-executed`. None is passed.

| Field | Value |
|---|---|
| Report status | Not executed |
| Script commit | `bad531d84d5add02d15eb14952fcf24d7551c89b` |
| Contract | `2026-12-13.2` |
| Execution host | |
| Window start (Asia/Kolkata) | |
| Window end (Asia/Kolkata) | |
| Operator | |
| Reviewer | |

## Passed tests

None. Do not list a test here unless its evidence row is `passed` and names a transcript.

## Failed tests

None recorded. After execution, list ID, exit code, actual result, and the incident-sheet section used.

## Blocked tests

None recorded yet. Rows that must stay blocked until the QA host has the Capacity units, or until an interruption already exists, are: SYS-01, SYS-02, SYS-03, SYS-04, SYS-05, CAP-01, NET-01, NET-02, FAIL-01, FAIL-02, BOOT-02, BOOT-03, BOOT-04, and any of BAK-02, RST-02, DEP-02, RBK-02 whose interruption was never specified. Move a row out of blocked only with evidence.

## Tests not executed

ID-01, ID-02, OS-01, OS-02, DB-01, DB-02, DB-03, DB-04, DB-05, DB-06, DB-07, RD-01, RD-02, SITE-01, SITE-02, SITE-03, SITE-04, STOR-01, STOR-02, STOR-03, STOR-04, STOR-05, SYS-01, SYS-02, SYS-03, SYS-04, SYS-05, CAP-01, NET-01, NET-02, JRN-01, JRN-02, JRN-03, INST-01, BAK-01, BAK-02, BAK-03, BAK-04, RST-01, RST-02, DEP-01, DEP-02, RBK-01, RBK-02, FAIL-01, FAIL-02, BOOT-01, BOOT-02, BOOT-03, BOOT-04, SIGN-01, SIGN-02.

## Host-specific deviations

None recorded. OS-01 and DB-06 are pins the scripts do not enforce. A difference belongs here, not in a rewritten script.

## Security findings

None recorded. Capability, nftables, socket mode, and credential-handling results belong here only after CAP-01, NET-01, NET-02, and ID-02 have evidence. Static review is not a finding that the host passed.

## Recovery findings

None recorded. Backup partial recovery, restore recovery, deploy recovery, rollback recovery, guard failure, reboot, and journal class belong here only after BAK-02, RST-02, DEP-02, RBK-02, FAIL-02, BOOT-01, BOOT-02, BOOT-03, BOOT-04, and JRN-03 have evidence.

## Outstanding risks

1. The Capacity runbook file is `qa-ops/runbooks/Capacity-QA-Runbook.md`, revision `transcript-1789`, SHA-256 `b103618d1a78586d29a7fc1ae5d8ec906de57d564fc33dc00460c6447f6d74ae`. It is not inside commit `bad531d`.
2. The four scripts do not install the MariaDB gate, the restricted unit, nftables, or the capability helpers.
3. No approved command creates an interrupted backup, restore, deploy, or rollback. Re-invocation is specified. Interruption is not.
4. `qa-backup.sh` checks free space with `du -sb` of the site against `df`. It does not apply the Capacity six-archive formula.
5. PR #1 is not merged. This report does not merge it.

## Sign-off

| Role | Name | Asia/Kolkata time | Decision |
|---|---|---|---|
| Operator | | | not executed |
| Reviewer | | | not executed |

Decision values after execution are `accepted`, `blocked`, or `failed`. `accepted` requires every in-scope row to be `passed` or an explicitly accepted `blocked` row. It cannot be selected on this blank template.
