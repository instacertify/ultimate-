The gate now pulls the restricted unit into every start, and a verified `released` journal recreates the normal permit after `/run` is cleared. The rest of the lifecycle is unchanged.

## Capacity

**Class: controlled maintenance window.** Temporary system changes only. No change to table data, grants, or site-file contents. If a control cannot be enforced or a live check fails, stop. Do not drop a remaining control to force the sequence on.

In scope: the units below, systemd masks, `event_scheduler` when the preflight value is `ON` or `OFF`, the socket directory and socket inode, a temporary packet filter, the immutable attribute on the listed paths, and `FLUSH TABLES WITH READ LOCK` only on the guard’s own client, and only when this section says that client is alive.

Prohibited: `INSERT`, `UPDATE`, `DELETE`, `DDL`, `GRANT`, `REVOKE`, editing `site_config.json`, and editing files under `public/files` or `private/files`. `max_connections`, `max_user_connections`, and `init_connect` are not used.

Do not create a backup or an age archive here. Do not pass `--password`. Do not set `MYSQL_PWD`, `MYSQL_HOME`, or `GZIP`. Clients use `mariadb --defaults-file=/root/.my.cnf` only. Arithmetic is in Python integers. Do not keep `mariadb-dump` or `gzip` stdout.

`/run` is tmpfs. A packet filter, a socket inode, a read-lock session, the datadir flock, and `/run/instacertify-recovery/mariadb-mode` are gone after reboot and power loss. The journal, immutable flags, and systemd masks survive only when they were already durable. Nothing here was executed on the QA host.

### One MariaDB lifecycle

Installing `mariadb.service.d/instacertify-window.conf` does not change the parent of a `mysqld` that is already running. That process stays the vendor main PID until it exits.

Ownership is true only when all of these are true together: `systemctl show -p MainPID` is `/usr/local/sbin/instacertify-mariadb-guard`, `/run/instacertify-recovery/guard.pid` contains that pid, and that pid’s child is the only `mysqld`. The cleanup permit step runs only after that proof.

Entry while MariaDB is already up is a handoff. The vendor process is restricted, then stopped, then proved absent, and only then replaced by the guard. From `state=open` onward there is one cleanup path, and it is the guard’s.

One datadir lock prevents a second server if a unit is started by hand. `/run/instacertify-recovery/datadir.lock`, root:root, mode `0600`. The restricted wrapper and the guard each take `flock(LOCK_EX|LOCK_NB)` and hold it until their own `mysqld` has been reaped. The loser exits before `exec`. Exit of the holder releases the lock. This lock is in addition to the systemd order below.

### event_scheduler preflight

Read `@@GLOBAL.event_scheduler` before units, masks, the socket, the filter, immutable flags, the handoff stop, and `state=handoff`.

MariaDB documents `ON`, `OFF`, and `DISABLED`. `DISABLED` can be selected only at startup. `SET GLOBAL` cannot set it and cannot restore it. If the value is `DISABLED`, or it cannot be read, stop with the host unchanged.

If the value is `ON` or `OFF`, record that exact string as a complete journal line `scheduler-value=ON` or `scheduler-value=OFF`, then `fsync` the journal. A later `SET GLOBAL` uses only that string, then the same session reads it back. A later read of `DISABLED` aborts. A journal that contains `scheduler-value=DISABLED` is rejected at boot.

The runtime change to `OFF` is made only after the guard is the owner and its read lock is held. It is not made on the vendor process, because the handoff stop would drop it. When that change is made, write `control=scheduler result=applied`.

### Journal

`/var/lib/instacertify/recovery/maintenance-window.journal`, owner root, group root, mode `0600`, one link, on the bench device. Every change is a complete line, `fsync` of the file, then `fsync` of the directory. A boot reader does not treat a torn final line as a record.

Complete lines are only:

- `state=installed`, `state=handoff`, `state=open`, `state=recovering`, `state=releasing`, `state=released`, `state=recovery-failed`
- `control=immutable|scheduler|socket|filter|units|lock result=applied|restored`
- `permit=normal` or `permit=guarded`
- `guard-accepts-normal=verified`
- `scheduler-value=ON` or `scheduler-value=OFF`

| State | Meaning |
|---|---|
| `installed` | No window. The next MariaDB start may use the guard’s normal branch. |
| `handoff` | Entry has started. The vendor PID may still be alive. The guard is not the owner. |
| `open` | The guard is the owner. Measurement may run. Cleanup has not started. |
| `recovering` | Boot recovery. No backup is resumed. |
| `releasing` | Cleanup has started. This is not success. |
| `released` | The final live checklist passed and the permit was `normal` when that line was fsynced. |
| `recovery-failed` | No automatic start. |

`state=open` is written only after the guard-ownership proof. `state=released` is written only after the final live checklist and the proof lines below.

### Secure at boot

Secure runs before the restricted unit, the gate, and `mariadb.service`. It classifies the journal before it creates a permit, `start-restricted`, or `start-finish`.

**Read.** `lstat` the journal path and do not follow a symlink. `ENOENT` is class `missing` only when every existing parent is a real directory. Any other `lstat` or `open` error, a symlink, a non-regular file, a uid other than 0, a gid other than 0, a mode other than `0600`, `st_nlink` other than 1, or a device other than the bench device (`st_dev` of `/opt/instacertify/frappe-bench`) is class `rejected`. Read the bytes with `O_NOFOLLOW`. A second read must match the first. NUL, invalid UTF-8, an unknown line, or a non-empty final line without `\n` is class `rejected`. An empty file is class `rejected`. `missing` is only `ENOENT`.

**Class.** Use the last complete `state=` line.

- `recovery-failed` when that last line is `state=recovery-failed` and the file is readable under the rules above.
- `released-verified` when that last line is `state=released`, `state=recovery-failed` does not appear, `state=releasing` appears before it, nothing except the terminating newline follows it, and the proof set below is present after the last `state=releasing`. Every `control=<name> result=applied` has a later `control=<name> result=restored` before `state=released`. `scheduler-value=` is `ON` or `OFF`.
- `recovery` when the last line is `state=open`, `state=recovering`, `state=releasing`, or `state=handoff` with at least one `control=* result=applied`.
- `handoff-empty` when the last line is `state=handoff` and the file has no `result=applied` line.
- `installed` when the last line is `state=installed` and the file has no unrestored `result=applied` line.
- `rejected` for every other readable file, including a `released` line that fails the proof set, a `recovery-failed` line that is not the last state, and an `installed` file that still has an unrestored `result=applied`.

