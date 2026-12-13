# QA execution checklist

Baseline: commit `bad531d84d5add02d15eb14952fcf24d7551c89b`, contract `2026-12-13.2`. Commands below are the script usage lines or the reads named by those scripts and by the Capacity runbook. No test in this file has been run. A pass requires an evidence row. Host-specific rows stay blocked until they are run on the isolated QA server.

Do not print `db_password`, `.my.cnf`, age identity contents, or `SHOW GRANTS` output into the evidence register.

The site scripts expect `/opt/instacertify/qa-backup.sh` to be the backup script from this commit (regular file, owner root, not world-writable). This pack does not copy it.

## 1. Server identity and isolation

### ID-01

- Purpose: Confirm the operator is on the isolated QA host.
- Preconditions: A separately authorized QA connection exists. Production is out of scope.
- Command or action: `hostname` and `hostname -f`. Record both. Compare with the name the QA host owner provided for this window.
- Expected result: The names are the QA host, not a production host.
- Evidence: Command transcript.
- Pass/fail: Pass only when the host owner has confirmed the names in writing in the evidence row.
- Recovery if it fails: Stop. Do not run a later test.
- Host verification: Required.

### ID-02

- Purpose: Keep production credentials and Zoho Books data out of the session.
- Preconditions: ID-01.
- Command or action: Documented manual action. Confirm the shell has no `MYSQL_PWD`, no production `my.cnf`, and no Zoho token in the environment. Do not open production hosts.
- Expected result: Those values are unset and no production connection was made.
- Evidence: `env` names only, with values of any credential variable redacted. Do not paste secrets.
- Pass/fail: Fail if any production credential or Zoho data was read.
- Recovery if it fails: Stop. Do not store the secret in the evidence register.
- Host verification: Required.

## 2. OS and package versions

### OS-01

- Purpose: Record the Ubuntu pin.
- Preconditions: ID-01.
- Command or action: `grep -E '^(NAME|VERSION_ID)=' /etc/os-release`
- Expected result: `VERSION_ID="24.04"`. The scripts do not assert this. A mismatch is a baseline deviation, not a script failure.
- Evidence: Command transcript.
- Pass/fail: Pass only when `VERSION_ID` is `24.04`. Otherwise record a host-specific deviation and stop unless the host owner accepts the deviation in writing.
- Recovery if it fails: Stop.
- Host verification: Required. Not asserted by the scripts.

### OS-02

- Purpose: Bash is new enough for the scripts.
- Preconditions: ID-01.
- Command or action: `bash --version`
- Expected result: The script dies with `bash 4.4 or newer is required` unless `BASH_VERSINFO` is 4.4 or newer. The first line of `bash --version` must show that range.
- Evidence: Command transcript.
- Pass/fail: Pass when the version is 4.4 or newer.
- Recovery if it fails: Stop. Do not change the scripts.
- Host verification: Required.

## 3. MariaDB configuration and permissions

### DB-01

- Purpose: The client config the scripts accept can connect.
- Preconditions: OS-02. `/root/.my.cnf` is already the QA client file. Do not create credentials in this pack.
- Command or action: `mariadb --defaults-file=/root/.my.cnf --batch --skip-column-names --execute="SELECT 1"`
- Expected result: One line `1`, exit 0. The scripts also require the file to be a regular file, owner root, mode `400` or `600`.
- Evidence: Exit code, the single output line, and `stat -c '%F %U %a' /root/.my.cnf`. Do not copy the file.
- Pass/fail: Pass only when the query returns `1` and the stat matches.
- Recovery if it fails: Stop. The site scripts die with `mariadb client config is absent`, `mariadb client config mode must be 400 or 600`, or `mariadb client config cannot connect`.
- Host verification: Required.

### DB-02

- Purpose: Capacity preflight for `event_scheduler`.
- Preconditions: DB-01. No maintenance-window change has been made.
- Command or action: `mariadb --defaults-file=/root/.my.cnf --batch --skip-column-names --execute="SELECT @@GLOBAL.event_scheduler"`
- Expected result: `ON` or `OFF`. `DISABLED` means stop with the host unchanged. The four scripts do not read this variable.
- Evidence: The single word and the exit code.
- Pass/fail: Pass for `ON` or `OFF`. Fail closed for `DISABLED` or any other value.
- Recovery if it fails: Stop. Do not edit the server configuration as part of this pack.
- Host verification: Required.

### DB-03

- Purpose: Record that `DISABLED` would block the window.
- Preconditions: DB-02 returned `ON` or `OFF`.
- Command or action: Documented manual action from the Capacity runbook. Do not change the variable. Record the DB-02 value as the only value a later `SET GLOBAL` may restore.
- Expected result: The recorded string is exactly the DB-02 output.
- Evidence: The evidence row for DB-02.
- Pass/fail: Pass when the recorded string is `ON` or `OFF`.
- Recovery if it fails: Stop.
- Host verification: Required.

