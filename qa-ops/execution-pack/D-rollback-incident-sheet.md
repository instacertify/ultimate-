# Rollback and incident sheet

Operator reference for the QA host. Use only the recovery paths in the four scripts at `bad531d84d5add02d15eb14952fcf24d7551c89b` and the Capacity runbook's fail-closed rules. Do not delete `/var/lib/instacertify/recovery` by hand. Do not write `state=released`. Do not write permit `normal` unless the journal class is one the Capacity secure step accepts.

Installed backup entry point the other scripts call: `/opt/instacertify/qa-backup.sh`.

## Backup failure

1. Read stderr. Leave the process exit code in the evidence row.
2. If a partial attempt remains (`backup-attempt.record`, a non-empty `plaintext.list`, or `backup-before.list`), run:

```bash
/opt/instacertify/qa-backup.sh --recover-partial
```

3. `backup-partial-recovered` and exit 0 clears that partial. `backup-partial-retained` and exit 1 means stop. `backup-partial-absent` means the command had nothing to clean.
4. Do not start `qa-backup.sh` with no arguments while stderr was `backup-partial-present`.
5. There is no approved signal to interrupt a running backup. Do not add one during an incident.

## Restore failure

1. If `operation.record` is `operation=restore-test` and `status` is `in-progress` or `needs-recovery`, run the same record again:

```bash
/opt/instacertify/qa-restore-test.sh <same-backup-record>
```

2. Stderr `recovery-finished` and exit 1 means the site recovery finished. The original restore-test did not complete. Record both facts.
3. Stderr `recovery-failed` and exit 1 means stop. Do not deploy. Do not roll back on top of that record.
4. A successful first run is stdout `restore-test-ok` and exit 0. Do not treat that as the recovery path.

## Deployment failure

1. If `operation=deploy` and `status` is `in-progress` or `needs-recovery` for the same full commit, run:

```bash
/opt/instacertify/qa-deploy.sh --confirm <same-commit>
```

2. `recovery-finished` and exit 1 means recovery finished. `recovery-failed` means stop.
3. Do not confirm a different commit during recovery.
4. `deploy-not-needed` means the checkout was already that commit. It is not a recovered failure.

## MariaDB guard failure

1. Read the Capacity journal class. Do not edit it.
2. If the class is `recovery-failed`, do not run `systemctl start mariadb.service` and do not create `/run/instacertify-recovery/mariadb-mode`.
3. Leave masks in place. The runbook's failure helper is `/usr/local/sbin/instacertify-window-fail`. If that program is not installed, stop and mark FAIL-02 blocked. Do not substitute another stop script.
4. A listener that survives the helper stays restricted. Do not remove the nft table by hand.

## Reboot recovery failure

1. After reboot, classify the journal before expecting MariaDB.
2. `released-verified`, `installed`, `missing`, and handoff with no `result=applied` are the ordinary classes. Secure recreates permit content `normal` for those classes. If the permit is missing and the class is one of those, the failure is in secure, not a reason to write the file from the shell.
3. `recovery-failed` and `rejected` do not get a normal permit. MariaDB stays stopped.
4. Handoff with `result=applied`, `open`, `recovering`, and `releasing` stay on the restricted-recovery path.
5. Do not copy a permit from another machine. `/run` is tmpfs.

## Recovery journal inconsistency

1. A torn tail, bad owner or mode, unknown line, `released` without the proof lines, or `recovery-failed` that is not the last state is class `rejected`.
2. Do not append `state=released`, `state=installed`, or `permit=normal`.
3. Do not start the four QA scripts to "repair" a rejected Capacity journal. They do not write that journal.
4. Stop and record JRN-03 as failed or blocked. Flags already on disk stay as they are until a reviewed repair, which this sheet does not define.

## Closed operation statuses

`complete`, `rolled-back`, and `recovered` are closed script statuses. The grant snapshot is removed only after one of those has been flushed. If the snapshot remains after a closed status, stop and record DB-05. Do not remove it from this sheet.