The `released` proof set, after the last `state=releasing` and before `state=released`, is: `control=immutable result=restored`, `control=scheduler result=restored`, `control=socket result=restored`, `control=filter result=restored`, `control=units result=restored`, `control=lock result=restored`, `permit=normal`, and `guard-accepts-normal=verified`.

**Act.** Create `/run/instacertify-recovery` as a real directory, root:root, mode `0700`. If that path exists and is not that directory, stop with class `rejected`.

- `rejected`: do not create the permit, `start-restricted`, or `start-finish`. If `mariadb-mode` is a regular file or a symlink, unlink that directory entry. Masks go on. Flags are not changed. No state line is written.
- `recovery-failed`: same permit and flag rule. Do not write a new state. Masks go on. Flags are not changed.
- `recovery`: do not write `normal`. Remove a regular-file or symlink permit if one is present. Atomically create `start-restricted`. Leave `start-finish` absent. If the last state was `handoff` or `open`, append `state=recovering` and `fsync` the journal and its directory.
- `missing` or `installed`: do not create `start-restricted` or `start-finish`. Atomically write permit `normal`.
- `handoff-empty`: append `state=installed`, `fsync` the journal and its directory, then atomically write permit `normal`. Do not create `start-restricted` or `start-finish`.
- `released-verified`: do not create `start-restricted` or `start-finish`. Atomically write permit `normal`, including when a `guarded` permit was left behind.

**Atomic permit on tmpfs.** The path is `/run/instacertify-recovery/mariadb-mode`. `lstat` it. A directory at that path is class `rejected` and no permit is written. Unlink a symlink. Write `normal\n` to `mariadb-mode.tmp` opened with `O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW` and mode `0600`. `fsync` that fd. `rename` it onto `mariadb-mode`. `fsync` the directory fd. `rename` on this same tmpfs replaces the directory entry in one step, so a same-boot crash leaves either the previous regular file or the complete new file. A crash before `rename` leaves the old entry and a `*.tmp` file, which the next secure run unlinks before `O_EXCL`. `fsync` on tmpfs does not survive reboot or power loss. The journal on the bench device is the record that does. The next boot runs secure again and recreates the permit from that journal.

`start-restricted` and `start-finish` use the same `O_EXCL`, `fsync`, and `rename` sequence. Their content is `1\n`.

### Dependency graph

No `Conflicts=` edge exists. The gate `Wants=` the restricted unit, so a start of the gate adds that unit to the same transaction. `Requires=` is not used from the gate to the restricted unit: the restricted unit stays `active (exited)` after success, and a later `systemctl stop` of it must not stop the gate or MariaDB. A failed restricted start is refused by the gate process, whose non-zero exit cancels MariaDB through `Requires=` and `After=` on the gate.

```
instacertify-window-secure.service
  Before: restricted, gate, mariadb.service, finish
  Wants from: multi-user.target

instacertify-mariadb-restricted.service
  After + Requires: secure
  Before: gate, mariadb.service
  Condition: start-restricted exists AND guard.pid is absent
  Wants from: multi-user.target and from the gate

instacertify-mariadb-gate.service
  After + Requires: secure
  Wants: restricted
  After: restricted
  Before: mariadb.service
  Wants from: multi-user.target

mariadb.service
  After + Requires: secure
  After + Requires: gate
  After: restricted
  does not Wants= or Requires= restricted
  Before: finish
  Condition: mariadb-mode exists

instacertify-window-finish.service
  After + Requires: mariadb.service
  After: gate, restricted
  Condition: start-finish exists
  no Before= edge toward secure, restricted, gate, or mariadb

helper oneshots
  not wanted by any target
  no After=/Before= edge to secure, restricted, gate, mariadb, or finish
```

`After=` waits until the restricted job has finished and, for the guard, until `Type=notify` ready. The gate timer starts only after that restricted job has finished. Finish starts after ready and has no edge back.

### What the gate accepts

The gate does not `exec` `mysqld` and it does not call `systemctl start` on the restricted unit. `Wants=` and `After=` have already queued that job and waited for it. The gate reads `systemctl show` and `lstat` of the journal. If `systemctl show` fails, the gate exits 1 and writes neither permit nor `start-finish`.

Properties: `LoadState`, `FragmentPath`, `ActiveState`, `SubState`, `Result`, `ConditionResult`, `AssertResult`, `ExecMainCode`, `ExecMainStatus`, `ExecMainPID`, `ExecMainStartTimestamp`, `ExecMainExitTimestamp`, `InvocationID`, `NRestarts`.

**Successful restricted recovery.** All of these: `LoadState=loaded`; the fragment path is the restricted unit; `ActiveState=active`; `SubState=exited`; `Result=success`; `ConditionResult=yes`; `AssertResult=yes`; `ExecMainCode=1`; `ExecMainStatus=0`; `ExecMainStartTimestamp` and `ExecMainExitTimestamp` and `InvocationID` are non-empty; the journal class is `recovery`; `start-restricted` exists; `guard.pid` is absent. Then, still mandatory: the restricted cgroup `cgroup.procs` is empty; `restricted.pid` is absent; no process has a cwd or fd on the datadir; `ibdata1` and `aria_log_control` have no `fcntl` lock; the gate can take the datadir flock and then release it. Only then does the gate run the nft install unit, atomically write permit `guarded\n`, atomically create `start-finish`, and exit 0.