### DB-04

- Purpose: The database has no procedures, functions, or events, which every script requires before it will dump or restore.
- Preconditions: DB-01. `db_name` is read from `site_config.json` by the operator locally and is not a password field.
- Command or action: The statements embedded in `qa-backup.sh`: `SELECT COUNT(*) FROM information_schema.routines WHERE routine_schema='<db_name>' AND routine_type IN ('PROCEDURE','FUNCTION')` and `SELECT COUNT(*) FROM information_schema.events WHERE event_schema='<db_name>'`, both through `mariadb --defaults-file=/root/.my.cnf --batch --skip-column-names --default-character-set=utf8mb4 --execute=...`
- Expected result: Both counts are `0`. Otherwise the script dies with `procedures, functions, or events cannot be restored`.
- Evidence: Both counts. Do not dump routine bodies.
- Pass/fail: Pass only when both counts are `0`.
- Recovery if it fails: Stop. Do not drop routines as part of this pack.
- Host verification: Required.

### DB-05

- Purpose: Grant snapshot handling stays inside the operation record.
- Preconditions: No site operation is in progress, or the operator is only inspecting.
- Command or action: Documented manual action. `ls -l /var/lib/instacertify/recovery/grant-snapshot /var/lib/instacertify/recovery/operation.record`. Do not print the snapshot.
- Expected result: If the snapshot exists, `operation.record` exists. The scripts die with `grant snapshot is not bound to an operation record` when the snapshot exists alone. The snapshot is removed only after status `complete`, `rolled-back`, or `recovered`.
- Evidence: `ls -l` only.
- Pass/fail: Pass when the binding matches that rule.
- Recovery if it fails: Stop. Do not delete the snapshot by hand.
- Host verification: Required.

### DB-06

- Purpose: Record the MariaDB version pin.
- Preconditions: DB-01.
- Command or action: `mariadb --version`
- Expected result: The baseline pin is MariaDB 11.8. The scripts do not assert the version string. Record the full line and whether it contains `11.8`.
- Evidence: Command transcript.
- Pass/fail: Pass when the line identifies MariaDB 11.8. Any other version is a host-specific deviation. Stop unless the host owner accepts it in writing.
- Recovery if it fails: Stop.
- Host verification: Required. Not asserted by the scripts.

### DB-07

- Purpose: Metadata locks, as named by the Capacity runbook.
- Preconditions: A maintenance window is actually open and the runbook says the lock client has just unlocked. Do not open a window in this pack.
- Command or action: The runbook's read of `performance_schema.metadata_locks` for a backup or global read lock, using `mariadb --defaults-file=/root/.my.cnf`. The scripts write `/var/lib/instacertify/recovery/mdl-instrument.record` and do not print this table.
- Expected result: No backup or global read lock held by another client at the point the runbook names.
- Evidence: Row count only, not full lock graphs if they contain query text with data.
- Pass/fail: Cannot pass in this pack. Status remains `not-executed` until a QA window.
- Recovery if it fails: Follow `D-rollback-incident-sheet.md`. Do not kill clients from this document.
- Host verification: Required. Static inspection is not proof.

## 4. Redis and Bench configuration

### RD-01

- Purpose: Redis layout the scripts require.
- Preconditions: SITE-01.
- Command or action: Documented manual action. Read `redis_cache`, `redis_queue`, and `redis_socketio` in `/opt/instacertify/frappe-bench/sites/common_site_config.json`.
- Expected result: `redis://127.0.0.1:13000`, `redis://127.0.0.1:11000`, and `redis://127.0.0.1:13000`. Otherwise the script dies with `redis layout must stay cache 13000, queue 11000, and socketio on the cache`.
- Evidence: The three values only.
- Pass/fail: Pass only when all three match.
- Recovery if it fails: Stop. Do not edit the file in this pack.
- Host verification: Required.

### RD-02

- Purpose: Bench binary and ownership.
- Preconditions: The bench directory exists.
- Command or action: `stat -c '%U' /opt/instacertify/frappe-bench` and `test -x /opt/instacertify/frappe-bench/env/bin/bench`
- Expected result: Owner is not root, and the bench binary is executable. Otherwise `bench directory must be owned by the bench user` or `bench directory is not usable`.
- Evidence: `stat` line and the test exit code.
- Pass/fail: Pass when both hold.
- Recovery if it fails: Stop.
- Host verification: Required.

## 5. QA site verification

### SITE-01

- Purpose: The QA site paths exist and are not symlinks.
- Preconditions: RD-02.
- Command or action: Documented manual action. Confirm these paths exist and are not symlinks: `/opt/instacertify/frappe-bench/sites/qa.instacertify.internal`, its `site_config.json`, `private/backups`, `public/files`, and `private/files`.
- Expected result: The scripts die with `qa site is absent` or `qa site files are absent` when this is not true.
- Evidence: `stat -c '%F %n' ` of each path. Do not print `site_config.json`.
- Pass/fail: Pass when all five are present and none is a symlink.
- Recovery if it fails: Stop.
- Host verification: Required.

