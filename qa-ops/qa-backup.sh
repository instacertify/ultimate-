#!/bin/bash
set -euo pipefail
shopt -s inherit_errexit
umask 077
unset MYSQL_PWD MYSQL_HOME
set +o history
export LC_ALL=C
readonly QA_SCRIPT_CONTRACT=2026-12-13.2
readonly SITE=qa.instacertify.internal
readonly BENCH=/opt/instacertify/frappe-bench
readonly BACKUP_MOUNT=/var/backups/instacertify
readonly STATE_DIR=/var/lib/instacertify/recovery
readonly RUN_DIR=/run/instacertify
readonly MOUNT_CONF=/etc/instacertify/backup-mount.conf
readonly AGE_RECIPIENT=/etc/instacertify/backup-age.pub
readonly AGE_IDENTITY=/root/instacertify-backup-age.identity
readonly APP_DIR=$BENCH/apps/instacertify
readonly FRAPPE_DIR=$BENCH/apps/frappe
readonly ERPNEXT_DIR=$BENCH/apps/erpnext
readonly SITE_DIR=$BENCH/sites/$SITE
readonly SITE_BACKUPS=$SITE_DIR/private/backups
readonly SITE_CONFIG=$SITE_DIR/site_config.json
readonly PUBLIC_FILES=$SITE_DIR/public/files
readonly PRIVATE_FILES=$SITE_DIR/private/files
readonly MARIADB_CNF=/root/.my.cnf
readonly COMMON_CONFIG=$BENCH/sites/common_site_config.json
readonly OP_RECORD=$STATE_DIR/operation.record
readonly PLAINTEXT_LIST=$STATE_DIR/plaintext.list
readonly BEFORE_LIST=$STATE_DIR/backup-before.list
readonly ATTEMPT_RECORD=$STATE_DIR/backup-attempt.record
readonly HISTORY=$STATE_DIR/backup.history
readonly LOCK_FILE=$STATE_DIR/ops.lock
finished=0
work_started=0
recovering=0
AMBIGUOUS=0
PRINTED_AMBIGUOUS=0
declare -a NEW_BENCH_FILES=()
declare -A OP=()
BENCH_USER=
die() { printf '%s\n' "$1" >&2; exit 1; }
sync_file() { sync -f -- "$1" 2>/dev/null || sync; }
mtime_accepts() {
  python3 - "$1" "$2" <<'PY'
import sys
started, mtime = sys.argv[1:]
limit = 9223372036854775807
if not started.isdigit() or not mtime.isdigit() or len(started) > 19 or len(mtime) > 19:
    raise SystemExit(1)
s = int(started)
m = int(mtime)
if s > limit or m > limit or m < s or m > s + 172800:
    raise SystemExit(1)
raise SystemExit(0)
PY
}
note_ambiguous() {
  AMBIGUOUS=1
  if [[ "$PRINTED_AMBIGUOUS" -eq 0 ]]; then
    PRINTED_AMBIGUOUS=1
    printf '%s\n' "backup-partial-ambiguous" >&2
  fi
}
require_runtime() {
  local major minor tool
  major=${BASH_VERSINFO[0]}
  minor=${BASH_VERSINFO[1]}
  [[ "$major" -gt 4 || ( "$major" -eq 4 && "$minor" -ge 4 ) ]] || die "bash 4.4 or newer is required"
  [[ "$(id -u)" -eq 0 ]] || die "root is required"
  for tool in age git tar gzip sha256sum findmnt df du flock install python3 sudo stat awk date mktemp readlink find grep sort comm cp mv rm chmod chown touch basename dirname blkid mariadb mariadb-dump; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool is required"
  done
  [[ -x "$BENCH/env/bin/bench" && -d "$BENCH" && ! -L "$BENCH" ]] || die "bench directory is not usable"
  BENCH_USER=$(stat -c '%U' "$BENCH")
  [[ -n "$BENCH_USER" && "$BENCH_USER" != "root" ]] || die "bench directory must be owned by the bench user"
}
acquire_lock() {
  install -d -m 700 -o root -g root "$STATE_DIR"
  [[ ! -L "$STATE_DIR" && ! -L "$LOCK_FILE" ]] || die "state path must not be a symlink"
  if [[ "${QA_OPS_INHERITED_LOCK:-}" == "1" ]]; then
    : >&9 || die "inherited lock is not open"
    return 0
  fi
  exec 9>"$LOCK_FILE"
  flock -n 9 || die "another qa operation holds the lock"
}
record_get() {
  local file=$1 key=$2 line
  [[ -f "$file" && ! -L "$file" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" == "$key="* ]] || continue
    printf '%s' "${line#"$key="}"
    return 0
  done < "$file"
  return 1
}
atomic_record() {
  local dest=$1 tmp
  [[ ! -e "$dest" || ( -f "$dest" && ! -L "$dest" ) ]] || die "record path must not be a symlink"
  tmp=$(mktemp "$dest.tmp.XXXXXX")
  chmod 600 "$tmp"
  cat > "$tmp"
  sync_file "$tmp"
  mv -f "$tmp" "$dest"
  chmod 600 "$dest"
  chown root:root "$dest"
  sync_file "$dest"
}
conf_get() {
  local key=$1 line found=0 value
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" == "$key="* ]] || continue
    [[ "$found" -eq 0 ]] || return 1
    value=${line#"$key="}
    found=1
  done < "$MOUNT_CONF"
  [[ "$found" -eq 1 && -n "$value" && "$value" != *$'\n'* ]] || return 1
  printf '%s' "$value"
}
assert_mount() {
  local expected_uuid expected_source actual_uuid actual_source canon_actual canon_expected device_uuid mode avail need
  [[ -f "$MOUNT_CONF" && ! -L "$MOUNT_CONF" && "$(stat -c '%U' "$MOUNT_CONF")" == "root" ]] || die "backup mount approval is absent"
  case "$(stat -c '%a' "$MOUNT_CONF")" in *2|*3|*6|*7) die "backup mount approval must not be world-writable" ;; esac
  expected_uuid=$(conf_get UUID) || die "backup mount UUID is not approved"
  expected_source=$(conf_get SOURCE) || die "backup mount source is not approved"
  [[ "$expected_uuid" =~ ^[0-9A-Fa-f-]{8,64}$ ]] || die "backup mount UUID is not approved"
  [[ "$expected_source" == /* && "$expected_source" != *".."* ]] || die "backup mount source is not approved"
  [[ -d "$BACKUP_MOUNT" && ! -L "$BACKUP_MOUNT" ]] || die "backup mount is absent"
  findmnt -M "$BACKUP_MOUNT" >/dev/null || die "backup path is not a mountpoint"
  actual_uuid=$(findmnt -M "$BACKUP_MOUNT" -no UUID | awk 'NR==1 { print tolower($0) }')
  actual_source=$(findmnt -M "$BACKUP_MOUNT" -no SOURCE | awk 'NR==1 { print $0 }')
  [[ "$actual_uuid" == "$(printf '%s' "$expected_uuid" | tr '[:upper:]' '[:lower:]')" ]] || die "backup mount UUID does not match the approved disk"
  [[ -n "$actual_source" && "$actual_source" != *$'\n'* && "$actual_source" != *".."* ]] || die "backup mount source is not a block device"
  canon_actual=$(readlink -f -- "$actual_source") || die "backup mount source cannot be resolved"
  canon_expected=$(readlink -f -- "$expected_source") || die "approved backup source cannot be resolved"
  [[ "$canon_actual" == "$canon_expected" && -b "$canon_actual" ]] || die "backup mount source does not match the approved disk"
  device_uuid=$(blkid -o value -s UUID -- "$canon_actual" | tr '[:upper:]' '[:lower:]')
  [[ "$device_uuid" == "$actual_uuid" ]] || die "backup device UUID does not match the mounted filesystem"
  [[ "$(stat -c '%d' "$BACKUP_MOUNT")" != "$(stat -c '%d' "$BENCH")" ]] || die "backup mount must be a different filesystem from the bench"
  mode=$(stat -c '%a' "$BACKUP_MOUNT")
  case "$mode" in *2|*3|*6|*7) die "backup mount must not be world-writable" ;; esac
  [[ -w "$BACKUP_MOUNT" ]] || die "backup mount is not writable"
  avail=$(df -B1 --output=avail "$BACKUP_MOUNT" | awk 'NR==2 { print $1 }')
  need=$(du -sb "$SITE_DIR" | awk '{ print $1 }')
  [[ "$avail" =~ ^[0-9]+$ && "$need" =~ ^[0-9]+$ && "$avail" -gt "$need" ]] || die "backup mount does not have enough free space"
}
assert_run_tmpfs() {
  findmnt -T /run -no FSTYPE | awk 'NR==1 { exit ($1=="tmpfs" ? 0 : 1) }' || die "/run must be tmpfs"
  install -d -m 700 -o root -g root "$RUN_DIR"
  [[ ! -L "$RUN_DIR" ]] || die "/run/instacertify must not be a symlink"
}
assert_version_file() {
  python3 - "$1" "$2" <<'PY'
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
match = re.search(r'(?m)^__version__\s*=\s*[\'"]([^\'"]+)[\'"]', text)
raise SystemExit(0 if match and match.group(1) == sys.argv[2] else 1)
PY
}
assert_own_git() {
  local dir=$1 top dirty
  git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "$dir is not a git checkout"
  top=$(git -C "$dir" rev-parse --show-toplevel)
  [[ "$top" == "$dir" ]] || die "$dir must be its own git checkout"
  dirty=$(sudo -u "$BENCH_USER" -H git -C "$dir" status --porcelain)
  [[ -z "$dirty" ]] || die "$dir has uncommitted changes"
}
assert_architecture() {
  [[ -d "$SITE_DIR" && -f "$SITE_DIR/site_config.json" && ! -L "$SITE_DIR/site_config.json" ]] || die "qa site is absent"
  [[ -d "$SITE_BACKUPS" && ! -L "$SITE_BACKUPS" ]] || die "site backup directory is absent"
  assert_version_file "$FRAPPE_DIR/frappe/__init__.py" "16.63.0" || die "frappe version must stay 16.63.0"
  assert_version_file "$ERPNEXT_DIR/erpnext/__init__.py" "16.63.0" || die "erpnext version must stay 16.63.0"
  local bench_version
  bench_version=$(sudo -u "$BENCH_USER" -H --chdir="$BENCH" "$BENCH/env/bin/bench" --version 2>/dev/null | awk 'NR==1 { print $NF }')
  [[ "$bench_version" == "5.31.1" ]] || die "bench version must stay 5.31.1"
  assert_own_git "$APP_DIR"
  assert_own_git "$FRAPPE_DIR"
  assert_own_git "$ERPNEXT_DIR"
  python3 - "$COMMON_CONFIG" <<'PY' || die "redis layout must stay cache 13000, queue 11000, and socketio on the cache"
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    config = json.load(handle)
ok = config.get("redis_cache") == "redis://127.0.0.1:13000" and config.get("redis_queue") == "redis://127.0.0.1:11000" and config.get("redis_socketio") == "redis://127.0.0.1:13000"
raise SystemExit(0 if ok else 1)
PY
  assert_mount
  assert_run_tmpfs
  [[ -f "$AGE_RECIPIENT" && ! -L "$AGE_RECIPIENT" && "$(stat -c '%U' "$AGE_RECIPIENT")" == "root" ]] || die "age recipient is absent"
  case "$(stat -c '%a' "$AGE_RECIPIENT")" in *2|*3|*6|*7) die "age recipient must not be world-writable" ;; esac
  grep -Eq '^age1[0-9a-z]+$' "$AGE_RECIPIENT" || die "age recipient does not contain an age public key"
  [[ -f "$AGE_IDENTITY" && ! -L "$AGE_IDENTITY" && "$(stat -c '%U' "$AGE_IDENTITY")" == "root" ]] || die "age identity is absent"
  case "$(stat -c '%a' "$AGE_IDENTITY")" in 400|600) ;; *) die "age identity mode must be 400 or 600" ;; esac
}
load_op() {
  local line key required
  local -A seen=()
  OP=()
  [[ -f "$OP_RECORD" && ! -L "$OP_RECORD" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" == *=* ]] || return 1
    key=${line%%=*}
    case "$key" in
      operation|status|phase|site|from_commit|to_commit|safety_backup|restore_backup|code_changed|database_changed|hold_maintenance|maintenance|config_sha256|db_fingerprint|public_files_sha256|private_files_sha256) ;;
      *) return 1 ;;
    esac
    [[ -z "${seen[$key]:-}" ]] || return 1
    seen[$key]=1
    OP[$key]=${line#*=}
  done < "$OP_RECORD"
  for required in operation status phase site from_commit to_commit safety_backup restore_backup code_changed database_changed hold_maintenance maintenance config_sha256 db_fingerprint public_files_sha256 private_files_sha256; do
    [[ -n "${seen[$required]:-}" ]] || return 1
  done
  [[ "${OP[site]}" == "$SITE" ]] || return 1
  [[ "${OP[code_changed]}" =~ ^[01]$ && "${OP[database_changed]}" =~ ^[01]$ && "${OP[hold_maintenance]}" =~ ^[01]$ && "${OP[maintenance]}" =~ ^[01]$ ]] || return 1
}
refuse_blocked_state() {
  [[ ! -s "$PLAINTEXT_LIST" ]] || die "plaintext recovery list still has entries"
  if [[ -f "$ATTEMPT_RECORD" ]]; then
    local status
    status=$(record_get "$ATTEMPT_RECORD" status || true)
    [[ -z "$status" ]] || die "backup-partial-present"
  fi
  if [[ -f "$OP_RECORD" ]]; then
    load_op || die "operation record is unreadable"
    case "${OP[status]}" in
      complete|rolled-back|recovered) ;;
      *) die "an unfinished site operation is recorded" ;;
    esac
    [[ "${OP[code_changed]}" == "0" && "${OP[database_changed]}" == "0" && "${OP[maintenance]}" == "0" && "${OP[hold_maintenance]}" == "0" ]] || die "site recovery flags are still set"
  fi
}
git_head() { sudo -u "$BENCH_USER" -H git -C "$1" rev-parse HEAD; }
add_plaintext() {
  local path=$1 tmp
  [[ "$path" == "$RUN_DIR"/* || "$path" == "$SITE_BACKUPS"/* || "$path" == "$BACKUP_MOUNT"/*.tar.age.partial ]] || return 1
  [[ "$path" != *".."* && "$path" != *$'\n'* && "$path" != "$RUN_DIR" && "$path" != "$RUN_DIR/" ]] || return 1
  [[ ! -e "$PLAINTEXT_LIST" || ( -f "$PLAINTEXT_LIST" && ! -L "$PLAINTEXT_LIST" ) ]] || return 1
  touch "$PLAINTEXT_LIST"
  chmod 600 "$PLAINTEXT_LIST"
  if grep -Fxq -- "$path" "$PLAINTEXT_LIST"; then return 0; fi
  tmp=$(mktemp "$PLAINTEXT_LIST.tmp.XXXXXX")
  chmod 600 "$tmp"
  cat "$PLAINTEXT_LIST" > "$tmp"
  printf '%s\n' "$path" >> "$tmp"
  sync_file "$tmp"
  mv -f "$tmp" "$PLAINTEXT_LIST"
  chmod 600 "$PLAINTEXT_LIST"
  chown root:root "$PLAINTEXT_LIST"
  sync_file "$PLAINTEXT_LIST"
}
drop_plaintext() {
  local path=$1 tmp
  [[ -f "$PLAINTEXT_LIST" && ! -L "$PLAINTEXT_LIST" ]] || return 0
  tmp=$(mktemp "$PLAINTEXT_LIST.tmp.XXXXXX")
  chmod 600 "$tmp"
  grep -Fxv -- "$path" "$PLAINTEXT_LIST" > "$tmp" || true
  sync_file "$tmp"
  mv -f "$tmp" "$PLAINTEXT_LIST"
  chmod 600 "$PLAINTEXT_LIST"
  chown root:root "$PLAINTEXT_LIST"
  sync_file "$PLAINTEXT_LIST"
}
validate_bench_candidate() {
  local path=$1 base owner nlink ftype mode mtime started
  [[ -f "$path" && ! -L "$path" && -f "$ATTEMPT_RECORD" && -f "$BEFORE_LIST" && ! -L "$BEFORE_LIST" ]] || return 1
  base=$(basename "$path")
  [[ "$(dirname "$path")" == "$SITE_BACKUPS" && "$path" == "$SITE_BACKUPS/$base" ]] || return 1
  [[ "$base" != *".."* && "$base" != *$'\n'* ]] || return 1
  if grep -Fxq -- "$base" "$BEFORE_LIST"; then return 1; fi
  [[ "$base" =~ ^[0-9]{8}_[0-9]{6}-qa\.instacertify\.internal-(database\.sql\.gz|site_config_backup\.json|files\.tar|private-files\.tar)$ ]] || return 1
  owner=$(stat -c '%U' "$path")
  nlink=$(stat -c '%h' "$path")
  ftype=$(stat -c '%F' "$path")
  mode=$(stat -c '%a' "$path")
  mtime=$(stat -c '%Y' "$path")
  [[ "$owner" == "$BENCH_USER" && "$nlink" == "1" && "$ftype" == "regular file" ]] || return 1
  case "$mode" in *2|*3|*6|*7) return 1 ;; esac
  started=$(record_get "$ATTEMPT_RECORD" started_epoch) || return 1
  mtime_accepts "$started" "$mtime" || return 1
}
validate_partial_candidate() {
  local path=$1 started mtime recorded
  recorded=$(record_get "$ATTEMPT_RECORD" age_partial) || return 1
  [[ "$path" == "$recorded" && "$path" == "$BACKUP_MOUNT"/*.tar.age.partial ]] || return 1
  [[ -f "$path" && ! -L "$path" ]] || return 1
  [[ "$(dirname "$path")" == "$BACKUP_MOUNT" ]] || return 1
  [[ "$(basename "$path")" =~ ^[0-9]{8}T[0-9]{6}Z\.tar\.age\.partial$ ]] || return 1
  [[ "$(stat -c '%F' "$path")" == "regular file" && "$(stat -c '%h' "$path")" == "1" && "$(stat -c '%U' "$path")" == "root" ]] || return 1
  case "$(stat -c '%a' "$path")" in *2|*3|*6|*7) return 1 ;; esac
  mtime=$(stat -c '%Y' "$path")
  started=$(record_get "$ATTEMPT_RECORD" started_epoch) || return 1
  mtime_accepts "$started" "$mtime" || return 1
}
assert_deletable() {
  local path=$1 canon
  [[ -n "$path" && "$path" != *".."* && "$path" != *$'\n'* && ! -L "$path" ]] || return 1
  [[ -e "$path" ]] || return 0
  canon=$(readlink -f -- "$path") || return 1
  [[ "$canon" == "$path" ]] || return 1
  if [[ "$canon" == "$RUN_DIR"/* ]]; then
    [[ "$canon" != "$RUN_DIR" && "$canon" != "$RUN_DIR/" ]] || return 1
    [[ "$(stat -c '%U' "$canon")" == "root" ]] || return 1
    case "$(stat -c '%a' "$canon")" in *2|*3|*6|*7) return 1 ;; esac
    return 0
  fi
  if [[ "$canon" == *.tar.age.partial ]]; then
    validate_partial_candidate "$canon"
    return
  fi
  if [[ "$canon" == "$SITE_BACKUPS"/* ]]; then
    validate_bench_candidate "$canon"
    return
  fi
  return 1
}
remove_listed_path() {
  local path=$1 canon
  if [[ -L "$path" ]]; then return 1; fi
  if [[ ! -e "$path" ]]; then return 0; fi
  assert_deletable "$path" || return 1
  canon=$(readlink -f -- "$path") || return 1
  if [[ -d "$canon" ]]; then rm -rf -- "$canon" || return 1
  else rm -f -- "$canon" || return 1
  fi
  [[ ! -e "$canon" && ! -L "$canon" ]]
}
cleanup_plaintext() {
  local path remaining=0
  [[ -f "$PLAINTEXT_LIST" ]] || return 0
  [[ ! -L "$PLAINTEXT_LIST" ]] || return 1
  while IFS= read -r path || [[ -n "$path" ]]; do
    [[ -n "$path" ]] || continue
    if [[ -L "$path" ]]; then remaining=1; continue; fi
    if [[ ! -e "$path" ]]; then
      drop_plaintext "$path" || remaining=1
      continue
    fi
    if ! assert_deletable "$path"; then remaining=1; continue; fi
    if ! remove_listed_path "$path"; then remaining=1; continue; fi
    drop_plaintext "$path" || remaining=1
  done < "$PLAINTEXT_LIST"
  [[ "$remaining" -eq 0 && ! -s "$PLAINTEXT_LIST" ]] || return 1
  rm -f -- "$PLAINTEXT_LIST" || return 1
}
capture_find_names() {
  local outfile=$1 err rc
  err=$(mktemp "$STATE_DIR/find.err.XXXXXX")
  chmod 600 "$err"
  : > "$outfile"
  set +e
  find "$SITE_BACKUPS" -maxdepth 1 -mindepth 1 -printf '%f\0' >"$outfile" 2>"$err"
  rc=$?
  set -e
  if [[ "$rc" -ne 0 || -s "$err" ]]; then
    rm -f -- "$err"
    : > "$outfile"
    return 1
  fi
  rm -f -- "$err"
  return 0
}
scan_new_bench_files() {
  local base path partial names
  AMBIGUOUS=0
  NEW_BENCH_FILES=()
  [[ -f "$ATTEMPT_RECORD" && ! -L "$ATTEMPT_RECORD" ]] || return 0
  [[ -f "$BEFORE_LIST" && ! -L "$BEFORE_LIST" ]] || { note_ambiguous; return 2; }
  names=$(mktemp "$STATE_DIR/find.names.XXXXXX")
  chmod 600 "$names"
  if ! capture_find_names "$names"; then
    rm -f -- "$names"
    note_ambiguous
    NEW_BENCH_FILES=()
    return 2
  fi
  while IFS= read -r -d '' base || [[ -n "$base" ]]; do
    [[ -n "$base" ]] || continue
    if [[ "$base" == *$'\n'* || "$base" == *".."* || "$base" == */* ]]; then
      note_ambiguous
      continue
    fi
    path=$SITE_BACKUPS/$base
    if grep -Fxq -- "$base" "$BEFORE_LIST"; then continue; fi
    if [[ -L "$path" ]] || ! validate_bench_candidate "$path"; then
      note_ambiguous
      continue
    fi
    NEW_BENCH_FILES+=("$path")
  done < "$names"
  rm -f -- "$names"
  partial=$(record_get "$ATTEMPT_RECORD" age_partial || true)
  if [[ -n "$partial" && ( -e "$partial" || -L "$partial" ) ]]; then
    if ! validate_partial_candidate "$partial"; then note_ambiguous; fi
  fi
  if [[ "$AMBIGUOUS" -ne 0 ]]; then
    NEW_BENCH_FILES=()
    return 2
  fi
}
recover_unlisted_bench_archives() {
  local path partial scan_rc=0
  scan_new_bench_files || scan_rc=$?
  if [[ "$scan_rc" -ne 0 || "$AMBIGUOUS" -eq 1 ]]; then
    note_ambiguous
    return 2
  fi
  for path in "${NEW_BENCH_FILES[@]+"${NEW_BENCH_FILES[@]}"}"; do
    add_plaintext "$path" || return 1
    remove_listed_path "$path" || return 1
    drop_plaintext "$path" || return 1
  done
  partial=$(record_get "$ATTEMPT_RECORD" age_partial || true)
  if [[ -n "$partial" && -e "$partial" ]]; then
    add_plaintext "$partial" || return 1
    remove_listed_path "$partial" || return 1
    drop_plaintext "$partial" || return 1
  fi
}
validate_backup_record() {
  python3 - "$1" "$BACKUP_MOUNT" "$SITE" <<'PY'
import re, sys
path, mount, site = sys.argv[1:]
keys = ["status","site","created_utc","age_file","age_partial","age_published","age_sha256","snapshot_prefix","instacertify_commit","frappe_commit","erpnext_commit","frappe_version","erpnext_version","bench_version"]
data = {}
for raw in open(path, encoding="utf-8"):
    line = raw.rstrip("\n")
    if "=" not in line:
        raise SystemExit(1)
    key, value = line.split("=", 1)
    if key in data:
        raise SystemExit(1)
    data[key] = value
if list(data) != keys or any(value == "" for value in data.values()):
    raise SystemExit(1)
if data["status"] != "complete" or data["age_published"] != "1" or data["site"] != site:
    raise SystemExit(1)
if data["frappe_version"] != "16.63.0" or data["erpnext_version"] != "16.63.0" or data["bench_version"] != "5.31.1":
    raise SystemExit(1)
if not re.fullmatch(r"[0-9]{8}T[0-9]{6}Z", data["created_utc"]):
    raise SystemExit(1)
if not re.fullmatch(r"[0-9a-f]{64}", data["age_sha256"]):
    raise SystemExit(1)
if not re.fullmatch(r"[0-9]{8}_[0-9]{6}-qa\.instacertify\.internal", data["snapshot_prefix"]):
    raise SystemExit(1)
hexsha = re.compile(r"[0-9a-f]{40}|[0-9a-f]{64}")
for key in ("instacertify_commit", "frappe_commit", "erpnext_commit"):
    if not hexsha.fullmatch(data[key]):
        raise SystemExit(1)
root = mount.rstrip("/")
if data["age_file"] != root + "/" + data["created_utc"] + ".tar.age":
    raise SystemExit(1)
if data["age_partial"] != root + "/" + data["created_utc"] + ".tar.age.partial":
    raise SystemExit(1)
if ".." in data["age_file"] or ".." in data["age_partial"]:
    raise SystemExit(1)
raise SystemExit(0)
PY
}
save_before_list() {
  local tmp names name list
  names=$(mktemp "$STATE_DIR/find.names.XXXXXX")
  chmod 600 "$names"
  if ! capture_find_names "$names"; then
    rm -f -- "$names"
    die "site backup scan failed"
  fi
  tmp=$(mktemp "$BEFORE_LIST.tmp.XXXXXX")
  chmod 600 "$tmp"
  list=$(mktemp "$STATE_DIR/find.list.XXXXXX")
  chmod 600 "$list"
  while IFS= read -r -d '' name || [[ -n "$name" ]]; do
    [[ -n "$name" ]] || continue
    if [[ "$name" == *$'\n'* || "$name" == *".."* || "$name" == */* ]]; then
      rm -f -- "$tmp" "$names" "$list"
      die "site backup name is unsafe"
    fi
    printf '%s\n' "$name" >> "$list"
  done < "$names"
  sort "$list" > "$tmp"
  rm -f -- "$names" "$list"
  sync_file "$tmp"
  mv -f "$tmp" "$BEFORE_LIST"
  chmod 600 "$BEFORE_LIST"
  chown root:root "$BEFORE_LIST"
  sync_file "$BEFORE_LIST"
}
write_attempt() {
  atomic_record "$ATTEMPT_RECORD" <<EOF
status=$1
record_path=$2
age_file=$3
age_partial=$4
age_published=$5
age_sha256=$6
snapshot_prefix=$7
started_utc=$8
started_epoch=$9
EOF
}
append_backup_history() {
  local line=$1
  [[ ! -e "$HISTORY" || ( -f "$HISTORY" && ! -L "$HISTORY" ) ]] || return 1
  touch "$HISTORY"
  chmod 600 "$HISTORY"
  if grep -Fqx -- "$line" "$HISTORY"; then return 0; fi
  printf '%s\n' "$line" >> "$HISTORY"
  sync_file "$HISTORY"
}
finalize_attempt() {
  local status age sha record prefix commit line
  [[ -f "$ATTEMPT_RECORD" ]] || return 0
  [[ -s "$PLAINTEXT_LIST" ]] && return 1
  status=$(record_get "$ATTEMPT_RECORD" status || true)
  age=$(record_get "$ATTEMPT_RECORD" age_file || true)
  sha=$(record_get "$ATTEMPT_RECORD" age_sha256 || true)
  record=$(record_get "$ATTEMPT_RECORD" record_path || true)
  if [[ -n "$age" && -f "$age" && ! -L "$age" && "$sha" =~ ^[0-9a-f]{64}$ && -f "$record" ]]; then
    [[ "$(sha256sum -- "$age" | awk '{ print $1 }')" == "$sha" ]] || return 1
    [[ ! -e "$(record_get "$ATTEMPT_RECORD" age_partial || true)" ]] || return 1
    awk 'BEGIN { FS = OFS = "=" } $1=="status" { print "status=complete"; next } $1=="age_published" { print "age_published=1"; next } { print }' "$record" | atomic_record "$record"
    validate_backup_record "$record" || return 1
    commit=$(record_get "$record" instacertify_commit)
    line="$(record_get "$record" created_utc) $age $sha $commit"
    append_backup_history "$line" || return 1
    rm -f -- "$ATTEMPT_RECORD" "$BEFORE_LIST"
    return 0
  fi
  if [[ "$status" == "in-progress" && ! -e "$age" ]]; then
    rm -f -- "$ATTEMPT_RECORD" "$BEFORE_LIST"
    return 0
  fi
  return 1
}
cleanup_partial() {
  local scan_rc=0
  [[ "$recovering" -eq 0 ]] || return 1
  recovering=1
  recover_unlisted_bench_archives || scan_rc=$?
  if [[ "$scan_rc" -ne 0 || "$AMBIGUOUS" -eq 1 ]]; then
    recovering=0
    return 1
  fi
  cleanup_plaintext || { recovering=0; return 1; }
  finalize_attempt || { recovering=0; return 1; }
  recovering=0
}
on_exit() {
  local status=$1
  trap - EXIT
  if [[ "$finished" -eq 1 && "$status" -eq 0 ]]; then exit 0; fi
  if [[ "$work_started" -ne 1 ]]; then exit "$status"; fi
  if cleanup_partial; then printf '%s\n' "backup-failed" >&2
  else printf '%s\n' "cleanup-failed" >&2
  fi
  exit 1
}
# Credential flow for the database dump:
# mariadb-dump reads its password only from /root/.my.cnf.
# --defaults-file is the first argument. No --password, MYSQL_PWD, or MYSQL_HOME is used.
# The password is not written to the command line, the environment, a log, or shell history.
# site_config_backup.json is part of the backup format and still contains db_password.
# That copy is mode 600, owned by the bench user, and deleted after the age archive is published.
# Dump flags follow Frappe v16.63.0 take_dump: --single-transaction --quick --lock-tables=false.
# Procedures, functions, and events are not in that dump.
# The snapshot is refused when any of those objects exist, so it is not marked usable
# when the database fingerprint includes an object this dump cannot restore.
# Triggers stay at the client default and are included.
assert_dump_covers_database() {
  local db=$1 routines events
  [[ "$db" =~ ^[A-Za-z_][A-Za-z0-9_]{0,63}$ ]] || return 1
  routines=$(mariadb --defaults-file="$MARIADB_CNF" --batch --skip-column-names --default-character-set=utf8mb4 --execute="SELECT COUNT(*) FROM information_schema.routines WHERE routine_schema='${db}' AND routine_type IN ('PROCEDURE','FUNCTION')") || return 1
  events=$(mariadb --defaults-file="$MARIADB_CNF" --batch --skip-column-names --default-character-set=utf8mb4 --execute="SELECT COUNT(*) FROM information_schema.events WHERE event_schema='${db}'") || return 1
  [[ "$routines" == "0" && "$events" == "0" ]]
}
write_site_snapshot() {
  local db prefix work err dump_rc gzip_rc
  local -a pipeline_status=()
  local dbfile conffile pubfile privfile
  [[ -f "$MARIADB_CNF" && ! -L "$MARIADB_CNF" && "$(stat -c '%U' "$MARIADB_CNF")" == "root" ]] || die "mariadb client config is absent"
  case "$(stat -c '%a' "$MARIADB_CNF")" in
    400|600) ;;
    *) die "mariadb client config mode must be 400 or 600" ;;
  esac
  [[ -f "$SITE_CONFIG" && ! -L "$SITE_CONFIG" && -d "$PUBLIC_FILES" && ! -L "$PUBLIC_FILES" && -d "$PRIVATE_FILES" && ! -L "$PRIVATE_FILES" ]] || die "qa site files are absent"
  db=$(python3 - "$SITE_CONFIG" <<'PY'
import json, re, sys
name = json.load(open(sys.argv[1], encoding="utf-8")).get("db_name")
if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]{0,63}", name):
    raise SystemExit(1)
sys.stdout.write(name)
PY
) || die "site database name is invalid"
  assert_dump_covers_database "$db" || die "procedures, functions, or events cannot be restored"
  prefix=$(date -u +%Y%m%d_%H%M%S)-$SITE
  [[ "$prefix" =~ ^[0-9]{8}_[0-9]{6}-qa\.instacertify\.internal$ ]] || die "snapshot prefix is invalid"
  dbfile=$SITE_BACKUPS/$prefix-database.sql.gz
  conffile=$SITE_BACKUPS/$prefix-site_config_backup.json
  pubfile=$SITE_BACKUPS/$prefix-files.tar
  privfile=$SITE_BACKUPS/$prefix-private-files.tar
  [[ ! -e "$dbfile" && ! -e "$conffile" && ! -e "$pubfile" && ! -e "$privfile" ]] || die "snapshot name already exists"
  work=$RUN_DIR/snapshot-$prefix
  [[ ! -e "$work" && "$work" == "$RUN_DIR"/* && "$work" != "$RUN_DIR" ]] || die "snapshot work directory already exists"
  add_plaintext "$work" || die "could not record the snapshot work directory"
  install -d -m 700 "$work" || die "could not create the snapshot work directory"
  err=$work/dump.err
  : > "$err"
  chmod 600 "$err"
  set +e
  mariadb-dump --defaults-file="$MARIADB_CNF" --single-transaction --quick --lock-tables=false --default-character-set=utf8mb4 --skip-comments "$db" 2>"$err" | gzip -c > "$work/database.sql.gz"
  pipeline_status=("${PIPESTATUS[@]}")
  set -e
  if [[ "${#pipeline_status[@]}" -ne 2 ]]; then
    die "database snapshot failed"
  fi
  dump_rc=${pipeline_status[0]}
  gzip_rc=${pipeline_status[1]}
  if [[ "$dump_rc" -ne 0 || "$gzip_rc" -ne 0 ]]; then
    die "database snapshot failed"
  fi
  rm -f -- "$err"
  cp -- "$SITE_CONFIG" "$work/site_config_backup.json" || die "could not copy site config"
  chmod 600 "$work/site_config_backup.json" "$work/database.sql.gz"
  python3 - "$PUBLIC_FILES" "$PRIVATE_FILES" "$work/files.tar" "$work/private-files.tar" <<'PY' || die "could not archive site files"
import os, sys, tarfile
public_root, private_root, public_tar, private_tar = sys.argv[1:]
def pack(root, dest, prefix):
    if os.path.islink(root) or not os.path.isdir(root):
        raise SystemExit(1)
    with tarfile.open(dest, "w", format=tarfile.GNU_FORMAT) as archive:
        pending = [(root, prefix)]
        while pending:
            path, arc = pending.pop()
            if os.path.islink(path):
                raise SystemExit(1)
            if os.path.isdir(path):
                info = tarfile.TarInfo(arc)
                info.type = tarfile.DIRTYPE
                info.mode = 0o755
                info.mtime = 0
                archive.addfile(info)
                try:
                    names = sorted(os.listdir(path))
                except OSError:
                    raise SystemExit(1)
                for name in names:
                    if name in ("", ".", "..") or "/" in name or "\\" in name:
                        raise SystemExit(1)
                    pending.append((os.path.join(path, name), arc + "/" + name))
                continue
            if not os.path.isfile(path) or os.stat(path).st_nlink != 1:
                raise SystemExit(1)
            archive.add(path, arcname=arc, recursive=False)
pack(public_root, public_tar, "public/files")
pack(private_root, private_tar, "private/files")
PY
  chmod 600 "$work/files.tar" "$work/private-files.tar"
  install -o "$BENCH_USER" -m 600 "$work/database.sql.gz" "$dbfile" || die "could not publish the database snapshot"
  install -o "$BENCH_USER" -m 600 "$work/site_config_backup.json" "$conffile" || die "could not publish the site config snapshot"
  install -o "$BENCH_USER" -m 600 "$work/files.tar" "$pubfile" || die "could not publish the public file snapshot"
  install -o "$BENCH_USER" -m 600 "$work/private-files.tar" "$privfile" || die "could not publish the private file snapshot"
  rm -rf -- "$work" || die "could not remove the snapshot work directory"
  drop_plaintext "$work" || die "could not drop the snapshot work directory"
}
create_backup() {
  local stamp epoch record partial final path base prefix db_count db sha commit suffix
  stamp=$(date -u +%Y%m%dT%H%M%SZ)
  epoch=$(date +%s)
  record=$BACKUP_MOUNT/$stamp.record
  partial=$BACKUP_MOUNT/$stamp.tar.age.partial
  final=$BACKUP_MOUNT/$stamp.tar.age
  [[ ! -e "$record" && ! -e "$partial" && ! -e "$final" ]] || die "backup name already exists"
  if [[ -f "$BEFORE_LIST" && ! -f "$ATTEMPT_RECORD" && ! -s "$PLAINTEXT_LIST" && ! -L "$BEFORE_LIST" ]]; then
    rm -f -- "$BEFORE_LIST"
  fi
  [[ ! -f "$ATTEMPT_RECORD" && ! -s "$PLAINTEXT_LIST" ]] || die "backup-partial-present"
  save_before_list
  write_attempt "in-progress" "$record" "$final" "$partial" "0" "" "" "$stamp" "$epoch"
  work_started=1
  write_site_snapshot
  scan_rc=0
  scan_new_bench_files || scan_rc=$?
  if [[ "$scan_rc" -ne 0 || "$AMBIGUOUS" -eq 1 ]]; then exit 1; fi
  for path in "${NEW_BENCH_FILES[@]+"${NEW_BENCH_FILES[@]}"}"; do
    add_plaintext "$path" || die "could not record a new backup file"
  done
  [[ "${#NEW_BENCH_FILES[@]}" -eq 4 ]] || die "site snapshot is incomplete"
  db_count=0
  prefix=
  db=
  for path in "${NEW_BENCH_FILES[@]}"; do
    base=$(basename "$path")
    if [[ "$base" == *-database.sql.gz ]]; then
      db=$path
      db_count=$((db_count + 1))
      prefix=${base%-database.sql.gz}
    fi
  done
  [[ "$db_count" -eq 1 && "$prefix" =~ ^[0-9]{8}_[0-9]{6}-qa\.instacertify\.internal$ ]] || die "site snapshot is incomplete"
  for suffix in database.sql.gz site_config_backup.json files.tar private-files.tar; do
    [[ -f "$SITE_BACKUPS/$prefix-$suffix" ]] || die "site snapshot is incomplete"
  done
  gzip -t -- "$db"
  python3 - "$SITE_BACKUPS/$prefix-files.tar" "$SITE_BACKUPS/$prefix-private-files.tar" "$SITE_BACKUPS/$prefix-site_config_backup.json" <<'PY'
import json, os, posixpath, sys, tarfile
def check_tar(path):
    with tarfile.open(path, "r:") as handle:
        for member in handle.getmembers():
            name = member.name
            if name.startswith("/") or "\\" in name or any(part in ("..", "") for part in posixpath.normpath(name).split("/")):
                raise SystemExit(1)
            if member.issym() or member.islnk() or member.ischr() or member.isblk() or member.isfifo():
                raise SystemExit(1)
            if member.isfile():
                source = handle.extractfile(member)
                if source is None:
                    raise SystemExit(1)
                while source.read(1024 * 1024):
                    pass
            elif not member.isdir():
                raise SystemExit(1)
check_tar(sys.argv[1])
check_tar(sys.argv[2])
value = json.load(open(sys.argv[3], encoding="utf-8"))
raise SystemExit(0 if isinstance(value, dict) else 1)
PY
  add_plaintext "$partial" || die "could not record the age partial"
  tar -C "$SITE_BACKUPS" -cf - \
    "$prefix-database.sql.gz" \
    "$prefix-site_config_backup.json" \
    "$prefix-files.tar" \
    "$prefix-private-files.tar" \
    | age -R "$AGE_RECIPIENT" -o "$partial"
  sha=$(sha256sum -- "$partial" | awk '{ print $1 }')
  [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || die "age archive hash was not produced"
  commit=$(git_head "$APP_DIR")
  atomic_record "$record" <<EOF
status=encrypted
site=$SITE
created_utc=$stamp
age_file=$final
age_partial=$partial
age_published=0
age_sha256=$sha
snapshot_prefix=$prefix
instacertify_commit=$commit
frappe_commit=$(git_head "$FRAPPE_DIR")
erpnext_commit=$(git_head "$ERPNEXT_DIR")
frappe_version=16.63.0
erpnext_version=16.63.0
bench_version=5.31.1
EOF
  write_attempt "encrypted" "$record" "$final" "$partial" "0" "$sha" "$prefix" "$stamp" "$epoch"
  mv -n -- "$partial" "$final"
  [[ -f "$final" && ! -e "$partial" ]] || die "age archive was not published"
  sync_file "$final"
  [[ "$(sha256sum -- "$final" | awk '{ print $1 }')" == "$sha" ]] || die "published age archive hash changed"
  awk 'BEGIN { FS = OFS = "=" } $1=="age_published" { print "age_published=1"; next } { print }' "$record" | atomic_record "$record"
  drop_plaintext "$partial" || true
  write_attempt "encrypted" "$record" "$final" "$partial" "1" "$sha" "$prefix" "$stamp" "$epoch"
  cleanup_plaintext || die "plaintext cleanup is incomplete"
  scan_rc=0
  scan_new_bench_files || scan_rc=$?
  [[ "$scan_rc" -eq 0 && "$AMBIGUOUS" -eq 0 && "${#NEW_BENCH_FILES[@]}" -eq 0 ]] || die "plaintext cleanup is incomplete"
  awk 'BEGIN { FS = OFS = "=" } $1=="status" { print "status=complete"; next } { print }' "$record" | atomic_record "$record"
  validate_backup_record "$record" || die "backup record was rejected"
  append_backup_history "$stamp $final $sha $commit" || die "backup history was not recorded"
  rm -f -- "$ATTEMPT_RECORD" "$BEFORE_LIST"
  printf 'backup-ok %s\n' "$record"
  finished=1
}
recover_partial() {
  [[ -f "$ATTEMPT_RECORD" || -s "$PLAINTEXT_LIST" || -f "$BEFORE_LIST" ]] || die "backup-partial-absent"
  work_started=1
  if cleanup_partial; then
    finished=1
    printf '%s\n' "backup-partial-recovered" >&2
    exit 0
  fi
  printf '%s\n' "backup-partial-retained" >&2
  exit 1
}
main() {
  trap 'on_exit $?' EXIT
  require_runtime
  acquire_lock
  assert_architecture
  case "${1:-}" in
    "")
      if [[ "${QA_OPS_INHERITED_LOCK:-}" != "1" ]]; then
        refuse_blocked_state
      else
        [[ ! -s "$PLAINTEXT_LIST" && ! -f "$ATTEMPT_RECORD" ]] || die "backup-partial-present"
        if [[ -f "$OP_RECORD" ]]; then load_op || die "operation record is unreadable"; fi
      fi
      create_backup
      ;;
    --recover-partial)
      recover_partial
      ;;
    *)
      die "usage: qa-backup.sh [--recover-partial]"
      ;;
  esac
}
main "$@"