**Legitimate condition skip.** All of these: `LoadState=loaded`; `ActiveState=inactive`; `SubState=dead`; `Result=condition`; `ConditionResult=no`; `AssertResult=yes`; `ExecMainStartTimestamp` empty; `ExecMainPID=0`; `ExecMainCode=0`; `ExecMainStatus=0`; `NRestarts=0`; `start-restricted` is absent; `guard.pid` is absent; the restricted cgroup is empty; `restricted.pid` is absent; the datadir flock can be taken and released. The journal class is `missing`, `installed`, or `released-verified`. The permit is a regular file, root:root, mode `0600`, content exactly `normal\n`. The gate exits 0 and does not create a permit, `start-restricted`, or `start-finish`. A skip does not require `ibdata1` to be unlocked, because the live entry starts the gate while the vendor server still holds that file.

**Never executed.** `ActiveState=inactive`, `SubState=dead`, `Result=success`, and an empty `ExecMainStartTimestamp`. That is the default show state of a unit whose job did not run. The gate exits 1. It does not treat this as a skip.

**Fail closed.** Exit 1, with no `guarded` permit and no `start-finish`, when the result is `timeout`, `exit-code`, `signal`, `core-dump`, `watchdog`, `resources`, `oom-kill`, `start-limit-hit`, `assert`, or `failed`; when `ActiveState=failed`; when the success properties are present but the cgroup, pid, fd, `fcntl`, or flock check fails; when `Result=condition` while the journal is `recovery` or `start-restricted` exists; when the class is `rejected` or `recovery-failed`; when the permit is missing or not exactly `normal\n` on a skip; or when the show output matches none of the two accepted sets. Secure has already withheld `normal` for `rejected` and `recovery-failed`.

A non-zero gate exit fails the gate job. `mariadb.service` has `After=` and `Requires=` on the gate, so systemd does not start it.

### Boot ordering

**Ordinary boot** (`missing`, `installed`, `released-verified`, or `handoff-empty`). Secure writes permit `normal` and does not create `start-restricted`. The restricted job is in the transaction because the gate `Wants=` it and `multi-user.target` wants it. Its condition fails. `Result=condition`. The gate accepts that skip and exits 0. The guard takes the datadir flock and execs the recorded vendor command. Finish’s condition fails. One `mysqld` runs.

**Recovery boot** (`recovery`). Secure creates `start-restricted` and does not write `normal`. The restricted condition is evaluated after secure, so the flag is already there. Restricted takes the flock, runs crash recovery in `PrivateNetwork=yes` and `PrivateTmp=yes`, reaps its child, removes its pid file, and exits 0. The gate then applies the success list above, including the flock and the empty-cgroup, pid, fd, and `fcntl` checks, and only then writes permit `guarded`. The guard execs one `mysqld` and notifies ready only after the socket unit has returned and the read lock is held. Finish runs after ready. No backup script is started.

**Restricted failure, timeout, or a leftover.** The show result is not the success set, or the cgroup, pid, fd, `fcntl`, or flock check is dirty. The gate writes neither permit nor `start-finish` and exits 1. MariaDB and finish do not start. The signal unit is used for a remaining `mysqld`. If absence is then proved, the journal becomes `recovery-failed`. If a listener survives `SIGKILL`, the nft install unit runs again and the journal becomes `recovery-failed`. Masks stay.

**Guarded start failure.** The gate has exited 0 and the permit is `guarded`. `mariadb.service` then fails or times out. The helper proves the cgroup and the listeners empty, unlinks the permit, and writes `recovery-failed`. Finish does not run. Masks and the filter stay.

**Live handoff.** The entry coordinator starts the gate once, while the journal is still `missing`, `installed`, or `released-verified`, so the restricted unit condition-skips and the gate’s ordinary branch exits 0. The coordinator then writes `state=handoff`. It does not restart the gate and it does not create `start-restricted`. A later `systemctl start mariadb.service` finds the gate already active and does not run the restricted unit again.

### Guard prerequisites

`establish_guard_prerequisites` runs inside the gate on recovery boot, and inside the entry coordinator on a live handoff, before every guarded exec. Each item is read from the live system.

The journal class must be `recovery`, or the live journal state must be `handoff` after the vendor stop. `released-verified`, `installed`, `missing`, `handoff-empty`, `recovery-failed`, and `rejected` do not get a guarded start.

1. **Listeners.** Rebuild the set from the recorded vendor `ExecStart`, unit environment, and option files. Incomplete enumeration stops the start.
2. **Masks.** ssh, sshd, cron, crond, atd, enabled timers, every getty except the recorded console, and bench web, socketio, workers, and the scheduler are masked and inactive. If one is not, mask it and read `systemctl show` again. Write `control=units result=applied` when the window first applies a mask.
3. **Filter.** Start `instacertify-nft-install.service` and wait for `Result=success`. Table `inet instacertify_window`, hook `input`, family `inet`, drops every enumerated TCP port for IPv4 and IPv6. `nft list` must show that table. Write `control=filter result=applied`.
4. **Socket directory.** Each filesystem socket parent is the `--user` uid and gid, mode `0700`. If a socket inode exists and the datadir flock can be taken, unlink the stale inode and release the flock. Write `control=socket result=applied` when the mode is changed for the window.
5. **No server.** The MariaDB cgroup and the restricted cgroup are empty, `ss` has none of the enumerated listeners, and the datadir flock can be taken and released. A survivor is handed to the signal unit.
6. **Datadir.** No `fcntl` lock on `ibdata1` or `aria_log_control`, no pid file, no cwd or fd on the datadir.
7. **Permit.** Only after 1–6, atomically write `guarded\n` and append `permit=guarded`.

The guard writes `guard.pid` only after it holds the datadir flock. It refuses to `exec` if `restricted.pid` exists or the flock is busy. The socket unit sets the new socket inode to `root:root` mode `0600` before any client. The guard sends ready only after that inode check, a live filter list, masks still in place, `ss` showing only the enumerated listeners, failed probes (`nobody` on the socket, TCP to `127.0.0.1` and `::1` on each enumerated port), and the capability quiet audit. When the journal is `handoff`, `recovering`, or `releasing`, the guard also holds `FLUSH TABLES WITH READ LOCK` on its own client before ready. Any miss kills the child through the signal unit, unlinks the permit, and does not write `open` or `released`.

### Socket ownership

In MariaDB `sql/mysqld.cc`, `set_user` runs before `network_init()`. The bind uses `umask(0)`, so the inode is mode `0777`, owned by `--user`. The directory must be writable by that uid.