### SITE-02

- Purpose: Frappe and ERPNext versions.
- Preconditions: SITE-01.
- Command or action: Documented manual action. Read `__version__` in `/opt/instacertify/frappe-bench/apps/frappe/frappe/__init__.py` and `/opt/instacertify/frappe-bench/apps/erpnext/erpnext/__init__.py`.
- Expected result: Both are `16.63.0`. The scripts die with `frappe version must stay 16.63.0` or `erpnext version must stay 16.63.0`.
- Evidence: The two version lines.
- Pass/fail: Pass only when both match.
- Recovery if it fails: Stop.
- Host verification: Required.

### SITE-03

- Purpose: Bench version.
- Preconditions: RD-02. `BENCH_USER` is the owner from RD-02.
- Command or action: `sudo -u "$BENCH_USER" -H --chdir=/opt/instacertify/frappe-bench /opt/instacertify/frappe-bench/env/bin/bench --version`
- Expected result: The last field of the first line is `5.31.1`.
- Evidence: Command transcript.
- Pass/fail: Pass only when that field is `5.31.1`.
- Recovery if it fails: Stop.
- Host verification: Required.

### SITE-04

- Purpose: Each app is its own clean git checkout.
- Preconditions: SITE-03.
- Command or action: For `/opt/instacertify/frappe-bench/apps/instacertify`, `.../apps/frappe`, and `.../apps/erpnext`: `git -C "$dir" rev-parse --show-toplevel` and `sudo -u "$BENCH_USER" -H git -C "$dir" status --porcelain`.
- Expected result: Top level equals the directory. Porcelain output is empty. Otherwise the script dies with `$dir must be its own git checkout` or `$dir has uncommitted changes`.
- Evidence: The three top-level lines. Porcelain output only if non-empty.
- Pass/fail: Pass when all three checkouts are clean and independent.
- Recovery if it fails: Stop. Do not commit on the QA host as part of this pack.
- Host verification: Required.

## 6. Backup storage and encryption

### STOR-01

- Purpose: The approved backup mount is the one the scripts will use.
- Preconditions: `/etc/instacertify/backup-mount.conf` exists, owner root, not world-writable, not a symlink.
- Command or action: `findmnt -M /var/backups/instacertify -no UUID,SOURCE,FSTYPE` and `stat -c '%d' /var/backups/instacertify /opt/instacertify/frappe-bench` and `blkid -o value -s UUID` on the mounted source. Compare UUID and SOURCE with `UUID=` and `SOURCE=` in the approval file.
- Expected result: The mount is present, UUID and source match the approval, the source is a block device, and the mount device id differs from the bench. The scripts die with the `backup mount ...` messages when any of this fails.
- Evidence: `findmnt`, both device ids, and the approval keys. Do not invent a disk.
- Pass/fail: Pass only when all of those comparisons hold.
- Recovery if it fails: Stop.
- Host verification: Required.

### STOR-02

- Purpose: Free space check the backup script actually enforces.
- Preconditions: STOR-01.
- Command or action: `df -B1 --output=avail /var/backups/instacertify` and `du -sb /opt/instacertify/frappe-bench/sites/qa.instacertify.internal`
- Expected result: Available bytes are greater than the site `du` total. This is the script check. It is not the Capacity runbook's six-archive formula. See `coverage-review.md`.
- Evidence: Both numbers.
- Pass/fail: Pass when available is greater than the site total.
- Recovery if it fails: Stop. Do not delete backups in this pack.
- Host verification: Required.

### STOR-03

- Purpose: `/run` is tmpfs.
- Preconditions: ID-01.
- Command or action: `findmnt -T /run -no FSTYPE`
- Expected result: `tmpfs`. The scripts die with `/run must be tmpfs`.
- Evidence: Command transcript.
- Pass/fail: Pass only for `tmpfs`.
- Recovery if it fails: Stop.
- Host verification: Required.

### STOR-04

- Purpose: age public key and private identity modes.
- Preconditions: The QA age key pair is already installed. Do not generate or print a key here.
- Command or action: `stat -c '%F %U %a' /etc/instacertify/backup-age.pub /root/instacertify-backup-age.identity` and `grep -Eq '^age1[0-9a-z]+$' /etc/instacertify/backup-age.pub`
- Expected result: Recipient is a regular file, owner root, not world-writable, and the grep exits 0. Identity is a regular file, owner root, mode `400` or `600`.
- Evidence: `stat` lines and the grep exit code. Do not copy the identity.
- Pass/fail: Pass only when both files match.
- Recovery if it fails: Stop.
- Host verification: Required.

### STOR-05