`--user` is the vendor system account, shell `nologin` or `false`, not root. The guard runs as root. The socket unit sets the directory before `exec` when it is stale, and sets the inode to `root:root` mode `0600` after the bind, before any client. If `chown` fails, the child is killed through the signal unit. The directory is not widened.

While the vendor PID is still the one listening, the same directory mode and inode mode are applied, through the socket unit, to close it before `systemctl stop`. That inode disappears with the process. The guard creates the next one. An abstract socket, a relative path, or socket activation stops the campaign.

The restricted boot instance uses `/tmp/instacertify-mysql`, mode `0700`, owned by `--user`, and the same inode rule before its SQL. It is not started while `mariadb.service` is active, while `guard.pid` exists, or while the datadir flock is held.

### Handoff from an already-running server

1. Preflight and record originals, including `scheduler-value=`, vendor `ExecStart`, `Type`, `User`, `Group`, socket `stat`, unit states, listener set, and the capability snapshot. No system change yet.
2. Install the units and the drop-in. `daemon-reload`. Leave the running PID as the vendor server.
3. Start secure and the gate while the journal is still `missing`, `installed`, or `released-verified`. The restricted unit condition-skips. The gate exits 0.
4. `fsync` `state=handoff` before the first mask, filter rule, or socket change.
5. Apply masks, the nft install unit, and the socket unit against the live socket. Journal each `result=applied` after a live read-back. The vendor process stays the listener until step 6.
6. `systemctl stop mariadb.service`. For journal `handoff`, `stop-post` remasks, proves the cgroup and listeners are gone, and does not write `recovery-failed` or `normal`.
7. Repeat the absence, cgroup, flock, and datadir checks. A survivor goes to the signal unit. If one remains, `recovery-failed`, and the guard is not started.
8. Run the prerequisite list in the entry coordinator. Write the `guarded` permit only at step 7. `systemctl start mariadb.service`. The gate is already active, so this start does not run the gate again and does not queue the restricted unit again.
9. Prove ownership. Under the guard’s lock, `SET GLOBAL event_scheduler=OFF` when the recorded value is `ON`, and verify. When the recorded value is `OFF`, verify it is `OFF`.
10. `fsync` `state=open`.

A clean handoff does not create `start-restricted`. Crash recovery after reboot or power loss is the path that runs the restricted unit.

### Planned window after ownership

With `state=open` and the guard proved:

The immutable-set unit walks `sites/qa.instacertify.internal/site_config.json` and every directory and regular file under `public/files` and `private/files`. It does not touch `private/backups` or `/run/instacertify`. After `lsattr` confirms the flag, write `control=immutable result=applied`. On the guard’s lock session, `INNODB_TRX` is empty or only that `CONNECTION_ID()`, and `PROCESSLIST` has no other client. That session `UNLOCK TABLES`, checks `performance_schema.metadata_locks` for no backup or global read lock, disconnects, and exits. Write `control=lock result=applied` for the short hold and `control=lock result=restored` after that client is gone. The `mysqld` child stays. The next client is `mariadb-dump`. Socket, filter, and masks stay closed for the dump and the scripts.

### Cleanup

`state=releasing` is `fsync`ed before any control is removed. On a recovery boot, finish performs this section after the guard is ready. On a planned window, the entry coordinator performs it. Every step reads the live object. After each verification, write the matching `control=<name> result=restored` line even when the live object was already at the recorded value.

1. **Immutable.** `lsattr` each journaled path. The immutable-clear unit clears `i` where it is set. A second walk must show none. Then `control=immutable result=restored`.
2. **Scheduler.** Read `@@GLOBAL.event_scheduler`. `SET GLOBAL` only if it differs from the recorded `ON` or `OFF`. Read it back. `DISABLED` aborts. Then `control=scheduler result=restored`.
3. **Lock.** If the guard’s client still holds it, unlock and verify on that session, then that client pid is gone and `mysqld` remains. If it does not, one root session verifies that nobody holds it, then exits. Then `control=lock result=restored`.
4. **Socket.** `stat`, and where it differs the socket unit applies the journaled original. Then `control=socket result=restored`.
5. **Filter.** The nft delete unit exits only when a new `nft list` shows the table absent. Then `control=filter result=restored`.
6. **Units.** `systemctl show`, restore where different, read again. Then `control=units result=restored`.
7. **Permit.** Only with the ownership proof and the same `mysqld` pid: atomically write `normal\n`. Append `permit=normal`. The guard writes `guard-accepts-normal` after it reads `normal`, while the journal is still `releasing`. Append `guard-accepts-normal=verified`. The guard does not exec another server and it does not exit.
8. **Released.** Immediately before `fsync` of `state=released`: the six `result=restored` lines, `permit=normal`, and `guard-accepts-normal=verified` are already in the journal; no `i` remains; scheduler is exact; the lock is gone; socket `stat` matches; the nft table is absent; units match; the permit reads `normal\n`; ownership still holds; `ss` shows only the enumerated listeners; the capability quiet audit passes. Any miss calls the failure helper and does not write `released`.

Success does not stop the unit. After the guard has reread `released`, a later exit with permit `normal` is a normal stop.

### Failure helper

The helper stops MariaDB and proves it absent before returning. It holds an exclusive flock on `/run/instacertify-recovery/fail.lock`. A nested call exits 0.

`stop-post` does not call `systemctl stop`. It starts `instacertify-signal.service` for leftover `mysqld` and `mariadbd` pids, first `SIGTERM`, then `SIGKILL`. `on-failure` may `systemctl stop mariadb.service` with a 30-second limit, then the signal unit if needed.

Then it unlinks the permit and `guard-ready`, remasks, and requires an empty MariaDB cgroup, an empty restricted cgroup, no matching `ss` listen, and a takeable datadir flock, which it then releases.

| Journal | After absence is proved | If a listener survives `SIGKILL` |
|---|---|---|
| `handoff` | Leave `handoff`. Do not write `normal` or `recovery-failed`. | Rebuild filter and socket, `recovery-failed`. |
| `releasing` | Leave `releasing`. | Same rebuild, `recovery-failed`. |
| `open` or `recovering` | `recovery-failed`. | Same, after the rebuild. |
| `recovery-failed` | Stay. Remask. | Rebuild restrictions. |
| `missing`, `installed`, `released` with permit `normal` or absent | Exit 0. Do not mask. If `released` and the permit is absent, do not invent one here; the next secure boot recreates it after validation. | Not this row. |
| `released` with permit `guarded` | Unlink, mask, `recovery-failed`. | Rebuild restrictions too. |
| Unreadable or rejected | Remask, no invented state, no flag change, no normal permit. | Rebuild restrictions, still no invented success. |

`Restart=no` and an empty `SuccessExitStatus=` make `SIGKILL` a failure, so `OnFailure=` runs as well as `ExecStopPost=`. The flock keeps that pair from nesting `systemctl stop`.

### Boot-state transitions

| Boot journal | Secure | Restricted job | Permit | MariaDB |
|---|---|---|---|---|
| Missing file | Ordinary. Atomic `normal\n`. No `start-restricted` | In the transaction, `Result=condition` | `normal\n` created for this boot | Guard’s normal branch after the gate accepts the skip |
| `installed`, valid | Same atomic `normal\n` | Same condition skip | `normal\n` recreated after `/run` was cleared | Normal branch |
| `released-verified` | Proof set checked, then atomic `normal\n` | Same condition skip | `normal\n` recreated from the journal | Normal branch |
| `handoff` with no `result=applied` | `state=installed` fsynced, then `normal\n` | Condition skip | `normal\n` | Normal branch |
| `handoff` with `result=applied`, or `open`, `recovering`, `releasing` | `start-restricted`. No `normal`. `state=recovering` if it was `handoff` or `open` | Runs to `active (exited)`, `Result=success`, then flock, empty cgroup, pid, fd, and `fcntl` | `guarded\n` only after that proof | Guard after the gate exits 0. Finish after ready. No backup |
| `recovery-failed` | No permit. Flags removed if planted. Masks on | Condition skip because `start-restricted` is absent. Gate still exits 1 because the class is `recovery-failed` | Absent | Not started |
| Unreadable, torn, malformed, or inconsistent | Class `rejected`. No permit. Masks on. Flags unchanged | Gate exits 1 | Absent | Not started |
| Restricted failure, timeout, or leftover | Recovery flags already set | Job ends failed or success is rejected by flock, cgroup, pid, fd, or `fcntl` | Not written | Gate exits 1. `Requires=` on the gate cancels MariaDB and finish |
| Guard failure after the gate exited 0 | Permit was `guarded` | Already exited | Unlinked by the helper | `recovery-failed`. Finish does not run |
| Live handoff, no reboot | Gate already active from its ordinary start | Not queued again | Absent through the stop, then `guarded\n` | Vendor pid, then the guard. No restricted exec |
| Cleanup success | Next reboot uses the `released-verified` row | Next boot condition-skips | `normal\n` while that same child pid stays, and again after the next reboot | Guard remains the owner until the campaign drop-in is removed |

### Capability policy

The reject list is unchanged. A process that holds any of these in `CapEff`, `CapPrm`, `CapInh`, or `CapAmb` fails the campaign unless it matches one verified exception below: `CAP_NET_ADMIN`, `CAP_DAC_OVERRIDE`, `CAP_DAC_READ_SEARCH`, `CAP_SYS_PTRACE`, `CAP_FOWNER`, `CAP_SYS_RESOURCE`, `CAP_SETUID`, `CAP_SETGID`, `CAP_SYS_ADMIN`, `CAP_KILL`, `CAP_LINUX_IMMUTABLE`, `CAP_SETFCAP`, `CAP_SYS_MODULE`, `CAP_BPF`, `CAP_SYS_BOOT`, `CAP_NET_BIND_SERVICE`, `CAP_CHOWN`.

Uid 0 is not an exception. A path under `/usr/local/sbin` is not an exception. The coordinators are not an exception.

**Snapshot, before any change.** Record exe device, inode, and SHA-256 for pid 1, `systemd-journald`, `systemd-udevd`, `dbus-daemon` if it is running, the vendor `mysqld`, `mariadb`, and `mariadb-dump`. Record each process’s four capability sets. Kernel threads (`PF_KTHREAD`) must have all four sets empty. If any process other than pid 1 and those snapshotted daemons holds a reject-list capability, stop with the host unchanged. Pid 1 is accepted only when its exe inode matches the recorded systemd binary. Its capability set is pinned to that snapshot.

**Coordinators.** The entry coordinator, secure, the gate, finish, the failure helper, and the guard parent run with `CapabilityBoundingSet=` empty except the guard and the restricted wrapper, whose bounding sets contain only `CAP_SETUID`, `CAP_SETGID`, and `CAP_NET_BIND_SERVICE`. `NoNewPrivileges=yes`. After the guarded child is exec’d, and before ready or before the restricted unit’s first SQL statement, the parent clears those three bits from all four sets. The quiet audit fails if a coordinator still holds a reject-list bit.

The entry coordinator is a transient systemd unit with an empty bounding set. The local console may start that unit. The console shell does not run nft, chattr, `kill` against `mysqld`, or `mysqld`. An SSH pty stops the campaign before `state=handoff`.

**Helpers.** Each helper is a root oneshot with no boot target and no ordering edge to the MariaDB units. It refuses to run unless its cgroup is exactly that service and its parent pid is 1. It has no children and it does not exec a shell, `nft`, or `chattr`.

| Unit | Bounding set, exact | Operation |
|---|---|---|
| `instacertify-nft-install.service` | `CAP_NET_ADMIN` | Create table `inet instacertify_window` from the journaled listener set |
| `instacertify-nft-delete.service` | `CAP_NET_ADMIN` | Delete that table |
| `instacertify-immutable-set.service` | `CAP_LINUX_IMMUTABLE` `CAP_FOWNER` | Set `FS_IMMUTABLE_FL` on a manifest path |
| `instacertify-immutable-clear.service` | `CAP_LINUX_IMMUTABLE` `CAP_FOWNER` | Clear `FS_IMMUTABLE_FL` on a manifest path |
| `instacertify-socket-tighten.service` | `CAP_CHOWN` `CAP_FOWNER` `CAP_DAC_OVERRIDE` `CAP_DAC_READ_SEARCH` | `chmod`/`chown` of the one journaled socket directory or inode |
| `instacertify-signal.service` | `CAP_KILL` | `SIGTERM` or `SIGKILL` of a pid whose exe inode is the recorded server binary |