- Purpose: Record that the Capacity formula is not the script check.
- Preconditions: STOR-02.
- Command or action: None beyond STOR-02. Do not compute a replacement formula and do not write `capacity.txt`.
- Expected result: The evidence row points at `coverage-review.md` gap 5.
- Evidence: The STOR-02 numbers.
- Pass/fail: This row is `not-executed` as a formula test. It is a documented gap, not a pass.
- Recovery if it fails: Do not change `qa-backup.sh`.
- Host verification: The script check is STOR-02. The formula has no script.

## 7. Systemd units and boot dependencies

These units are specified by the Capacity runbook and are not files in commit `bad531d`. Do not install them from this pack. If they are absent, mark the row `blocked`.

### SYS-01

- Purpose: The gate pulls in the restricted unit.
- Preconditions: The unit files from the Capacity runbook are already installed on the QA host by a separate change. This pack does not install them.
- Command or action: `systemctl show -p Wants -p After -p Requires instacertify-mariadb-gate.service`
- Expected result: `Wants=` includes `instacertify-mariadb-restricted.service` and `After=` includes it. The gate does not `Requires=` the restricted unit.
- Evidence: The `systemctl show` lines.
- Pass/fail: Pass only when that show output matches. Absent units are `blocked`, not failed closed by a substitute command.
- Recovery if it fails: Stop. Do not edit the units in this pack.
- Host verification: Required.

### SYS-02

- Purpose: MariaDB requires the gate and is ordered after it and after the restricted unit.
- Preconditions: SYS-01.
- Command or action: `systemctl show -p After -p Requires -p Before mariadb.service`
- Expected result: `After=` and `Requires=` include `instacertify-mariadb-gate.service` and `instacertify-window-secure.service`. `After=` includes `instacertify-mariadb-restricted.service`. `Before=` includes `instacertify-window-finish.service`.
- Evidence: The show lines.
- Pass/fail: Pass only on that match. Absent drop-in is `blocked`.
- Recovery if it fails: Stop.
- Host verification: Required.

### SYS-03

- Purpose: Distinguish condition skip, restricted success, and a unit that never ran.
- Preconditions: SYS-01. Do not start MariaDB as the test action unless the host owner has opened the window.
- Command or action: `systemctl show -p LoadState -p ActiveState -p SubState -p Result -p ConditionResult -p AssertResult -p ExecMainCode -p ExecMainStatus -p ExecMainPID -p ExecMainStartTimestamp -p ExecMainExitTimestamp -p InvocationID -p NRestarts instacertify-mariadb-restricted.service`
- Expected result: The Capacity runbook's three classes. A legitimate skip is `Result=condition`, `ConditionResult=no`, empty `ExecMainStartTimestamp`, `ExecMainPID=0`. Success is `ActiveState=active`, `SubState=exited`, `Result=success`, `ExecMainCode=1`, `ExecMainStatus=0`. `inactive/dead` with `Result=success` and an empty exec timestamp is never-executed and must not be treated as a skip.
- Evidence: The full show output.
- Pass/fail: Cannot pass from static review. Record the class only after a real boot.
- Recovery if it fails: Do not start `mariadb.service`. See the incident sheet.
- Host verification: Required.

### SYS-04

- Purpose: A direct MariaDB start does not skip restricted recovery.
- Preconditions: A recovery journal (`handoff` with `result=applied`, `open`, `recovering`, or `releasing`) and the units installed. Do not create that journal in this pack.
- Command or action: The runbook's start is `systemctl start mariadb.service` only after secure has classified the journal. Then repeat SYS-03 and `systemctl show -p ActiveState -p Result instacertify-mariadb-gate.service`.
- Expected result: The restricted job was part of the transaction. On restricted failure the gate exits non-zero and MariaDB does not become active.
- Evidence: Journal class, both show outputs, and `systemctl is-active mariadb.service`.
- Pass/fail: Pass only with that transaction evidence. Otherwise `not-executed` or `blocked`.
- Recovery if it fails: Leave MariaDB stopped. Do not write permit `normal`.
- Host verification: Required.

### SYS-05

- Purpose: Datadir flock and lock checks before a guarded start.
- Preconditions: Recovery path, after the restricted unit has exited.
- Command or action: Documented manual action from the Capacity runbook. Confirm `restricted.pid` is absent, the restricted cgroup `cgroup.procs` is empty, no pid file, and no `fcntl` lock on `ibdata1` or `aria_log_control`. The datadir flock is `/run/instacertify-recovery/datadir.lock`.
- Expected result: All of those are clear before the gate writes `guarded`.
- Evidence: `ls` of the pid file path and the cgroup procs file. Do not run a second `mysqld`.
- Pass/fail: Host execution only.
- Recovery if it fails: Gate must exit 1. Do not start another server.
- Host verification: Required.

### CAP-01