The signal request is `/run/instacertify-recovery/signal-request`, root:root, mode `0600`. The helper ignores a pid whose exe inode does not match.

**mysqld child.** Only the child of the guard or of the restricted wrapper may hold a subset of `CAP_SETUID`, `CAP_SETGID`, and `CAP_NET_BIND_SERVICE`, and only before ready. After ready, and before the restricted unit’s first SQL, the child’s four capability sets are zero and its uid is the vendor `--user`. A client is accepted only with all four sets zero, the recorded inode, and a parent that is the entry coordinator or the guard.

**Quiet audit.** After every helper returns, at guard ready, before `state=open`, and immediately before `state=released`. Every helper cgroup is empty and `Result=success`. No process holds `CAP_NET_ADMIN` or `CAP_LINUX_IMMUTABLE`. No process holds any other reject-list bit except pid 1 and the snapshotted daemons, still equal to the snapshot.

### Listeners, dump, manifest, archives, devices

Enumeration uses the vendor command line, environment, and option files in the order `mariadbd --help --verbose` prints, including every server group, `!include`, `!includedir`, and `?includedir` from MariaDB 11.8.6. Later settings win. `--no-defaults`, `--defaults-file`, and `--defaults-extra-file` follow the MariaDB option-file rules. Enumeration fails closed on a non-`mysqld` executable, an unreadable include, Galera, a plugin-load list, an unparsed port or socket, or a `bind-address` that is not a list, `*`, `0.0.0.0`, or `::`. Empty or `*` means both families. `::` is both families. `extra-port` other than `0` or unset is another TCP port. `firewalld` or `ufw`, or an unfinished ruleset unit, keeps MariaDB stopped.

The dump command is `mariadb-dump --defaults-file=/root/.my.cnf --single-transaction --quick --lock-tables=false --default-character-set=utf8mb4 --skip-comments "$QA_DB" | gzip -c | wc -c`. It runs only in `state=open`, after the guard’s lock client has exited, with socket, filter, and masks still closed. MariaDB 11.8 `client/mysqldump.cc` takes `FLUSH TABLES WITH READ LOCK` only for `--lock-all-tables`, for `--master-data` without a consistent binlog position, or for `--single-transaction` with `--flush-logs`. This command’s snapshot is `START TRANSACTION WITH CONSISTENT SNAPSHOT`. `--print-defaults` must not show those lock or log options. Every `BASE TABLE` is `InnoDB`. Procedure, function, and event counts are 0. A bad status or a zero count discards `gzip_bytes`.

The manifest records relative name, inode, device, size, `mtime_ns`, `ctime_ns`, uid, gid, mode, and the SHA-256 of each extended-attribute value. A regular file with `st_nlink` other than 1 stops the campaign. Compare again immediately before the dump.

`<prefix>` is `YYYYMMDD_HHMMSS-qa.instacertify.internal` (40 bytes). Names: `<prefix>-database.sql.gz` (56), `<prefix>-site_config_backup.json` (64), `<prefix>-files.tar` (50), `<prefix>-private-files.tar` (58). `config_bytes` is `st_size` of `site_config.json`. The outer tar has no `--format`, `--xattrs`, `--acls`, `--selinux`, or blocking-factor flag.

On the CPython 3.12 `tarfile.py` read here, `GNU_FORMAT` `itn` accepts `int(n)` in `-256**(digits-1) .. 256**(digits-1) - 1`, and uses octal when `0 <= int(n) < 8**(digits-1)`. Size and mtime use 12 digits. uid and gid use 8. `mode` is masked with `0o7777`. File `mtime` is `st_mtime`. Directory members use `mtime` 0. A name longer than 100 encoded bytes gets a GNU long-name block. `close()` adds 1024 zero bytes and pads to a multiple of 10240. Stop if encoding is not `utf-8`, if a name contains NUL or newline, or if the UTF-8 length exceeds 8192.

- `blocks(n) = ((n + 511) // 512) * 512`
- `gnu_long = 512 + blocks(L + 1)` when `L > 100`, else `0`
- a file member is `gnu_long + 512 + blocks(size)`; a directory member is `gnu_long + 512`
- `tar_size(n)` is `n + 1024`, then rounded up to a multiple of 10240

`archive_bytes = outer_tar_bytes + 172 + 16 + 16 * ceil(outer_tar_bytes / 65536)`.

`snapshot_bytes = gzip_bytes + config_bytes + public_tar_bytes + private_tar_bytes`.

`headroom(R) = max(R // 4, 268435456)`.

Device ids of `/run`, `/opt/instacertify/frappe-bench`, and `/var/backups/instacertify` differ. `/run` is tmpfs. The backup mount is a persistent block device and not `tmpfs`, `ramfs`, or `devtmpfs`. The journal is on the bench device. Six `.tar.age` files occupy the mount: Test 1, Test 3 safety, Test 4 safety, F3, F4, and F5. Test 5 and F3–F5 recovery reuse an archive already published. A `.partial` occupies a slot while it is written.

- `mount_need = 6 * archive_bytes + headroom(6 * archive_bytes)`
- `run_need = snapshot_bytes + headroom(snapshot_bytes)`
- `bench_need = snapshot_bytes + headroom(snapshot_bytes)`

Require `df -B1` avail. Re-measure before each later archive. Write counts to `capacity.txt`, mode `0600`. Scripts run only in `state=open` after the guard lock client is gone and the manifest matches.

### Unit files

Add `After=` from `systemd-escape -p --suffix=mount --path` on every unit with `RequiresMountsFor=`. The restricted unit file is unchanged and is repeated here with the gate that now wants it.

`/etc/systemd/system/instacertify-window-secure.service`

```ini
[Unit]
Description=Instacertify maintenance-window secure
DefaultDependencies=no
RequiresMountsFor=/var/lib/instacertify/recovery /opt/instacertify/frappe-bench
After=systemd-journald.socket
After=nftables.service
After=firewalld.service
After=ufw.service
After=iptables.service
Before=instacertify-mariadb-restricted.service
Before=instacertify-mariadb-gate.service
Before=mariadb.service
Before=instacertify-window-finish.service
Before=supervisor.service
Before=ssh.service
Before=sshd.service
Before=cron.service
Before=crond.service
Before=atd.service
Before=systemd-user-sessions.service
Before=getty.target
OnFailure=instacertify-window-fail.service

[Service]
Type=oneshot
RemainAfterExit=yes
CapabilityBoundingSet=
AmbientCapabilities=
NoNewPrivileges=yes
ExecStart=/usr/local/sbin/instacertify-window-secure
TimeoutStartSec=120

[Install]
WantedBy=multi-user.target
```

`/etc/systemd/system/instacertify-mariadb-restricted.service`

```ini
[Unit]
Description=Instacertify MariaDB restricted recovery instance
DefaultDependencies=no
RequiresMountsFor=/var/lib/instacertify/recovery /opt/instacertify/frappe-bench
After=instacertify-window-secure.service
Requires=instacertify-window-secure.service
Before=instacertify-mariadb-gate.service
Before=mariadb.service
ConditionPathExists=/run/instacertify-recovery/start-restricted
ConditionPathExists=!/run/instacertify-recovery/guard.pid
OnFailure=instacertify-window-fail.service

[Service]
Type=oneshot
RemainAfterExit=yes
User=root
Group=root
CapabilityBoundingSet=CAP_SETUID CAP_SETGID CAP_NET_BIND_SERVICE
AmbientCapabilities=
NoNewPrivileges=yes
PrivateNetwork=yes
PrivateTmp=yes
ExecStart=/usr/local/sbin/instacertify-mariadb-restricted
ExecStopPost=/usr/local/sbin/instacertify-window-fail stop-post
Restart=no
KillMode=control-group
TimeoutStartSec=600

[Install]
WantedBy=multi-user.target
```

A zero exit does not run `ExecStopPost`. The process holds the datadir flock until `waitpid` returns and the cgroup is empty. It removes `restricted.pid` before it exits.

`/etc/systemd/system/instacertify-mariadb-gate.service`

```ini
[Unit]
Description=Instacertify MariaDB start gate
DefaultDependencies=no
RequiresMountsFor=/var/lib/instacertify/recovery /opt/instacertify/frappe-bench
After=instacertify-window-secure.service
Requires=instacertify-window-secure.service
Wants=instacertify-mariadb-restricted.service
After=instacertify-mariadb-restricted.service
Before=mariadb.service
OnFailure=instacertify-window-fail.service

[Service]
Type=oneshot
RemainAfterExit=yes
CapabilityBoundingSet=
AmbientCapabilities=
NoNewPrivileges=yes
ExecStart=/usr/local/sbin/instacertify-mariadb-gate
TimeoutStartSec=180

[Install]
WantedBy=multi-user.target
```

`/etc/systemd/system/instacertify-window-finish.service`

```ini
[Unit]
Description=Instacertify maintenance-window finish
DefaultDependencies=no
RequiresMountsFor=/var/lib/instacertify/recovery /opt/instacertify/frappe-bench
After=instacertify-mariadb-restricted.service
After=instacertify-mariadb-gate.service
After=mariadb.service
Requires=mariadb.service
ConditionPathExists=/run/instacertify-recovery/start-finish
OnFailure=instacertify-window-fail.service

[Service]
Type=oneshot
RemainAfterExit=yes
CapabilityBoundingSet=
AmbientCapabilities=
NoNewPrivileges=yes
ExecStart=/usr/local/sbin/instacertify-window-finish
TimeoutStartSec=600

[Install]
WantedBy=multi-user.target
```

`/etc/systemd/system/instacertify-window-fail.service`

```ini
[Unit]
Description=Instacertify maintenance-window fail closed
DefaultDependencies=no
RequiresMountsFor=/var/lib/instacertify/recovery /opt/instacertify/frappe-bench

[Service]
Type=oneshot
User=root
Group=root
CapabilityBoundingSet=
AmbientCapabilities=
NoNewPrivileges=yes
ExecStart=/usr/local/sbin/instacertify-window-fail on-failure
```

`/etc/systemd/system/mariadb.service.d/instacertify-window.conf`

```ini
[Unit]
After=instacertify-window-secure.service
Requires=instacertify-window-secure.service
After=instacertify-mariadb-restricted.service
After=instacertify-mariadb-gate.service
Requires=instacertify-mariadb-gate.service
Before=instacertify-window-finish.service
ConditionPathExists=/run/instacertify-recovery/mariadb-mode
OnFailure=instacertify-window-fail.service

[Service]
Type=notify
NotifyAccess=all
User=root
Group=root
CapabilityBoundingSet=CAP_SETUID CAP_SETGID CAP_NET_BIND_SERVICE
AmbientCapabilities=
NoNewPrivileges=yes
ExecStart=
ExecStart=/usr/local/sbin/instacertify-mariadb-guard
ExecStopPost=/usr/local/sbin/instacertify-window-fail stop-post
Restart=no
KillMode=control-group
TimeoutStartSec=120
TimeoutStopSec=120
SuccessExitStatus=
```

The vendor `ExecStart=`, `Type=`, `User=`, and `Group=` are journaled before this file exists. The guard execs that vendor command only for a `missing`, `installed`, or `released-verified` journal with permit content `normal\n`. After the campaign, remove the drop-in and `daemon-reload` without restarting a server that is already up.

`/etc/systemd/system/instacertify-nft-install.service`

```ini
[Unit]
Description=Instacertify nft table install
DefaultDependencies=no

[Service]
Type=oneshot
User=root
Group=root
CapabilityBoundingSet=CAP_NET_ADMIN
AmbientCapabilities=
NoNewPrivileges=yes
ExecStart=/usr/local/sbin/instacertify-nft-apply install
```

`/etc/systemd/system/instacertify-nft-delete.service`