- Purpose: Capability policy from the Capacity runbook.
- Preconditions: The helper units and coordinators are installed. This pack does not install them.
- Command or action: `systemctl show -p CapabilityBoundingSet -p AmbientCapabilities -p NoNewPrivileges` for `instacertify-mariadb-gate.service`, `instacertify-window-secure.service`, `instacertify-nft-install.service`, `instacertify-immutable-set.service`, `instacertify-socket-tighten.service`, and `instacertify-signal.service`. After a helper returns, `systemctl show -p ActiveState -p Result` for that helper.
- Expected result: Coordinators have an empty bounding set. Each helper's bounding set is exactly the set in the Capacity runbook (`CAP_NET_ADMIN` for nft, `CAP_LINUX_IMMUTABLE` and `CAP_FOWNER` for immutable, the four socket capabilities, `CAP_KILL` for the signal unit). A finished helper is `inactive` and `Result=success`.
- Evidence: The show output. Do not add capabilities.
- Pass/fail: Host execution only. A missing unit is `blocked`.
- Recovery if it fails: Stop the window. Do not drop capabilities out of the reject list.
- Host verification: Required.

## 8. Network and firewall restrictions

### NET-01

- Purpose: The temporary nft table exists only when the window says it does.
- Preconditions: A window is open, or the operator is recording that no window is open.
- Command or action: Capacity runbook: live `nft list` of table `inet instacertify_window`.
- Expected result: During the window the table is present and drops the enumerated ports. After cleanup the table is absent.
- Evidence: `nft list` output with addresses retained only as required to show the table.
- Pass/fail: Host execution only.
- Recovery if it fails: Do not delete unrelated firewall rules. Use the incident sheet.
- Host verification: Required.

### NET-02

- Purpose: Socket ownership after the socket unit, and the vendor socket the scripts do not retarget.
- Preconditions: MariaDB is running under the path being tested.
- Command or action: `stat` of the socket directory and socket inode named by the server configuration. The Capacity runbook requires the guarded inode to be `root:root` mode `0600` and the directory to be the `--user` account mode `0700`.
- Expected result: Those modes while the guard is the owner. This pack does not change them.
- Evidence: `stat` output.
- Pass/fail: Host execution only.
- Recovery if it fails: Do not chmod the live socket from this document.
- Host verification: Required.

## 9. Recovery journal and permissions

### JRN-01

- Purpose: Script state directory permissions.
- Preconditions: ID-01.
- Command or action: `stat -c '%F %U %a %n' /var/lib/instacertify/recovery`
- Expected result: A real directory, owner root, mode `700`, not a symlink. The scripts create it that way and die if the state path is a symlink.
- Evidence: `stat` line.
- Pass/fail: Pass when the directory matches, or `not-executed` if the QA host has not created it yet. Do not create it from this pack.
- Recovery if it fails: Stop.
- Host verification: Required.

### JRN-02

- Purpose: Operation-record durability the scripts implement.
- Preconditions: A script run has flushed `operation.record`.
- Command or action: Documented manual action. Read keys `operation`, `status`, `phase`, and `site` from `/var/lib/instacertify/recovery/operation.record`. Confirm `site=qa.instacertify.internal`.
- Expected result: The file is a regular file, mode `600`, owner root. Status is one of the values the script writes.
- Evidence: Those four keys and `stat`. Do not copy fingerprints into a ticket if the policy forbids it; the register may store them because they are hashes.
- Pass/fail: Pass when a real script run left a readable record. Otherwise `not-executed`.
- Recovery if it fails: Do not rewrite the record by hand.
- Host verification: Required.

### JRN-03

- Purpose: Capacity journal classification before any normal permit is written.
- Preconditions: `/var/lib/instacertify/recovery/maintenance-window.journal` is the Capacity journal. The scripts do not write this file.
- Command or action: Documented manual action. Classify the file with the Capacity rules: missing, installed, released-verified, handoff-empty, recovery, recovery-failed, or rejected. Do not append a line.
- Expected result: A rejected, torn, or `recovery-failed` journal does not get permit `/run/instacertify-recovery/mariadb-mode` content `normal`. A handoff file that contains `result=applied` is recovery, not ordinary startup.
- Evidence: The class and `stat` of the journal. Do not paste a malformed dump if it contains unexpected data; record the class and the reason code.
- Pass/fail: Host execution only. If the file is absent, the class is `missing` only when `lstat` returns ENOENT.
- Recovery if it fails: Do not write `state=released`.
- Host verification: Required.

## 10. Backup validation

### INST-01

- Purpose: Install the approved backup script where the other three scripts call it, without running it.
- Preconditions: A checkout that can read commit `bad531d84d5add02d15eb14952fcf24d7551c89b`. Root on the QA host. ID-01 passed.
- Command or action: From that checkout, as root:

```bash
commit=bad531d84d5add02d15eb14952fcf24d7551c89b
expected=fc742d06289128c501a498335a6f495a5a2a37bd892a5a7de44295509fa9e928
dest=/opt/instacertify/qa-backup.sh
tmp=$(mktemp)
git show "$commit:qa-ops/qa-backup.sh" > "$tmp"
actual=$(sha256sum "$tmp" | awk 'NR==1 { print $1 }')
test "$actual" = "$expected"
install -d -m 755 -o root -g root /opt/instacertify
if [ -e "$dest" ] || [ -L "$dest" ]; then
  if [ -L "$dest" ] || [ ! -f "$dest" ]; then
    echo "refusing to replace a non-regular path"
    rm -f -- "$tmp"
    exit 1
  fi
  have=$(sha256sum "$dest" | awk 'NR==1 { print $1 }')
  if [ "$have" != "$expected" ]; then
    echo "existing hash $have differs; operator approval is required before replace"
    rm -f -- "$tmp"
    exit 1
  fi
else
  install -m 755 -o root -g root "$tmp" "$dest"
fi
rm -f -- "$tmp"
stat -c '%F %U %a' "$dest"
sha256sum "$dest"
test -f "$dest" && test ! -L "$dest" && test -x "$dest" && test "$(stat -c '%U' "$dest")" = root
mode=$(stat -c '%a' "$dest")
case "$mode" in *2|*3|*6|*7) echo "world-writable"; exit 1 ;; esac
```

Do not run `/opt/instacertify/qa-backup.sh` in this step. If the existing hash differs, stop. Replace it only after the operator writes approval in the INST-01 evidence row, then repeat the `install -m 755 -o root -g root` from a new temp file that again matches `expected`. Do not use any other source file.

- Expected result: `sha256sum` of `/opt/instacertify/qa-backup.sh` prints `fc742d06289128c501a498335a6f495a5a2a37bd892a5a7de44295509fa9e928`. `stat` shows a regular file, owner root, and a mode that is executable and not world-writable (the script rejects modes ending in 2, 3, 6, or 7). The script was not executed.
- Evidence: The hash line, `stat`, and the operator note that the script was not started. If a different file was already present, the evidence row must contain the old hash and the approval before any replace.
- Pass/fail: Pass only when the installed hash matches and the stat checks pass. This pack does not perform the install.
- Recovery if it fails: Leave the destination unchanged. Do not execute the script.
- Host verification: Required.

### BAK-01

- Purpose: Create one backup.
- Preconditions: ID-01 through STOR-04, DB-01, DB-04, SITE-04, INST-01, and no `backup-attempt.record` or non-empty `plaintext.list`.
- Command or action: `/opt/instacertify/qa-backup.sh`
- Expected result: Exit 0 and stdout `backup-ok` plus the record path.
- Evidence: Full stdout and stderr, exit code, and the record path.
- Pass/fail: Pass only on that output and exit 0.
- Recovery if it fails: If stderr is `backup-failed` or a partial record remains, go to BAK-02. If stderr is `backup-partial-present`, do not start a second backup. See the incident sheet.
- Host verification: Required. Not run from Cursor Cloud.

### BAK-02

- Purpose: Recover an interrupted backup with the script's own command.
- Preconditions: `backup-attempt.record` or a non-empty `plaintext.list` or `backup-before.list` already exists. This checklist does not say how to interrupt a live backup. That command is not in the script or the runbook.
- Command or action: `/opt/instacertify/qa-backup.sh --recover-partial`
- Expected result: Exit 0 and stderr `backup-partial-recovered`, or exit 1 and stderr `backup-partial-retained`. `backup-partial-absent` means there was nothing to recover.
- Evidence: Stdout, stderr, exit code, and whether the attempt record is gone.
- Pass/fail: Pass only for `backup-partial-recovered` and exit 0. `backup-partial-retained` is a fail. A missing interruption method makes the row `blocked`, not passed.
- Recovery if it fails: Stop. Do not delete files under `/var/lib/instacertify/recovery` or `/var/backups/instacertify` by hand.
- Host verification: Required.

### BAK-03

- Purpose: The published age archive matches the record hash.
- Preconditions: BAK-01 passed.
- Command or action: `sha256sum` of the `age_file` path stored in the backup record, compared with the record key `age_sha256`.
- Expected result: The hashes match. The record's `status` is `complete`. `age_published` is the value the script wrote.
- Evidence: Both hashes and `stat` of the age file (mode and owner only).
- Pass/fail: Pass only when the hashes match.
- Recovery if it fails: Do not run restore-test on that record. Use the incident sheet.
- Host verification: Required.

### BAK-04

- Purpose: Plaintext paths are gone after a successful backup.
- Preconditions: BAK-01 passed.
- Command or action: Documented manual action. Confirm `/var/lib/instacertify/recovery/plaintext.list` is empty or absent and `backup-attempt.record` is absent.
- Expected result: The script dies with `plaintext cleanup is incomplete` when this is not true. After success both are clear.
- Evidence: `ls -l` of those two paths.
- Pass/fail: Pass when both are clear after BAK-01.
- Recovery if it fails: BAK-02. Do not `rm` other site files.
- Host verification: Required.

## 11. Restore-test validation

### RST-01