```ini
[Unit]
Description=Instacertify nft table delete
DefaultDependencies=no

[Service]
Type=oneshot
User=root
Group=root
CapabilityBoundingSet=CAP_NET_ADMIN
AmbientCapabilities=
NoNewPrivileges=yes
ExecStart=/usr/local/sbin/instacertify-nft-apply delete
```

`/etc/systemd/system/instacertify-immutable-set.service`

```ini
[Unit]
Description=Instacertify immutable flag set
DefaultDependencies=no

[Service]
Type=oneshot
User=root
Group=root
CapabilityBoundingSet=CAP_LINUX_IMMUTABLE CAP_FOWNER
AmbientCapabilities=
NoNewPrivileges=yes
ExecStart=/usr/local/sbin/instacertify-immutable set
```

`/etc/systemd/system/instacertify-immutable-clear.service`

```ini
[Unit]
Description=Instacertify immutable flag clear
DefaultDependencies=no

[Service]
Type=oneshot
User=root
Group=root
CapabilityBoundingSet=CAP_LINUX_IMMUTABLE CAP_FOWNER
AmbientCapabilities=
NoNewPrivileges=yes
ExecStart=/usr/local/sbin/instacertify-immutable clear
```

`/etc/systemd/system/instacertify-socket-tighten.service`

```ini
[Unit]
Description=Instacertify MariaDB socket mode
DefaultDependencies=no

[Service]
Type=oneshot
User=root
Group=root
CapabilityBoundingSet=CAP_CHOWN CAP_FOWNER CAP_DAC_OVERRIDE CAP_DAC_READ_SEARCH
AmbientCapabilities=
NoNewPrivileges=yes
ExecStart=/usr/local/sbin/instacertify-socket-tighten
```

`/etc/systemd/system/instacertify-signal.service`

```ini
[Unit]
Description=Instacertify signal a MariaDB server pid
DefaultDependencies=no

[Service]
Type=oneshot
User=root
Group=root
CapabilityBoundingSet=CAP_KILL
AmbientCapabilities=
NoNewPrivileges=yes
ExecStart=/usr/local/sbin/instacertify-signal
```

None of the six helper units is installed into a boot target.

### What remains for the QA host

These cannot be established from the runbook:

- `systemctl show` of a condition skip is `Result=condition`, `ConditionResult=no`, and an empty `ExecMainStartTimestamp`, and a unit that has never been started in this boot shows `Result=success` with `inactive/dead` and an empty `ExecMainStartTimestamp`.
- A successful `RemainAfterExit=yes` oneshot shows `ActiveState=active`, `SubState=exited`, `Result=success`, `ExecMainCode=1`, and `ExecMainStatus=0`.
- `/run` is the tmpfs cleared on reboot, `/run/instacertify-recovery` is not a bind mount from persistent storage, and the journal’s `st_dev` is the bench device.
- The vendor unit’s `User=` and bounding set, and whether this `mysqld` clears all four capability sets after bind.
- That a running vendor MainPID is unchanged by `daemon-reload`.
- The socket owner after bind, `nft list`, and the connect probes.
- Datadir `fcntl` release after the restricted unit exits and after the handoff stop.
- `performance_schema.metadata_locks`, the dump general log, and a non-zero gzip count.
- `tarfile.py` and `tar --show-defaults` on this host.
- That this host’s scheduler reads `ON` or `OFF` before any change.
- Service parent pid is 1, and a root transient unit with an empty bounding set can still `systemctl start` the helper units.
- Each helper oneshot’s live `CapEff` equals its bounding set.
- Ownership of the bench files, and the snapshotted capability sets of pid 1, journald, and udevd.

No script was run, and PR #1 was not merged.

## Direct MariaDB start cannot skip restricted recovery

`systemctl start mariadb.service` adds `instacertify-mariadb-gate.service` because the drop-in has `Requires=` and `After=` on the gate. The gate unit now has `Wants=instacertify-mariadb-restricted.service` and `After=` on that same unit. `Wants=` puts the restricted unit in that transaction whether the request named MariaDB, the gate, or `multi-user.target`. `After=` holds the gate’s `ExecStart` until the restricted job finishes.

That job ends as one of three visible results. A condition miss, which is what an ordinary boot produces when `start-restricted` is absent, finishes as `Result=condition` and does not fail the gate. A completed crash recovery finishes as `active (exited)` and `Result=success`, and the gate still requires the datadir flock and an empty cgroup, no pid file, no datadir fd, and no `fcntl` lock before it writes `guarded`. A timeout, non-zero exit, or any other show state, including `inactive/dead` with `Result=success` and no exec timestamp, means the unit was not a successful recovery and was not a condition skip. The gate exits 1 and writes no permit. MariaDB’s `Requires=` on the gate then keeps `mariadb.service` from starting.

`Wants=` is the pull-in. The restricted unit remains `active` after a successful oneshot, so the gate does not `Requires=` it: an explicit stop of that exited unit must not drag MariaDB down with it. The startup refusal is the gate’s exit status, which MariaDB already requires.

## Released state after `/run` is cleared

`state=released` is a complete, fsynced line in the journal on the bench device, written only after `state=releasing`, the six `control=* result=restored` lines, `permit=normal`, and `guard-accepts-normal=verified`. Reboot deletes the permit file with the rest of tmpfs. On the next boot, secure is ordered before the gate and before MariaDB. It classifies the journal first. A `released-verified` file is the cue to create `/run/instacertify-recovery/mariadb-mode` with the bytes `normal\n`, using `O_EXCL`, `fsync`, and `rename` on the tmpfs directory. The same recreation runs for a missing journal and for a valid `installed` journal.

A torn tail, a bad owner or mode, a wrong device, an unknown line, a `released` line without the proof set, or a `recovery-failed` line that is not the sole final state produces no permit. `recovery-failed` also removes a planted permit and the gate exits 1, so MariaDB’s condition and its requirement on the gate both stay unsatisfied. A `handoff` journal that still has `result=applied` creates `start-restricted` and does not create `normal`. The tmpfs `fsync` covers a crash later in the same boot. It does not survive the next reboot; the journal does, and secure runs again.