- Purpose: Restore the selected backup and then put the safety backup back.
- Preconditions: BAK-03. The record path matches `/var/backups/instacertify/*.record`, is a regular file, and is not a symlink. Supervisor programs are all running, or the script dies with `supervisor programs are not all running`.
- Command or action: `/opt/instacertify/qa-restore-test.sh <backup-record>`
- Expected result: Exit 0 and stdout `restore-test-ok` plus the record path. `operation.record` ends at `status=complete` and `phase=complete`.
- Evidence: Stdout, stderr, exit code, and the four operation keys from JRN-02.
- Pass/fail: Pass only on that output and exit 0. Database and file restoration are inside this command. There is no separate restore command in the script.
- Recovery if it fails: RST-02 if the record is `in-progress` or `needs-recovery`. Otherwise stop.
- Host verification: Required.

### RST-02

- Purpose: Recovery after an interrupted restore-test.
- Preconditions: `operation.record` shows `operation=restore-test`, `status` `in-progress` or `needs-recovery`, and `restore_backup` equal to the same record. The interruption command itself is not specified.
- Command or action: `/opt/instacertify/qa-restore-test.sh <same-backup-record>`
- Expected result: Stderr `recovery-finished` and exit 1. That exit 1 means recovery finished and the original restore-test did not complete. Stderr `recovery-failed` and exit 1 is a failure.
- Evidence: Stderr, exit code, and `status`/`phase` after the run.
- Pass/fail: Pass for the recovery invocation only when stderr is exactly `recovery-finished` and status is `recovered`. Do not treat exit 1 as a script crash in that case.
- Recovery if it fails: Stop. Do not launch deploy or rollback on top of `recovery-failed`.
- Host verification: Required.

## 12. Deploy validation

### DEP-01

- Purpose: Deploy one confirmed commit.
- Preconditions: RST-01 has returned the site to the recorded fingerprints, or the host owner has confirmed a clean QA site another way that the script accepts. No partial backup. The target is the full commit SHA, not a branch name. Current `instacertify` HEAD is not that SHA.
- Command or action: `/opt/instacertify/qa-deploy.sh --confirm <commit>`
- Expected result: Exit 0 and stdout `deploy-ok` plus the commit. `operation.record` is `operation=deploy`, `status=complete`.
- Evidence: Stdout, stderr, exit code, and `git -C /opt/instacertify/frappe-bench/apps/instacertify rev-parse HEAD`.
- Pass/fail: Pass only on `deploy-ok` and exit 0. `deploy-not-needed` with exit 1 means the checkout was already that commit. That is not a successful deploy test.
- Recovery if it fails: DEP-02 when status is `in-progress` or `needs-recovery` for this same target. Otherwise stop.
- Host verification: Required.

### DEP-02

- Purpose: Recovery after an interrupted deploy.
- Preconditions: `operation=deploy`, status `in-progress` or `needs-recovery`, `to_commit` equal to the same full SHA. Interruption command is not specified.
- Command or action: `/opt/instacertify/qa-deploy.sh --confirm <same-commit>`
- Expected result: Stderr `recovery-finished` and exit 1, with status `recovered`. `recovery-failed` is a failure.
- Evidence: Stderr, exit code, HEAD of `instacertify`, and the operation keys.
- Pass/fail: Pass for this recovery row only on `recovery-finished`.
- Recovery if it fails: Stop. Do not choose a different commit.
- Host verification: Required.

## 13. Rollback validation

### RBK-01

- Purpose: Roll back a completed deploy to the recorded previous commit.
- Preconditions: DEP-01 completed. `operation.record` is `operation=deploy` and `status=complete`. The confirm value is `from_commit` from that record, not a newly chosen SHA.
- Command or action: `/opt/instacertify/qa-rollback.sh --confirm <from_commit>`
- Expected result: Exit 0 and stdout `rollback-ok` plus that commit. Status becomes `rolled-back`.
- Evidence: Stdout, stderr, exit code, and `rev-parse HEAD`.
- Pass/fail: Pass only on `rollback-ok` and exit 0. `rollback-not-needed` is not this test.
- Recovery if it fails: RBK-02 when status is `in-progress` or `needs-recovery`. Otherwise stop.
- Host verification: Required.

### RBK-02

- Purpose: Recovery after an interrupted rollback.
- Preconditions: Status `in-progress` or `needs-recovery` for `operation=rollback` or `operation=deploy`, and the confirm commit is the recorded `from_commit`. Interruption command is not specified.
- Command or action: `/opt/instacertify/qa-rollback.sh --confirm <from_commit>`
- Expected result: Stderr `recovery-finished` and exit 1. `recovery-failed` is a failure.
- Evidence: Stderr, exit code, and operation keys.
- Pass/fail: Pass for this recovery row only on `recovery-finished`.
- Recovery if it fails: Stop.
- Host verification: Required.

## 14. Failure-injection tests

### FAIL-01

- Purpose: Record that backup, restore, deploy, and rollback interruption methods are not specified.
- Preconditions: None.
- Command or action: None. Do not send a signal, `kill`, or `timeout` that the scripts and the Capacity runbook do not name.
- Expected result: The row stays `blocked`. Recovery commands that do exist are BAK-02, RST-02, DEP-02, and RBK-02.
- Evidence: A pointer to `coverage-review.md` gap 3.
- Pass/fail: Do not mark this passed.
- Recovery if it fails: Not applicable.
- Host verification: Not a runtime test.

### FAIL-02

- Purpose: MariaDB guard failure behavior from the Capacity runbook.
- Preconditions: The guard unit is installed and a window is open. This pack does not induce the failure.
- Command or action: Documented manual action only after a real guard failure: read the journal class and `systemctl is-active mariadb.service`. Do not `systemctl start mariadb.service` while the class is `recovery-failed`.
- Expected result: Permit absent, masks still applied, no automatic start.
- Evidence: Journal class and `systemctl is-active`.
- Pass/fail: `not-executed` until a real failure is observed. Do not cause one from this pack.
- Recovery if it fails: Incident sheet. Do not write a normal permit.
- Host verification: Required.

## 15. Reboot recovery tests

### BOOT-01

- Purpose: `/run` is cleared and the script state directory on disk remains.
- Preconditions: JRN-02 has a record, STOR-03 passed, and the host owner has approved a reboot of the QA host.
- Command or action: Documented manual action: reboot the QA host. After boot, `findmnt -T /run -no FSTYPE` and `test -d /var/lib/instacertify/recovery`.
- Expected result: `/run` is tmpfs. The recovery directory is still present. A permit that lived only under `/run/instacertify-recovery/` is gone until secure recreates it.
- Evidence: `findmnt` and `ls` of the recovery directory and of `/run/instacertify-recovery`.
- Pass/fail: Host execution only.
- Recovery if it fails: Stop. Do not restore `/run` from a copy.
- Host verification: Required.

### BOOT-02

- Purpose: A verified `released` journal recreates the normal permit.
- Preconditions: JRN-03 class is `released-verified` before the reboot, and the Capacity units are installed.
- Command or action: After BOOT-01, `cat /run/instacertify-recovery/mariadb-mode` and `systemctl show -p ActiveState -p Result instacertify-mariadb-gate.service instacertify-mariadb-restricted.service`.
- Expected result: The permit file's bytes are `normal` plus a newline. The restricted unit's result is the condition-skip class from SYS-03. MariaDB may use the guard's normal branch.
- Evidence: The permit bytes in a quoted form, and the show output.
- Pass/fail: Host execution only. Absent units are `blocked`.
- Recovery if it fails: Do not hand-write the permit if the journal is not `released-verified`.
- Host verification: Required.

### BOOT-03

- Purpose: `recovery-failed` and a rejected journal do not create a normal permit.
- Preconditions: The journal class is `recovery-failed` or `rejected` before reboot. Do not damage a journal to create this state in this pack.
- Command or action: After reboot, `test -f /run/instacertify-recovery/mariadb-mode`; `systemctl is-active mariadb.service`.
- Expected result: The permit is absent. MariaDB was not started by the gate.
- Evidence: The test exit code and `is-active`.
- Pass/fail: Host execution only. If that journal state is not already present, the row is `blocked`, not manufactured.
- Recovery if it fails: Incident sheet.
- Host verification: Required.

### BOOT-04

- Purpose: Handoff with applied controls stays on the recovery path.
- Preconditions: The journal's last state is `handoff` and it contains `result=applied`. Do not create that file here.
- Command or action: After reboot, confirm `start-restricted` exists and the permit is not `normal`, then SYS-03.
- Expected result: Restricted recovery runs. Ordinary startup does not.
- Evidence: `ls` of `/run/instacertify-recovery` and SYS-03 output.
- Pass/fail: Host execution only.
- Recovery if it fails: Do not force permit `normal`.
- Host verification: Required.

## 16. Final evidence and sign-off

### SIGN-01

- Purpose: The evidence register matches this checklist.
- Preconditions: Every other row has a status.
- Command or action: Documented manual action. Compare test IDs in this file with `B-evidence-register.md`.
- Expected result: Every ID appears once. No row is `passed` without a command transcript reference. Host-specific rows are not `passed` from static reading.
- Evidence: The completed register and report.
- Pass/fail: Pass when that comparison holds.
- Recovery if it fails: Correct the register. Do not change the scripts.
- Host verification: Reviewer action.

### SIGN-02

- Purpose: Human sign-off.
- Preconditions: SIGN-01.
- Command or action: The reviewer writes their name, the Asia/Kolkata time, and whether execution is accepted, blocked, or failed.
- Expected result: The report template is filled from the register. This pack's initial report leaves every test `not-executed`.
- Evidence: `C-qa-test-report-template.md` after execution.
- Pass/fail: Not applicable until execution.
- Recovery if it fails: Do not merge PR #1 on the basis of this pack.
- Host verification: Human review.
