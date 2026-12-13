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
readonly MARIADB_CNF=/root/.my.cnf
readonly APP_DIR=$BENCH/apps/instacertify
readonly FRAPPE_DIR=$BENCH/apps/frappe
readonly ERPNEXT_DIR=$BENCH/apps/erpnext
readonly SITE_DIR=$BENCH/sites/$SITE
readonly SITE_CONFIG=$SITE_DIR/site_config.json
readonly PUBLIC_FILES=$SITE_DIR/public/files
readonly PRIVATE_FILES=$SITE_DIR/private/files
readonly SITE_BACKUPS=$SITE_DIR/private/backups
readonly COMMON_CONFIG=$BENCH/sites/common_site_config.json
readonly SUPERVISOR_CONF=$BENCH/config/supervisor.conf
readonly OP_RECORD=$STATE_DIR/operation.record
readonly PLAINTEXT_LIST=$STATE_DIR/plaintext.list
readonly ATTEMPT_RECORD=$STATE_DIR/backup-attempt.record
readonly HISTORY=$STATE_DIR/operation.history
readonly LOCK_FILE=$STATE_DIR/ops.lock
readonly WORKER_INTENT=$STATE_DIR/worker-intent.list
readonly MDL_RECORD=$STATE_DIR/mdl-instrument.record
readonly GRANT_SNAPSHOT=$STATE_DIR/grant-snapshot
finished=0
work_started=0
skip_recovery=0
recovering=0
declare -A OP=()
declare -A SUP_STATE=()
declare -A SUP_TOKEN=()
declare -a PROGRAMS=()
declare -a WORKER_TOKENS=()
declare -a EXPECTED_TOKENS=()
declare -a EXPECTED_ROLES=()
BENCH_USER=
REQUESTED=
TARGET=
die() { printf '%s\n' "$1" >&2; exit 1; }
sync_file() { sync -f -- "$1" 2>/dev/null || sync; }
is_sha256() { [[ "$1" =~ ^[0-9a-f]{64}$ ]]; }
require_runtime() {
  local major minor tool
  major=${BASH_VERSINFO[0]}; minor=${BASH_VERSINFO[1]}
  [[ "$major" -gt 4 || ( "$major" -eq 4 && "$minor" -ge 4 ) ]] || die "bash 4.4 or newer is required"
  [[ "$(id -u)" -eq 0 ]] || die "root is required"
  for tool in age git tar gzip sha256sum findmnt df du flock install python3 sudo stat awk date mktemp readlink supervisorctl mariadb stdbuf blkid basename dirname grep cp mv rm chmod chown cmp; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool is required"
  done
  [[ -x "$BENCH/env/bin/bench" && -d "$BENCH" && ! -L "$BENCH" ]] || die "bench directory is not usable"
  BENCH_USER=$(stat -c '%U' "$BENCH")
  [[ -n "$BENCH_USER" && "$BENCH_USER" != "root" ]] || die "bench directory must be owned by the bench user"
  [[ -f /opt/instacertify/qa-backup.sh && ! -L /opt/instacertify/qa-backup.sh && "$(stat -c '%U' /opt/instacertify/qa-backup.sh)" == "root" ]] || die "qa-backup.sh is absent"
  case "$(stat -c '%a' /opt/instacertify/qa-backup.sh)" in *2|*3|*6|*7) die "qa-backup.sh must not be world-writable" ;; esac
  [[ -f "$AGE_IDENTITY" && ! -L "$AGE_IDENTITY" && "$(stat -c '%U' "$AGE_IDENTITY")" == "root" ]] || die "age identity is absent"
  case "$(stat -c '%a' "$AGE_IDENTITY")" in 400|600) ;; *) die "age identity mode must be 400 or 600" ;; esac
  [[ -f "$MARIADB_CNF" && ! -L "$MARIADB_CNF" && "$(stat -c '%U' "$MARIADB_CNF")" == "root" ]] || die "mariadb client config is absent"
  case "$(stat -c '%a' "$MARIADB_CNF")" in 400|600) ;; *) die "mariadb client config mode must be 400 or 600" ;; esac
  mariadb --defaults-file="$MARIADB_CNF" --batch --skip-column-names --execute="SELECT 1" >/dev/null || die "mariadb client config cannot connect"
}
acquire_lock() {
  install -d -m 700 -o root -g root "$STATE_DIR"
  [[ ! -L "$STATE_DIR" && ! -L "$LOCK_FILE" ]] || die "state path must not be a symlink"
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
  local expected_uuid expected_source actual_uuid actual_source canon_actual canon_expected device_uuid
  [[ -f "$MOUNT_CONF" && ! -L "$MOUNT_CONF" && "$(stat -c '%U' "$MOUNT_CONF")" == "root" ]] || die "backup mount approval is absent"
  case "$(stat -c '%a' "$MOUNT_CONF")" in *2|*3|*6|*7) die "backup mount approval must not be world-writable" ;; esac
  expected_uuid=$(conf_get UUID) || die "backup mount UUID is not approved"
  expected_source=$(conf_get SOURCE) || die "backup mount source is not approved"
  [[ "$expected_uuid" =~ ^[0-9A-Fa-f-]{8,64}$ && "$expected_source" == /* && "$expected_source" != *".."* ]] || die "backup mount approval is invalid"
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
}
assert_architecture() {
  [[ -f "$SITE_CONFIG" && ! -L "$SITE_CONFIG" && -d "$PUBLIC_FILES" && ! -L "$PUBLIC_FILES" && -d "$PRIVATE_FILES" && ! -L "$PRIVATE_FILES" && -d "$SITE_BACKUPS" && ! -L "$SITE_BACKUPS" ]] || die "qa site is absent"
  python3 - "$FRAPPE_DIR/frappe/__init__.py" "16.63.0" <<'PY' || die "frappe version must stay 16.63.0"
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
match = re.search(r'(?m)^__version__\s*=\s*[\'"]([^\'"]+)[\'"]', text)
raise SystemExit(0 if match and match.group(1) == sys.argv[2] else 1)
PY
  python3 - "$ERPNEXT_DIR/erpnext/__init__.py" "16.63.0" <<'PY' || die "erpnext version must stay 16.63.0"
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
match = re.search(r'(?m)^__version__\s*=\s*[\'"]([^\'"]+)[\'"]', text)
raise SystemExit(0 if match and match.group(1) == sys.argv[2] else 1)
PY
  local bench_version dir top dirty
  bench_version=$(sudo -u "$BENCH_USER" -H --chdir="$BENCH" "$BENCH/env/bin/bench" --version 2>/dev/null | awk 'NR==1 { print $NF }')
  [[ "$bench_version" == "5.31.1" ]] || die "bench version must stay 5.31.1"
  for dir in "$APP_DIR" "$FRAPPE_DIR" "$ERPNEXT_DIR"; do
    top=$(git -C "$dir" rev-parse --show-toplevel)
    [[ "$top" == "$dir" ]] || die "$dir must be its own git checkout"
    dirty=$(sudo -u "$BENCH_USER" -H git -C "$dir" status --porcelain)
    [[ -z "$dirty" ]] || die "$dir has uncommitted changes"
  done
  python3 - "$COMMON_CONFIG" <<'PY' || die "redis layout must stay cache 13000, queue 11000, and socketio on the cache"
import json, sys
config = json.load(open(sys.argv[1], encoding="utf-8"))
ok = config.get("redis_cache") == "redis://127.0.0.1:13000" and config.get("redis_queue") == "redis://127.0.0.1:11000" and config.get("redis_socketio") == "redis://127.0.0.1:13000"
raise SystemExit(0 if ok else 1)
PY
  assert_mount
  findmnt -T /run -no FSTYPE | awk 'NR==1 { exit ($1=="tmpfs" ? 0 : 1) }' || die "/run must be tmpfs"
  install -d -m 700 -o root -g root "$RUN_DIR"
  [[ ! -L "$RUN_DIR" ]] || die "/run/instacertify must not be a symlink"
  [[ -f "$AGE_RECIPIENT" && ! -L "$AGE_RECIPIENT" ]] || die "age recipient is absent"
  grep -Eq '^age1[0-9a-z]+$' "$AGE_RECIPIENT" || die "age recipient does not contain an age public key"
  [[ -f "$SUPERVISOR_CONF" && ! -L "$SUPERVISOR_CONF" ]] || die "supervisor configuration is absent"
  case "$(stat -c '%a' "$SUPERVISOR_CONF")" in *2|*3|*6|*7) die "supervisor configuration must not be world-writable" ;; esac
  site_db_name >/dev/null || die "site database name is invalid"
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
flush_op() {
  local key
  for key in operation status phase site from_commit to_commit safety_backup restore_backup code_changed database_changed hold_maintenance maintenance config_sha256 db_fingerprint public_files_sha256 private_files_sha256; do
    [[ "${OP[$key]+set}" == "set" ]] || return 1
  done
  atomic_record "$OP_RECORD" <<EOF
operation=${OP[operation]}
status=${OP[status]}
phase=${OP[phase]}
site=${OP[site]}
from_commit=${OP[from_commit]}
to_commit=${OP[to_commit]}
safety_backup=${OP[safety_backup]}
restore_backup=${OP[restore_backup]}
code_changed=${OP[code_changed]}
database_changed=${OP[database_changed]}
hold_maintenance=${OP[hold_maintenance]}
maintenance=${OP[maintenance]}
config_sha256=${OP[config_sha256]}
db_fingerprint=${OP[db_fingerprint]}
public_files_sha256=${OP[public_files_sha256]}
private_files_sha256=${OP[private_files_sha256]}
EOF
}
append_history() {
  [[ ! -e "$HISTORY" || ( -f "$HISTORY" && ! -L "$HISTORY" ) ]] || die "operation history must not be a symlink"
  touch "$HISTORY"
  chmod 600 "$HISTORY"
  printf '%s operation=%s status=%s from=%s to=%s safety=%s restore=%s\n' \
    "$(date -u +%Y%m%dT%H%M%SZ)" "${OP[operation]}" "${OP[status]}" \
    "${OP[from_commit]}" "${OP[to_commit]}" "${OP[safety_backup]}" "${OP[restore_backup]}" >> "$HISTORY"
  sync_file "$HISTORY"
}
git_head() { sudo -u "$BENCH_USER" -H git -C "$1" rev-parse HEAD; }
git_app() { sudo -u "$BENCH_USER" -H git -C "$APP_DIR" "$@"; }
resolve_confirm() {
  local resolved
  resolved=$(git_app rev-parse --verify "${1}^{commit}") || die "confirm the full commit sha"
  [[ "$1" == "$resolved" ]] || die "confirm the full commit sha"
  TARGET=$resolved
}
build_app() { sudo -u "$BENCH_USER" -H --chdir="$BENCH" "$BENCH/env/bin/bench" --site "$SITE" build --app instacertify; }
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
backup_matches_heads() {
  local record=$1
  [[ "$(record_get "$record" instacertify_commit)" == "$(git_head "$APP_DIR")" ]] || return 1
  [[ "$(record_get "$record" frappe_commit)" == "$(git_head "$FRAPPE_DIR")" ]] || return 1
  [[ "$(record_get "$record" erpnext_commit)" == "$(git_head "$ERPNEXT_DIR")" ]] || return 1
}
run_backup() {
  local err out status record
  err=$(mktemp "$STATE_DIR/backup.err.XXXXXX")
  chmod 600 "$err"
  set +e
  out=$(QA_OPS_INHERITED_LOCK=1 /opt/instacertify/qa-backup.sh 2>"$err")
  status=$?
  set -e
  cat "$err" >&2
  rm -f -- "$err"
  [[ "$status" -eq 0 ]] || return 1
  [[ "$out" == "backup-ok $BACKUP_MOUNT/"*.record ]] || return 1
  record=${out#backup-ok }
  validate_backup_record "$record" || return 1
  printf '%s' "$record"
}
add_plaintext() {
  local path=$1 tmp
  [[ "$path" == "$RUN_DIR"/* && "$path" != "$RUN_DIR" && "$path" != *".."* && "$path" != *$'\n'* ]] || return 1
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
assert_deletable() {
  local path=$1 canon owner
  [[ -n "$path" && "$path" == "$RUN_DIR"/* && ! -L "$path" && "$path" != *".."* ]] || return 1
  [[ -e "$path" ]] || return 0
  canon=$(readlink -f -- "$path") || return 1
  [[ "$canon" == "$path" && "$canon" == "$RUN_DIR"/* && "$canon" != "$RUN_DIR" ]] || return 1
  owner=$(stat -c '%U' "$canon")
  [[ "$owner" == "root" || "$owner" == "$BENCH_USER" ]] || return 1
  case "$(stat -c '%a' "$canon")" in *2|*3|*6|*7) return 1 ;; esac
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
    if [[ ! -e "$path" ]]; then drop_plaintext "$path" || remaining=1; continue; fi
    if ! assert_deletable "$path"; then remaining=1; continue; fi
    if ! remove_listed_path "$path"; then remaining=1; continue; fi
    drop_plaintext "$path" || remaining=1
  done < "$PLAINTEXT_LIST"
  [[ "$remaining" -eq 0 && ! -s "$PLAINTEXT_LIST" ]] || return 1
  rm -f -- "$PLAINTEXT_LIST"
}
site_db_name() {
  python3 - "$SITE_CONFIG" <<'PY'
import json, re, sys
name = json.load(open(sys.argv[1], encoding="utf-8")).get("db_name")
if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]{0,63}", name):
    raise SystemExit(1)
sys.stdout.write(name)
PY
}
site_db_user() {
  python3 - "$SITE_CONFIG" <<'PY'
import json, re, sys
user = json.load(open(sys.argv[1], encoding="utf-8")).get("db_user")
if not isinstance(user, str) or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]{0,63}", user):
    raise SystemExit(1)
sys.stdout.write(user)
PY
}
config_sha() { sha256sum -- "$SITE_CONFIG" | awk '{ print $1 }'; }
reconcile_mdl_instrument() {
  local original changed now
  [[ ! -e "$MDL_RECORD" ]] && return 0
  [[ -f "$MDL_RECORD" && ! -L "$MDL_RECORD" ]] || die "metadata-lock instrument record is unreadable"
  original=$(record_get "$MDL_RECORD" original) || die "metadata-lock instrument record is unreadable"
  changed=$(record_get "$MDL_RECORD" changed) || die "metadata-lock instrument record is unreadable"
  case "$original:$changed" in
    YES:0|NO:0)
      rm -f -- "$MDL_RECORD"
      ;;
    NO:1)
      mariadb --defaults-file="$MARIADB_CNF" --batch --skip-column-names --execute="UPDATE performance_schema.setup_instruments SET ENABLED='NO' WHERE NAME='wait/lock/metadata/sql/mdl'" || die "metadata-lock instrument was not restored"
      now=$(mariadb --defaults-file="$MARIADB_CNF" --batch --skip-column-names --execute="SELECT ENABLED FROM performance_schema.setup_instruments WHERE NAME='wait/lock/metadata/sql/mdl'") || die "metadata-lock instrument was not restored"
      [[ "$now" == "NO" ]] || die "metadata-lock instrument was not restored"
      rm -f -- "$MDL_RECORD"
      ;;
    *)
      die "metadata-lock instrument record is unreadable"
      ;;
  esac
}
# Result frames are a ROWS count, that many data lines, then an END line.
# Data lines are never read as the terminator, so a matching row cannot shorten the digest.
# A short, extra, or malformed frame fails and writes no digest.
# Table values are not hashed from tab-separated text. SQL NULL is a separate marker.
# Every other value is length-delimited hex, and each row is streamed into the digest.
# SHOW CREATE is one batch line because it cannot be placed in a subquery.
# That line uses a strict escape parser. An unknown escape or a short frame fails closed.
db_fingerprint() {
  reconcile_mdl_instrument
  python3 - "$SITE_CONFIG" "$MARIADB_CNF" "$MDL_RECORD" <<'PY'
import hashlib, json, os, re, select, signal, subprocess, sys, tempfile, threading
site_config, defaults_file, mdl_path = sys.argv[1:]
def fail():
    raise SystemExit(1)
if defaults_file != "/root/.my.cnf" or not os.path.isfile(defaults_file) or os.path.islink(defaults_file):
    fail()
if mdl_path != "/var/lib/instacertify/recovery/mdl-instrument.record":
    fail()
def quote(name):
    if not isinstance(name, str) or name == "" or len(name) > 64 or "`" in name or "\\" in name or "\x00" in name:
        fail()
    if any(ord(ch) < 32 for ch in name):
        fail()
    return "`" + name + "`"
def sql_string(name):
    return "'" + name.replace("\\", "\\\\").replace("'", "''") + "'"
def statement(sql):
    body = sql.strip()
    if body.endswith(";"):
        body = body[:-1].rstrip()
    if body == "" or "\n" in body or ";" in body or "\x00" in body:
        fail()
    return body
with open(site_config, encoding="utf-8") as handle:
    db = json.load(handle).get("db_name")
if not isinstance(db, str) or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]{0,63}", db):
    fail()
proc = subprocess.Popen(
    ["mariadb", "--defaults-file=" + defaults_file, "--unbuffered", "--batch", "--skip-column-names", "--binary-as-hex", "--default-character-set=utf8mb4", "--connect-timeout=30", "--database", db],
    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
)
released = {"done": False}
instrument = {"changed": False}
def drain():
    proc.stderr.read()
threading.Thread(target=drain, daemon=True).start()
def write_mdl(original, changed):
    if original not in ("YES", "NO") or changed not in ("0", "1"):
        fail()
    directory = os.path.dirname(mdl_path)
    fd, tmp = tempfile.mkstemp(prefix=".mdl-instrument.", dir=directory)
    try:
        os.fchmod(fd, 0o600)
        os.write(fd, ("original=%s\nchanged=%s\n" % (original, changed)).encode())
        os.fsync(fd)
    except Exception:
        os.close(fd)
        os.unlink(tmp)
        fail()
    os.close(fd)
    os.chmod(tmp, 0o600)
    os.replace(tmp, mdl_path)
    dirfd = os.open(directory, os.O_RDONLY)
    try:
        os.fsync(dirfd)
    finally:
        os.close(dirfd)
def clear_mdl():
    if os.path.islink(mdl_path):
        fail()
    if os.path.exists(mdl_path):
        os.remove(mdl_path)
def release():
    if released["done"]:
        return
    released["done"] = True
    if proc.poll() is not None:
        return
    try:
        proc.stdin.write(b"UNLOCK TABLES;\n")
        if instrument["changed"]:
            proc.stdin.write(b"UPDATE performance_schema.setup_instruments SET ENABLED='NO' WHERE NAME='wait/lock/metadata/sql/mdl';\n")
        proc.stdin.flush()
        proc.stdin.close()
    except Exception:
        try:
            proc.kill()
        except Exception:
            pass
    try:
        proc.wait(timeout=15)
    except Exception:
        try:
            proc.kill()
        except Exception:
            pass
        try:
            proc.wait(timeout=10)
        except Exception:
            pass
def on_signal(signum, frame):
    release()
    raise SystemExit(1)
signal.signal(signal.SIGTERM, on_signal)
signal.signal(signal.SIGINT, on_signal)
def read_line(timeout):
    ready, _, _ = select.select([proc.stdout], [], [], timeout)
    if not ready:
        fail()
    line = proc.stdout.readline()
    if line == b"" or not line.endswith(b"\n") or proc.poll() not in (None, 0):
        fail()
    return line[:-1].decode("utf-8", "strict")
def send(sql):
    proc.stdin.write((statement(sql) + ";\n").encode())
def read_end(timeout, token):
    if read_line(timeout) != "END\t" + token:
        fail()
def sql_exec(sql, timeout=120):
    token = os.urandom(24).hex()
    send(sql)
    send("SELECT 'END', '" + token + "'")
    proc.stdin.flush()
    read_end(timeout, token)
def sql_rows(sql, timeout=120):
    token = os.urandom(24).hex()
    body = statement(sql)
    send("SELECT 'ROWS', COUNT(*) FROM (" + body + ") AS qa_rows")
    send(body)
    send("SELECT 'END', '" + token + "'")
    proc.stdin.flush()
    header = read_line(timeout)
    match = re.fullmatch(r"ROWS\t([0-9]+)", header)
    if not match:
        fail()
    count = int(match.group(1))
    rows = []
    for _ in range(count):
        rows.append(read_line(timeout))
    read_end(timeout, token)
    return rows
def sql_show(sql, timeout=300):
    token = os.urandom(24).hex()
    send(sql)
    send("SELECT 'END', '" + token + "'")
    proc.stdin.flush()
    row = read_line(timeout)
    read_end(timeout, token)
    if row == "":
        fail()
    return row
def one(sql, timeout=120):
    rows = sql_rows(sql, timeout)
    if len(rows) != 1:
        fail()
    return rows[0]
def parse_batch_fields(text):
    fields = []
    index = 0
    size = len(text)
    escapes = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", "0": "\0", "Z": "\x1a"}
    while True:
        if index < size and text[index] == "\\" and index + 1 < size and text[index + 1] == "N" and (index + 2 == size or text[index + 2] == "\t"):
            fields.append(None)
            index += 2
        else:
            chars = []
            while index < size and text[index] != "\t":
                if text[index] != "\\":
                    chars.append(text[index])
                    index += 1
                    continue
                if index + 1 >= size or text[index + 1] not in escapes:
                    fail()
                chars.append(escapes[text[index + 1]])
                index += 2
            try:
                fields.append("".join(chars).encode("utf-8"))
            except UnicodeDecodeError:
                fail()
        if index == size:
            break
        if text[index] != "\t":
            fail()
        index += 1
        if index == size:
            fields.append(b"")
            break
    if not fields:
        fail()
    return fields
def parse_encoded_fields(line, count):
    if not isinstance(count, int) or count < 1:
        fail()
    fields = []
    index = 0
    size = len(line)
    while len(fields) < count:
        if index >= size:
            fail()
        mark = line[index]
        if mark == "N":
            fields.append(None)
            index += 1
            continue
        if mark != "H":
            fail()
        index += 1
        colon = line.find(":", index)
        if colon <= index:
            fail()
        length_text = line[index:colon]
        if not re.fullmatch(r"[0-9]+", length_text) or len(length_text) > 9:
            fail()
        if length_text != "0" and length_text.startswith("0"):
            fail()
        length = int(length_text)
        if length % 2 != 0:
            fail()
        start = colon + 1
        end = start + length
        if end > size:
            fail()
        hex_text = line[start:end]
        if not re.fullmatch(r"[0-9A-F]*", hex_text):
            fail()
        try:
            fields.append(bytes.fromhex(hex_text))
        except ValueError:
            fail()
        index = end
    if index != size:
        fail()
    return fields
def add_fields(digest, fields):
    if not fields:
        fail()
    digest.update(b"F")
    digest.update(str(len(fields)).encode("ascii"))
    digest.update(b"\0")
    for field in fields:
        if field is None:
            digest.update(b"N\0")
            continue
        if not isinstance(field, bytes):
            fail()
        digest.update(b"B")
        digest.update(str(len(field)).encode("ascii"))
        digest.update(b"\0")
        digest.update(field)
        digest.update(b"\0")
def normalize_schema(fields):
    if not fields:
        fail()
    normalized = []
    for field in fields:
        if field is None:
            normalized.append(None)
            continue
        try:
            text = field.decode("utf-8")
        except UnicodeDecodeError:
            fail()
        text = re.sub(r" AUTO_INCREMENT=\d+", "", text)
        normalized.append(text.encode("utf-8"))
    return normalized
def meta_fields(line, count):
    fields = parse_batch_fields(line)
    if len(fields) != count or any(field is None for field in fields):
        fail()
    decoded = []
    for field in fields:
        try:
            decoded.append(field.decode("utf-8"))
        except UnicodeDecodeError:
            fail()
    return decoded
def field_sql(column):
    quoted = quote(column)
    return "IF(" + quoted + " IS NULL, 'N', CONCAT('H', CHAR_LENGTH(HEX(" + quoted + ")), ':', HEX(" + quoted + ")))"
def encoded_select(table, columns, order_cols):
    if not columns or not order_cols:
        fail()
    pieces = [field_sql(column) for column in columns]
    order = []
    for column in order_cols:
        quoted = quote(column)
        order.append("(" + quoted + " IS NULL)")
        order.append("HEX(" + quoted + ")")
    return "SELECT CONCAT(" + ",".join(pieces) + ") FROM " + quote(table) + " ORDER BY " + ",".join(order)
def stream_encoded(digest, sql, column_count, timeout):
    token = os.urandom(24).hex()
    body = statement(sql)
    send("SELECT 'ROWS', COUNT(*) FROM (" + body + ") AS qa_rows")
    send(body)
    send("SELECT 'END', '" + token + "'")
    proc.stdin.flush()
    header = read_line(timeout)
    match = re.fullmatch(r"ROWS\t([0-9]+)", header)
    if not match:
        fail()
    count = int(match.group(1))
    seen = 0
    while seen < count:
        fields = parse_encoded_fields(read_line(timeout), column_count)
        add_fields(digest, fields)
        seen += 1
    read_end(timeout, token)
try:
    if one("SELECT DATABASE()") != db:
        fail()
    if one("SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME=" + sql_string(db)) != db:
        fail()
    enabled = one("SELECT ENABLED FROM performance_schema.setup_instruments WHERE NAME='wait/lock/metadata/sql/mdl'")
    if enabled == "NO":
        write_mdl("NO", "1")
        sql_exec("UPDATE performance_schema.setup_instruments SET ENABLED='YES', TIMED='YES' WHERE NAME='wait/lock/metadata/sql/mdl'")
        if one("SELECT ENABLED FROM performance_schema.setup_instruments WHERE NAME='wait/lock/metadata/sql/mdl'") != "YES":
            fail()
        instrument["changed"] = True
    elif enabled == "YES":
        write_mdl("YES", "0")
    else:
        fail()
    sql_exec("SET SESSION lock_wait_timeout=30")
    sql_exec("FLUSH TABLES WITH READ LOCK")
    def confirm_lock():
        rows = sql_rows(
            "SELECT LOCK_TYPE FROM performance_schema.metadata_locks ml "
            "JOIN performance_schema.threads th ON th.THREAD_ID = ml.OWNER_THREAD_ID "
            "WHERE th.PROCESSLIST_ID = CONNECTION_ID() "
            "AND ml.OBJECT_TYPE='GLOBAL' AND ml.LOCK_STATUS='GRANTED'"
        )
        if not any("SHARED" in row.upper() for row in rows):
            fail()
    confirm_lock()
    if one("SELECT DATABASE()") != db:
        fail()
    digest = hashlib.sha256()
    digest.update(b"COVERAGE\0v3-encoded,innodb-base-table,view,procedure,function,trigger,event\0")
    tables = []
    for line in sql_rows("SELECT table_name, engine FROM information_schema.tables WHERE table_schema=DATABASE() AND table_type='BASE TABLE' ORDER BY table_name"):
        table, engine = meta_fields(line, 2)
        if engine.upper() != "INNODB":
            fail()
        tables.append(table)
    for table in tables:
        pk = []
        for line in sql_rows("SELECT column_name FROM information_schema.key_column_usage WHERE table_schema=DATABASE() AND table_name=" + sql_string(table) + " AND constraint_name='PRIMARY' ORDER BY ordinal_position"):
            pk.extend(meta_fields(line, 1))
        cols = []
        for line in sql_rows("SELECT column_name FROM information_schema.columns WHERE table_schema=DATABASE() AND table_name=" + sql_string(table) + " ORDER BY ordinal_position"):
            cols.extend(meta_fields(line, 1))
        if not cols or len(set(cols)) != len(cols):
            fail()
        order_cols = pk + [col for col in cols if col not in pk]
        shown = sql_show("SHOW CREATE TABLE " + quote(table), 300)
        digest.update(b"TABLE\0")
        digest.update(table.encode())
        digest.update(b"\0")
        add_fields(digest, normalize_schema(parse_batch_fields(shown)))
        stream_encoded(digest, encoded_select(table, cols, order_cols), len(cols), 3600)
        digest.update(b"\0")
    for kind, sql in (
        ("VIEW", "SELECT table_name FROM information_schema.views WHERE table_schema=DATABASE() ORDER BY table_name"),
        ("PROCEDURE", "SELECT routine_name FROM information_schema.routines WHERE routine_schema=DATABASE() AND routine_type='PROCEDURE' ORDER BY routine_name"),
        ("FUNCTION", "SELECT routine_name FROM information_schema.routines WHERE routine_schema=DATABASE() AND routine_type='FUNCTION' ORDER BY routine_name"),
        ("TRIGGER", "SELECT trigger_name FROM information_schema.triggers WHERE trigger_schema=DATABASE() ORDER BY trigger_name"),
        ("EVENT", "SELECT event_name FROM information_schema.events WHERE event_schema=DATABASE() ORDER BY event_name"),
    ):
        names = []
        for line in sql_rows(sql):
            names.extend(meta_fields(line, 1))
        for obj in names:
            shown = sql_show("SHOW CREATE " + kind + " " + quote(obj), 300)
            digest.update(kind.encode())
            digest.update(b"\0")
            digest.update(obj.encode())
            digest.update(b"\0")
            add_fields(digest, normalize_schema(parse_batch_fields(shown)))
    confirm_lock()
    if proc.poll() is not None:
        fail()
    sql_exec("UNLOCK TABLES")
    if instrument["changed"]:
        sql_exec("UPDATE performance_schema.setup_instruments SET ENABLED='NO' WHERE NAME='wait/lock/metadata/sql/mdl'")
        if one("SELECT ENABLED FROM performance_schema.setup_instruments WHERE NAME='wait/lock/metadata/sql/mdl'") != "NO":
            fail()
        clear_mdl()
        instrument["changed"] = False
    else:
        clear_mdl()
    sys.stdout.write(digest.hexdigest())
finally:
    release()
PY
}
live_tables() {
  local db
  db=$(site_db_name) || return 1
  mariadb --defaults-file="$MARIADB_CNF" --batch --raw --skip-column-names --default-character-set=utf8mb4 --database="$db" --execute="SELECT table_name FROM information_schema.tables WHERE table_schema=DATABASE() AND table_type='BASE TABLE' ORDER BY table_name"
}
assert_database_readable() {
  local db count
  db=$(site_db_name) || return 1
  count=$(mariadb --defaults-file="$MARIADB_CNF" --batch --raw --skip-column-names --default-character-set=utf8mb4 --database="$db" --execute="SELECT COUNT(*) FROM \`tabDocType\`;") || return 1
  [[ "$count" =~ ^[0-9]+$ && "$count" -gt 0 ]]
}
load_expected_services() {
  local out rc token role
  local -A seen=()
  out=$(mktemp "$STATE_DIR/supervisor.expected.XXXXXX")
  chmod 600 "$out"
  set +e
  python3 - "$SUPERVISOR_CONF" >"$out" <<'PY'
import os, re, sys
path = sys.argv[1]
if not os.path.isfile(path) or os.path.islink(path):
    raise SystemExit(1)
sections = []
current = None
for raw in open(path, encoding="utf-8"):
    line = raw.strip()
    if not line or line.startswith(";") or line.startswith("#"):
        continue
    header = re.match(r"\[([A-Za-z0-9_.@+-]+)(?::([A-Za-z0-9_.@+-]+))?\]\s*$", line)
    if header:
        current = [header.group(1).lower(), header.group(2), {}]
        sections.append(current)
        continue
    if current is None or "=" not in line:
        raise SystemExit(1)
    key, value = line.split("=", 1)
    key = key.strip().lower()
    value = re.sub(r"\s+;.*$", "", value.strip())
    if not re.fullmatch(r"[A-Za-z0-9_.@+-]+", key):
        raise SystemExit(1)
    if key in current[2]:
        raise SystemExit(1)
    current[2][key] = value
programs = {}
groups = {}
for kind, name, values in sections:
    if kind == "program":
        if not name or name in programs:
            raise SystemExit(1)
        programs[name] = values
    elif kind == "group":
        if not name or name in groups:
            raise SystemExit(1)
        groups[name] = values
if not programs:
    raise SystemExit(1)
membership = {}
for group, values in groups.items():
    listed = [item.strip() for item in values.get("programs", "").split(",")]
    listed = [item for item in listed if item]
    if not listed:
        raise SystemExit(1)
    for program in listed:
        if program not in programs or program in membership:
            raise SystemExit(1)
        membership[program] = group
rows = []
here = os.path.dirname(os.path.abspath(path))
for program, values in programs.items():
    numprocs_text = values.get("numprocs", "1")
    if not re.fullmatch(r"[1-9][0-9]{0,2}", numprocs_text):
        raise SystemExit(1)
    numprocs = int(numprocs_text)
    if numprocs < 1 or numprocs > 256:
        raise SystemExit(1)
    process_name = values.get("process_name", "%(program_name)s")
    if not re.fullmatch(r"[A-Za-z0-9_.@+%() -]+", process_name):
        raise SystemExit(1)
    if numprocs > 1 and "%(process_num)" not in process_name:
        raise SystemExit(1)
    lowered = program.lower()
    if "socketio" in lowered:
        role = "socketio"
    elif "redis" in lowered:
        role = "redis"
    elif "worker" in lowered:
        role = "worker"
    elif "schedule" in lowered:
        role = "schedule"
    elif "web" in lowered:
        role = "web"
    else:
        raise SystemExit(1)
    group = membership.get(program, "")
    for index in range(numprocs):
        try:
            expanded = process_name % {
                "program_name": program,
                "process_num": index,
                "numprocs": numprocs,
                "group_name": group or program,
                "here": here,
            }
        except Exception:
            raise SystemExit(1)
        if not re.fullmatch(r"[A-Za-z0-9_.@+-]+", expanded):
            raise SystemExit(1)
        token = (group + ":" + expanded) if group else expanded
        rows.append(token + "\t" + role)
if not rows or len(rows) != len(set(item.split("\t", 1)[0] for item in rows)):
    raise SystemExit(1)
sys.stdout.write("\n".join(rows) + "\n")
PY
  rc=$?
  set -e
  if [[ "$rc" -ne 0 || ! -s "$out" ]]; then
    rm -f -- "$out"
    return 1
  fi
  EXPECTED_TOKENS=()
  EXPECTED_ROLES=()
  while IFS=$'\t' read -r token role || [[ -n "${token:-}" ]]; do
    [[ -n "$token" && -n "$role" ]] || { rm -f -- "$out"; return 1; }
    [[ "$token" =~ ^[A-Za-z0-9_.@+-]+(:[A-Za-z0-9_.@+-]+)?$ ]] || { rm -f -- "$out"; return 1; }
    case "$role" in
      redis|web|socketio|worker|schedule) ;;
      *) rm -f -- "$out"; return 1 ;;
    esac
    [[ -z "${seen[$token]:-}" ]] || { rm -f -- "$out"; return 1; }
    seen[$token]=1
    EXPECTED_TOKENS+=("$token")
    EXPECTED_ROLES+=("$role")
  done < "$out"
  rm -f -- "$out"
  [[ "${#EXPECTED_TOKENS[@]}" -ge 1 && "${#EXPECTED_TOKENS[@]}" -eq "${#EXPECTED_ROLES[@]}" ]]
}
load_supervisor() {
  local out err rc line token rest state
  local -A seen=()
  [[ "${#EXPECTED_TOKENS[@]}" -ge 1 ]] || return 1
  out=$(mktemp "$STATE_DIR/supervisor.status.XXXXXX")
  err=$(mktemp "$STATE_DIR/supervisor.err.XXXXXX")
  chmod 600 "$out" "$err"
  set +e
  supervisorctl status >"$out" 2>"$err"
  rc=$?
  set -e
  if [[ "$rc" -ne 0 && "$rc" -ne 3 ]]; then
    rm -f -- "$out" "$err"
    return 1
  fi
  SUP_STATE=()
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    token=${line%% *}
    rest=${line#"$token"}
    rest=${rest# }
    state=${rest%% *}
    [[ "$token" =~ ^[A-Za-z0-9_.@+-]+(:[A-Za-z0-9_.@+-]+)?$ ]] || { rm -f -- "$out" "$err"; return 1; }
    case "$state" in
      RUNNING|STOPPED|STARTING|STOPPING|EXITED|FATAL|BACKOFF|UNKNOWN) ;;
      *) rm -f -- "$out" "$err"; return 1 ;;
    esac
    [[ -z "${seen[$token]:-}" ]] || { rm -f -- "$out" "$err"; return 1; }
    seen[$token]=1
    SUP_STATE[$token]=$state
  done < "$out"
  rm -f -- "$out" "$err"
  for token in "${EXPECTED_TOKENS[@]}"; do
    [[ -n "${SUP_STATE[$token]:-}" ]] || return 1
  done
}
require_program_roles() {
  local i role redis=0 web=0 socketio=0 worker=0 schedule=0
  load_expected_services || return 1
  load_supervisor || return 1
  for i in "${!EXPECTED_TOKENS[@]}"; do
    [[ "${SUP_STATE[${EXPECTED_TOKENS[$i]}]}" == "RUNNING" ]] || return 1
    role=${EXPECTED_ROLES[$i]}
    case "$role" in
      redis) redis=1 ;;
      web) web=1 ;;
      socketio) socketio=1 ;;
      worker) worker=1 ;;
      schedule) schedule=1 ;;
      *) return 1 ;;
    esac
  done
  [[ "$redis" == "1" && "$web" == "1" && "$socketio" == "1" && "$worker" == "1" && "$schedule" == "1" ]]
}
prepare_worker_intent() {
  [[ ! -e "$WORKER_INTENT" || ( -f "$WORKER_INTENT" && ! -L "$WORKER_INTENT" ) ]] || return 1
  : > "$WORKER_INTENT"
  chmod 600 "$WORKER_INTENT"
  chown root:root "$WORKER_INTENT"
  sync_file "$WORKER_INTENT"
}
stop_workers() {
  local mode=$1 i role token tries ready
  local -a tokens=()
  load_expected_services || return 1
  load_supervisor || return 1
  for i in "${!EXPECTED_TOKENS[@]}"; do
    role=${EXPECTED_ROLES[$i]}
    token=${EXPECTED_TOKENS[$i]}
    [[ "$role" == "worker" || "$role" == "schedule" ]] || continue
    if [[ "$mode" == "initial" && "${SUP_STATE[$token]}" != "RUNNING" ]]; then return 1; fi
    tokens+=("$token")
  done
  [[ "${#tokens[@]}" -ge 1 ]] || return 1
  prepare_worker_intent || return 1
  printf '%s\n' "${tokens[@]}" > "$WORKER_INTENT"
  sync_file "$WORKER_INTENT"
  for token in "${tokens[@]}"; do supervisorctl stop "$token" || true; done
  tries=0
  while [[ "$tries" -lt 30 ]]; do
    load_supervisor || return 1
    ready=1
    for token in "${tokens[@]}"; do
      case "${SUP_STATE[$token]:-}" in
        STOPPED|EXITED|FATAL) ;;
        *) ready=0 ;;
      esac
    done
    [[ "$ready" == "1" ]] && return 0
    tries=$((tries + 1))
    sleep 1
  done
  return 1
}
start_intended() {
  local token
  [[ -f "$WORKER_INTENT" && ! -L "$WORKER_INTENT" && -s "$WORKER_INTENT" ]] || return 1
  while IFS= read -r token || [[ -n "$token" ]]; do
    [[ -n "$token" ]] || continue
    supervisorctl start "$token" || true
  done < "$WORKER_INTENT"
}
stop_intended_workers() {
  local token
  [[ -f "$WORKER_INTENT" && ! -L "$WORKER_INTENT" ]] || return 0
  while IFS= read -r token || [[ -n "$token" ]]; do
    [[ -n "$token" ]] || continue
    supervisorctl stop "$token" || true
  done < "$WORKER_INTENT"
}
verify_supervisor_restored() {
  local token role i
  local -A intent=() expected=()
  require_program_roles || return 1
  [[ -f "$WORKER_INTENT" && ! -L "$WORKER_INTENT" && -s "$WORKER_INTENT" ]] || return 1
  for i in "${!EXPECTED_TOKENS[@]}"; do
    role=${EXPECTED_ROLES[$i]}
    [[ "$role" == "worker" || "$role" == "schedule" ]] || continue
    expected[${EXPECTED_TOKENS[$i]}]=1
  done
  while IFS= read -r token || [[ -n "$token" ]]; do
    [[ -n "$token" ]] || continue
    [[ -z "${intent[$token]:-}" ]] || return 1
    [[ -n "${expected[$token]:-}" ]] || return 1
    intent[$token]=1
    [[ "${SUP_STATE[$token]:-}" == "RUNNING" ]] || return 1
  done < "$WORKER_INTENT"
  for token in "${!expected[@]}"; do
    [[ -n "${intent[$token]:-}" ]] || return 1
  done
}
restart_front() {
  local i token role tries ready web=0 socketio=0
  load_expected_services || return 1
  load_supervisor || return 1
  for i in "${!EXPECTED_TOKENS[@]}"; do
    role=${EXPECTED_ROLES[$i]}
    token=${EXPECTED_TOKENS[$i]}
    if [[ "$role" == "web" ]]; then web=$((web + 1)); fi
    if [[ "$role" == "socketio" ]]; then socketio=$((socketio + 1)); fi
    [[ "$role" == "web" || "$role" == "socketio" ]] || continue
    supervisorctl restart "$token" || return 1
  done
  [[ "$web" -ge 1 && "$socketio" -ge 1 ]] || return 1
  tries=0
  while [[ "$tries" -lt 30 ]]; do
    load_supervisor || return 1
    ready=1
    for i in "${!EXPECTED_TOKENS[@]}"; do
      role=${EXPECTED_ROLES[$i]}
      token=${EXPECTED_TOKENS[$i]}
      case "$role" in
        web|socketio|redis)
          [[ "${SUP_STATE[$token]}" == "RUNNING" ]] || ready=0
          ;;
      esac
    done
    [[ "$ready" == "1" ]] && return 0
    tries=$((tries + 1))
    sleep 1
  done
  return 1
}
maintenance_is() {
  python3 - "$SITE_CONFIG" "$1" <<'PY'
import json, sys
config = json.load(open(sys.argv[1], encoding="utf-8"))
mode = config.get("maintenance_mode", 0)
if sys.argv[2] == "on":
    raise SystemExit(0 if mode in (1, "1", True) else 1)
raise SystemExit(0 if mode in (0, "0", None, False) else 1)
PY
}
enable_maintenance() {
  OP[maintenance]=1
  OP[status]=in-progress
  OP[phase]=maintenance
  flush_op
  sudo -u "$BENCH_USER" -H --chdir="$BENCH" "$BENCH/env/bin/bench" --site "$SITE" set-config allow_reads_during_maintenance 0
  sudo -u "$BENCH_USER" -H --chdir="$BENCH" "$BENCH/env/bin/bench" --site "$SITE" set-config maintenance_mode 1
  maintenance_is on
}
clear_maintenance() {
  sudo -u "$BENCH_USER" -H --chdir="$BENCH" "$BENCH/env/bin/bench" --site "$SITE" set-config allow_reads_during_maintenance 1 || true
  sudo -u "$BENCH_USER" -H --chdir="$BENCH" "$BENCH/env/bin/bench" --site "$SITE" set-config maintenance_mode 0 || true
  sudo -u "$BENCH_USER" -H --chdir="$BENCH" "$BENCH/env/bin/bench" --site "$SITE" set-config allow_reads_during_maintenance 0 || true
  maintenance_is off
}
fail_closed() {
  local kind=$1
  stop_intended_workers || true
  OP[hold_maintenance]=1
  OP[status]=needs-recovery
  OP[maintenance]=1
  flush_op || true
  printf '%s\n' "maintenance-left-on" >&2
  printf '%s\n' "$kind" >&2
  return 1
}
assert_objects_restorable() {
  local db routines events
  db=$(site_db_name) || return 1
  routines=$(mariadb --defaults-file="$MARIADB_CNF" --batch --skip-column-names --default-character-set=utf8mb4 --execute="SELECT COUNT(*) FROM information_schema.routines WHERE routine_schema='${db}' AND routine_type IN ('PROCEDURE','FUNCTION')") || return 1
  events=$(mariadb --defaults-file="$MARIADB_CNF" --batch --skip-column-names --default-character-set=utf8mb4 --execute="SELECT COUNT(*) FROM information_schema.events WHERE event_schema='${db}'") || return 1
  [[ "$routines" == "0" && "$events" == "0" ]]
}
# Original database grants are written to the recovery state directory before DROP DATABASE.
# The file is root-owned mode 600, synced before the drop, and is not a plaintext scratch file.
# restore-test, rollback, deploy, and recovery reuse that file. They do not read grants again
# after DROP, because the original database grants are already gone and /run does not survive reboot.
# Replay sends those same statements. Repeating them does not add privileges.
# The file is removed only after complete, rolled-back, or recovered has been flushed.
grant_snapshot_valid() {
  local mode=$1 db=${2:-} user=${3:-}
  [[ "$mode" == "binding" || "$mode" == "extract" ]] || return 1
  [[ -f "$GRANT_SNAPSHOT" && ! -L "$GRANT_SNAPSHOT" ]] || return 1
  [[ "$(stat -c '%u:%a' "$GRANT_SNAPSHOT")" == "0:600" ]] || return 1
  [[ -n "${OP[operation]}" && "${OP[site]}" == "$SITE" && -n "${OP[safety_backup]}" ]] || return 1
  [[ "${OP[operation]}" != *$'\n'* && "${OP[safety_backup]}" != *$'\n'* && "$db" != *$'\n'* && "$user" != *$'\n'* ]] || return 1
  python3 - "$GRANT_SNAPSHOT" "$mode" "${OP[operation]}" "$SITE" "${OP[safety_backup]}" "$db" "$user" <<'PY'
import hashlib, os, re, stat, sys
if len(sys.argv) != 8:
    raise SystemExit(1)
path, mode, operation, site, safety, db_name, db_user = sys.argv[1:]
if mode not in ("binding", "extract"):
    raise SystemExit(1)
info = os.lstat(path)
if stat.S_ISLNK(info.st_mode) or not stat.S_ISREG(info.st_mode):
    raise SystemExit(1)
if info.st_uid != 0 or stat.S_IMODE(info.st_mode) != 0o600:
    raise SystemExit(1)
raw = open(path, "rb").read()
if b"\0" in raw or not raw.endswith(b"\n"):
    raise SystemExit(1)
try:
    text = raw.decode("utf-8")
except UnicodeDecodeError:
    raise SystemExit(1)
marker = "\nBEGIN GRANTS\n"
index = text.find(marker)
if index < 0 or text.find(marker, index + 1) >= 0:
    raise SystemExit(1)
header = text[:index]
body = text[index + len(marker):]
keys = []
values = {}
for line in header.split("\n"):
    if line == "" or line.count("=") < 1:
        raise SystemExit(1)
    key, value = line.split("=", 1)
    if key in values or value == "":
        raise SystemExit(1)
    keys.append(key)
    values[key] = value
expected = ["operation", "site", "safety_backup", "db_name", "db_user", "grant_sha256"]
if keys != expected:
    raise SystemExit(1)
if not re.fullmatch(r"[0-9a-f]{64}", values["grant_sha256"]):
    raise SystemExit(1)
if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]{0,63}", values["db_name"]):
    raise SystemExit(1)
if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]{0,63}", values["db_user"]):
    raise SystemExit(1)
if values["operation"] != operation or values["site"] != site or values["safety_backup"] != safety:
    raise SystemExit(1)
if mode == "extract" and (values["db_name"] != db_name or values["db_user"] != db_user):
    raise SystemExit(1)
if hashlib.sha256(body.encode("utf-8")).hexdigest() != values["grant_sha256"]:
    raise SystemExit(1)
if not body.endswith("\n") or "\n\n" in body or "IDENTIFIED" in body.upper():
    raise SystemExit(1)
lines = body[:-1].split("\n")
if len(lines) < 2 or lines[-1] != "FLUSH PRIVILEGES;":
    raise SystemExit(1)
for line in lines[:-1]:
    if not line.startswith("GRANT ") or not line.endswith(";"):
        raise SystemExit(1)
    if ";" in line[:-1] or "--" in line or "\\" in line or "IDENTIFIED" in line.upper():
        raise SystemExit(1)
if mode == "extract":
    sys.stdout.buffer.write(body.encode("utf-8"))
PY
}
publish_grant_snapshot() {
  local body=$1 db=$2 user=$3 sha tmp
  [[ -f "$body" && ! -L "$body" ]] || return 1
  [[ ! -e "$GRANT_SNAPSHOT" && ! -L "$GRANT_SNAPSHOT" ]] || return 1
  [[ "$db" =~ ^[A-Za-z_][A-Za-z0-9_]{0,63}$ && "$user" =~ ^[A-Za-z_][A-Za-z0-9_]{0,63}$ ]] || return 1
  [[ -n "${OP[operation]}" && "${OP[site]}" == "$SITE" && -n "${OP[safety_backup]}" ]] || return 1
  [[ "${OP[operation]}" != *$'\n'* && "${OP[safety_backup]}" != *$'\n'* ]] || return 1
  sha=$(sha256sum -- "$body" | awk 'NR==1 { print $1 }') || return 1
  is_sha256 "$sha" || return 1
  tmp=$(mktemp "$GRANT_SNAPSHOT.tmp.XXXXXX") || return 1
  chmod 600 "$tmp" || { rm -f -- "$tmp"; return 1; }
  {
    printf 'operation=%s\n' "${OP[operation]}"
    printf 'site=%s\n' "$SITE"
    printf 'safety_backup=%s\n' "${OP[safety_backup]}"
    printf 'db_name=%s\n' "$db"
    printf 'db_user=%s\n' "$user"
    printf 'grant_sha256=%s\n' "$sha"
    printf 'BEGIN GRANTS\n'
    cat -- "$body"
  } > "$tmp" || { rm -f -- "$tmp"; return 1; }
  sync_file "$tmp"
  mv -f -- "$tmp" "$GRANT_SNAPSHOT" || { rm -f -- "$tmp"; return 1; }
  chmod 600 "$GRANT_SNAPSHOT" || return 1
  chown root:root "$GRANT_SNAPSHOT" || return 1
  sync_file "$GRANT_SNAPSHOT"
  sync_file "$STATE_DIR"
  grant_snapshot_valid extract "$db" "$user" >/dev/null || return 1
}
retire_grant_snapshot() {
  [[ ! -e "$GRANT_SNAPSHOT" && ! -L "$GRANT_SNAPSHOT" ]] && return 0
  case "${OP[status]}" in
    complete|rolled-back|recovered) ;;
    *) return 1 ;;
  esac
  grant_snapshot_valid binding || return 1
  rm -f -- "$GRANT_SNAPSHOT" || return 1
  sync_file "$STATE_DIR"
}
restore_sql() {
  local sql=$1 db user host grant outfile raw rc replay
  local -a hosts=()
  [[ -f "$sql" && ! -L "$sql" ]] || return 1
  assert_objects_restorable || return 1
  db=$(site_db_name) || return 1
  user=$(site_db_user) || return 1
  [[ -n "${OP[operation]}" && "${OP[site]}" == "$SITE" && -n "${OP[safety_backup]}" ]] || return 1
  [[ "${OP[operation]}" != *$'\n'* && "${OP[safety_backup]}" != *$'\n'* ]] || return 1
  if [[ -e "$GRANT_SNAPSHOT" || -L "$GRANT_SNAPSHOT" ]]; then
    replay=$(mktemp "$STATE_DIR/grant-replay.XXXXXX") || return 1
    chmod 600 "$replay" || { rm -f -- "$replay"; return 1; }
    if ! grant_snapshot_valid extract "$db" "$user" >"$replay"; then
      rm -f -- "$replay"
      return 1
    fi
  else
    # This capture runs only while MariaDB still has the original database grants.
    # IDENTIFIED clauses are removed. Grants on other databases are not replayed.
    # GRANT ALL is kept only when the captured statement already said so.
  outfile=$(mktemp "$STATE_DIR/db-hosts.XXXXXX")
  chmod 600 "$outfile"
  set +e
  mariadb --defaults-file="$MARIADB_CNF" --batch --raw --skip-column-names --default-character-set=utf8mb4 --execute="SELECT host FROM mysql.user WHERE user='${user}' ORDER BY host" >"$outfile"
  rc=$?
  set -e
  [[ "$rc" -eq 0 ]] || { rm -f -- "$outfile"; return 1; }
  while IFS= read -r host || [[ -n "$host" ]]; do
    [[ -n "$host" ]] || continue
    [[ "$host" =~ ^[A-Za-z0-9_.:%-]{1,255}$ ]] || { rm -f -- "$outfile"; return 1; }
    hosts+=("$host")
  done < "$outfile"
  rm -f -- "$outfile"
  [[ "${#hosts[@]}" -ge 1 ]] || return 1
  # These /run files are scratch. The sanitized statements are copied to the durable snapshot and synced before DROP DATABASE.
  # Only privileges on this site database are replayed. Global grants are not changed.
  # IDENTIFIED clauses are discarded so the account password is not rewritten.
  # GRANT ALL is replayed only when the captured statement already said so.
  grant=$(mktemp "$RUN_DIR/db-grant.XXXXXX")
  chmod 600 "$grant"
  add_plaintext "$grant" || { rm -f -- "$grant"; return 1; }
  for host in "${hosts[@]}"; do
    raw=$(mktemp "$RUN_DIR/db-grants-raw.XXXXXX")
    chmod 600 "$raw"
    add_plaintext "$raw" || { rm -f -- "$raw"; return 1; }
    if ! mariadb --defaults-file="$MARIADB_CNF" --batch --raw --skip-column-names --default-character-set=utf8mb4 --execute="SHOW GRANTS FOR '${user}'@'${host}'" >"$raw"; then
      rm -f -- "$raw"
      drop_plaintext "$raw" || true
      return 1
    fi
    if ! python3 - "$db" "$user" "$host" "$raw" >>"$grant" <<'PY'
import re, sys
schema, user, host, raw_path = sys.argv[1:]
if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]{0,63}", schema):
    raise SystemExit(1)
if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]{0,63}", user):
    raise SystemExit(1)
if not re.fullmatch(r"[A-Za-z0-9_.:%-]{1,255}", host):
    raise SystemExit(1)
def read_ident(text):
    if text.startswith("`"):
        out = []
        index = 1
        while index < len(text):
            if text[index] == "`":
                if index + 1 < len(text) and text[index + 1] == "`":
                    out.append("`")
                    index += 2
                    continue
                return "".join(out), text[index + 1:]
            out.append(text[index])
            index += 1
        raise SystemExit(1)
    match = re.match(r"[A-Za-z0-9_]+", text)
    if not match:
        raise SystemExit(1)
    return match.group(0), text[len(match.group(0)):]
def quote_ident(name):
    return "`" + name.replace("`", "``") + "`"
def object_sql(obj):
    if obj == "*.*":
        return None
    name, rest = read_ident(obj)
    if not rest.startswith("."):
        raise SystemExit(1)
    rest = rest[1:]
    if rest == "*":
        if name != schema:
            return None
        return quote_ident(schema) + ".*"
    table, rest = read_ident(rest)
    if rest != "":
        raise SystemExit(1)
    if name != schema:
        return None
    return quote_ident(schema) + "." + quote_ident(table)
with_re = re.compile(r"(?i)^(?:GRANT\s+OPTION|MAX_QUERIES_PER_HOUR\s+\d+|MAX_UPDATES_PER_HOUR\s+\d+|MAX_CONNECTIONS_PER_HOUR\s+\d+|MAX_USER_CONNECTIONS\s+\d+)(?:\s+(?:GRANT\s+OPTION|MAX_QUERIES_PER_HOUR\s+\d+|MAX_UPDATES_PER_HOUR\s+\d+|MAX_CONNECTIONS_PER_HOUR\s+\d+|MAX_USER_CONNECTIONS\s+\d+))*$")
grant_re = re.compile(r"(?is)^GRANT\s+(.+?)\s+ON\s+(?:(TABLE|FUNCTION|PROCEDURE)\s+)?(\S+)\s+TO\s+(.+)$")
statements = []
for raw_line in open(raw_path, encoding="utf-8"):
    line = raw_line.strip()
    if not line:
        continue
    if line.endswith(";"):
        line = line[:-1].rstrip()
    if ";" in line or "\x00" in line:
        raise SystemExit(1)
    match = grant_re.match(line)
    if not match:
        raise SystemExit(1)
    priv, kind, obj, rest = match.groups()
    if re.search(r"(?i)\sON\s", priv):
        raise SystemExit(1)
    rest = re.sub(r"(?is)\s+IDENTIFIED\b.*?(?=(\s+WITH\b)|$)", "", rest, count=1)
    with_sql = ""
    with_match = re.search(r"(?is)\s+WITH\s+(.+)$", rest)
    if with_match:
        clause = " ".join(with_match.group(1).split())
        if not with_re.fullmatch(clause):
            raise SystemExit(1)
        with_sql = " WITH " + clause
    target = object_sql(obj)
    if target is None:
        continue
    priv_sql = " ".join(priv.split())
    if priv_sql == "" or ";" in priv_sql or "\\" in priv_sql:
        raise SystemExit(1)
    kind_sql = (kind.upper() + " ") if kind else ""
    statements.append("GRANT " + priv_sql + " ON " + kind_sql + target + " TO '" + user + "'@'" + host + "'" + with_sql + ";")
sys.stdout.write("".join(line + "\n" for line in statements))
PY
    then
      rm -f -- "$raw"
      drop_plaintext "$raw" || true
      return 1
    fi
    rm -f -- "$raw" || return 1
    drop_plaintext "$raw" || return 1
  done
  if [[ ! -s "$grant" ]] || grep -q -i 'IDENTIFIED' "$grant"; then
    rm -f -- "$grant"
    drop_plaintext "$grant" || true
    return 1
  fi
  printf 'FLUSH PRIVILEGES;\n' >> "$grant"
    if ! publish_grant_snapshot "$grant" "$db" "$user"; then
      rm -f -- "$grant"
      drop_plaintext "$grant" || true
      return 1
    fi
    rm -f -- "$grant" || return 1
    drop_plaintext "$grant" || return 1
    replay=$(mktemp "$STATE_DIR/grant-replay.XXXXXX") || return 1
    chmod 600 "$replay" || { rm -f -- "$replay"; return 1; }
    if ! grant_snapshot_valid extract "$db" "$user" >"$replay"; then
      rm -f -- "$replay"
      return 1
    fi
  fi
  [[ -s "$replay" ]] || { rm -f -- "$replay"; return 1; }
  if grep -q -i 'IDENTIFIED' "$replay"; then
    rm -f -- "$replay"
    return 1
  fi
  sync_file "$GRANT_SNAPSHOT"
  sync_file "$STATE_DIR"
  mariadb --defaults-file="$MARIADB_CNF" --batch --skip-column-names --default-character-set=utf8mb4 --execute="DROP DATABASE IF EXISTS \`$db\`; CREATE DATABASE \`$db\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;" || { rm -f -- "$replay"; return 1; }
  gzip -cd -- "$sql" | python3 -c '
import re, sys
sandbox = re.compile(br"/\*M?!999999- enable the sandbox mode \*/")
definer = re.compile(br"/\*![0-9]* DEFINER=[^ ]* SQL SECURITY DEFINER \*/")
while True:
    line = sys.stdin.buffer.readline()
    if not line:
        break
    if sandbox.search(line) or definer.search(line):
        continue
    sys.stdout.buffer.write(line)
' | mariadb --defaults-file="$MARIADB_CNF" --batch --binary-mode --one-database --default-character-set=utf8mb4 --database="$db" || { rm -f -- "$replay"; return 1; }
  mariadb --defaults-file="$MARIADB_CNF" --batch --binary-mode --default-character-set=utf8mb4 < "$replay" || { rm -f -- "$replay"; return 1; }
  rm -f -- "$replay" || return 1
}
# Restored ownership is the bench user and its group.
# setuid, setgid, and sticky bits are never applied.
# Public directories are 0755 and public files are 0644 so the web server can read them.
# Private directories are 0750 and private files are 0640.
# Modes stored in the archive are ignored, including other-write.
install_site_files() {
  local public_tar=$1 private_tar=$2
  python3 - "$public_tar" "$private_tar" "$PUBLIC_FILES" "$PRIVATE_FILES" "$BENCH_USER" <<'PY'
import os, posixpath, pwd, sys, tarfile
public_tar, private_tar, public_root, private_root, bench_user = sys.argv[1:]
def files_rel(member_name, kind):
    rel = posixpath.normpath(member_name)
    if rel.startswith("./"):
        rel = rel[2:]
    key = "public" if kind == "public" else "private"
    parts = rel.split("/")
    for index in range(len(parts) - 1):
        if parts[index] == key and parts[index + 1] == "files":
            rest = parts[index + 2:]
            if not rest or any(part in ("", ".", "..") for part in rest):
                raise SystemExit(1)
            return "/".join(rest)
    raise SystemExit(1)
def plan(path, root, kind):
    if os.path.islink(path) or not os.path.isfile(path) or os.path.islink(root) or not os.path.isdir(root):
        raise SystemExit(1)
    entries = []
    seen = set()
    with tarfile.open(path, "r:") as handle:
        for member in handle.getmembers():
            name = posixpath.normpath(member.name)
            if name.startswith("/") or name == ".." or name.startswith("../") or any(part in ("..", "") for part in name.split("/")):
                raise SystemExit(1)
            if member.issym() or member.islnk() or member.ischr() or member.isblk() or member.isfifo():
                raise SystemExit(1)
            if member.isdir():
                continue
            if not member.isfile():
                raise SystemExit(1)
            rel = files_rel(member.name, kind)
            if rel in seen:
                raise SystemExit(1)
            seen.add(rel)
            entries.append((member, rel))
    return entries
def clear_tree(root):
    for dirpath, dirnames, filenames in os.walk(root, topdown=False, followlinks=False):
        for name in filenames:
            path = os.path.join(dirpath, name)
            if os.path.islink(path) or not os.path.isfile(path):
                raise SystemExit(1)
            os.remove(path)
        for name in dirnames:
            path = os.path.join(dirpath, name)
            if os.path.islink(path) or not os.path.isdir(path):
                raise SystemExit(1)
            os.rmdir(path)
def destination(root, rel):
    current = root
    root_real = os.path.realpath(root)
    for part in rel.split("/"):
        if part in ("", ".", ".."):
            raise SystemExit(1)
        current = os.path.join(current, part)
        if os.path.islink(current):
            raise SystemExit(1)
    parent = os.path.dirname(current)
    parent_real = os.path.realpath(parent)
    if parent_real != root_real and not parent_real.startswith(root_real + os.sep):
        raise SystemExit(1)
    return current
def policy_mode(kind, is_dir):
    if kind == "public":
        return 0o755 if is_dir else 0o644
    if kind == "private":
        return 0o750 if is_dir else 0o640
    raise SystemExit(1)
def extract(path, root, entries, kind):
    user = pwd.getpwnam(bench_user)
    os.chmod(root, policy_mode(kind, True))
    os.chown(root, user.pw_uid, user.pw_gid)
    with tarfile.open(path, "r:") as handle:
        for member, rel in entries:
            target = destination(root, rel)
            parent = os.path.dirname(target)
            nested = parent
            made = []
            while not os.path.isdir(nested):
                made.append(nested)
                nested = os.path.dirname(nested)
            for directory in reversed(made):
                os.mkdir(directory, policy_mode(kind, True))
                os.chmod(directory, policy_mode(kind, True))
                os.chown(directory, user.pw_uid, user.pw_gid)
            source = handle.extractfile(member)
            if source is None:
                raise SystemExit(1)
            flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0)
            fd = os.open(target, flags, policy_mode(kind, False))
            try:
                while True:
                    chunk = source.read(1024 * 1024)
                    if not chunk:
                        break
                    os.write(fd, chunk)
            finally:
                os.close(fd)
            os.chmod(target, policy_mode(kind, False))
            os.chown(target, user.pw_uid, user.pw_gid)
plans = (
    (public_tar, public_root, "public", plan(public_tar, public_root, "public")),
    (private_tar, private_root, "private", plan(private_tar, private_root, "private")),
)
for path, root, kind, entries in plans:
    clear_tree(root)
    extract(path, root, entries, kind)
PY
}
apply_restore() {
  local record=$1 age work prefix before owner group mode saved user sql public private selected_public selected_private
  validate_backup_record "$record" || return 1
  age=$(record_get "$record" age_file) || return 1
  [[ -f "$age" && ! -L "$age" && "$(stat -c '%U' "$age")" == "root" && "$(stat -c '%h' "$age")" == "1" && "$(stat -c '%F' "$age")" == "regular file" ]] || return 1
  [[ "$(sha256sum -- "$age" | awk '{ print $1 }')" == "$(record_get "$record" age_sha256)" ]] || return 1
  prefix=$(record_get "$record" snapshot_prefix) || return 1
  work=$RUN_DIR/restore-$(date -u +%Y%m%dT%H%M%S%NZ)
  add_plaintext "$work" || return 1
  install -d -m 700 "$work" "$work/files" || return 1
  add_plaintext "$work/files" || return 1
  saved=$work/site_config.before
  cp -- "$SITE_CONFIG" "$saved" || return 1
  chown root:root "$saved"
  chmod 600 "$saved"
  add_plaintext "$saved" || return 1
  add_plaintext "$work/archive.tar" || return 1
  age -d -i "$AGE_IDENTITY" -o "$work/archive.tar" "$age" || return 1
  manifest_out=$(python3 - "$work/archive.tar" "$work/files" "$prefix" <<'PY'
import gzip, hashlib, os, posixpath, re, sys, tarfile
archive, dest, prefix = sys.argv[1:]
allowed = [prefix + "-database.sql.gz", prefix + "-site_config_backup.json", prefix + "-files.tar", prefix + "-private-files.tar"]
with tarfile.open(archive, "r:") as handle:
    members = handle.getmembers()
    names = []
    for member in members:
        name = member.name
        if name.startswith("/") or "\\" in name or any(part in ("..", "") for part in posixpath.normpath(name).split("/")):
            raise SystemExit(1)
        if member.issym() or member.islnk() or member.ischr() or member.isblk() or member.isfifo() or not member.isfile():
            raise SystemExit(1)
        base = posixpath.basename(name)
        if base not in allowed or name != base:
            raise SystemExit(1)
        names.append(base)
        target = os.path.join(dest, base)
        if os.path.dirname(target) != dest:
            raise SystemExit(1)
        source = handle.extractfile(member)
        if source is None:
            raise SystemExit(1)
        with open(target, "wb") as output:
            while True:
                chunk = source.read(1024 * 1024)
                if not chunk:
                    break
                output.write(chunk)
        os.chmod(target, 0o600)
    if sorted(names) != sorted(allowed):
        raise SystemExit(1)
def files_rel(member_name, kind):
    rel = posixpath.normpath(member_name)
    if rel.startswith("./"):
        rel = rel[2:]
    key = "public" if kind == "public" else "private"
    parts = rel.split("/")
    for index in range(len(parts) - 1):
        if parts[index] == key and parts[index + 1] == "files":
            rest = parts[index + 2:]
            if not rest or any(part in ("", ".", "..") for part in rest):
                raise SystemExit(1)
            return "/".join(rest)
    raise SystemExit(1)
def manifest(path, kind):
    digest = hashlib.sha256()
    seen = set()
    with tarfile.open(path, "r:") as handle:
        files = []
        for member in handle.getmembers():
            name = posixpath.normpath(member.name)
            if name.startswith("/") or name == ".." or name.startswith("../") or any(part in ("..", "") for part in name.split("/")):
                raise SystemExit(1)
            if member.issym() or member.islnk() or member.ischr() or member.isblk() or member.isfifo():
                raise SystemExit(1)
            if member.isdir():
                continue
            if not member.isfile():
                raise SystemExit(1)
            rel = files_rel(member.name, kind)
            if rel in seen:
                raise SystemExit(1)
            seen.add(rel)
            files.append((rel, member))
        for rel, member in sorted(files, key=lambda item: item[0]):
            digest.update(b"F\0")
            digest.update(rel.encode())
            digest.update(b"\0")
            source = handle.extractfile(member)
            if source is None:
                raise SystemExit(1)
            while True:
                chunk = source.read(1024 * 1024)
                if not chunk:
                    break
                digest.update(chunk)
            digest.update(b"\0")
    return digest.hexdigest()
sql_path = os.path.join(dest, prefix + "-database.sql.gz")
names = []
with gzip.open(sql_path, "rt", encoding="utf-8", errors="strict") as handle:
    for line in handle:
        if re.search(r"INTO\s+OUTFILE|LOAD_FILE\s*\(|LOAD\s+DATA", line, re.I):
            raise SystemExit(1)
        match = re.match(r"CREATE TABLE\s+(?:IF NOT EXISTS\s+)?(`(?:``|[^`])+`|[A-Za-z0-9_]+)\s*\(", line, re.I)
        if not match:
            continue
        token = match.group(1)
        if token.startswith("`"):
            token = token[1:-1].replace("``", "`")
        names.append(token)
with open(os.path.join(dest, "tables.txt"), "w", encoding="utf-8") as handle:
    for token in sorted(set(names)):
        handle.write(token + "\n")
print(manifest(os.path.join(dest, prefix + "-files.tar"), "public"))
print(manifest(os.path.join(dest, prefix + "-private-files.tar"), "private"))
PY
) || return 1
  selected_public=$(printf '%s\n' "$manifest_out" | sed -n '1p')
  selected_private=$(printf '%s\n' "$manifest_out" | sed -n '2p')
  is_sha256 "$selected_public" || return 1
  is_sha256 "$selected_private" || return 1
  printf '%s\n' "$selected_public" > "$work/files/public.sha"
  printf '%s\n' "$selected_private" > "$work/files/private.sha"
  rm -f -- "$work/archive.tar"
  drop_plaintext "$work/archive.tar" || return 1
  chown -R "$BENCH_USER:$BENCH_USER" "$work" || return 1
  sql=$work/files/$prefix-database.sql.gz
  public=$work/files/$prefix-files.tar
  private=$work/files/$prefix-private-files.tar
  gzip -t -- "$sql" || return 1
  before=$(config_sha) || return 1
  owner=$(stat -c '%U' "$SITE_CONFIG")
  group=$(stat -c '%G' "$SITE_CONFIG")
  mode=$(stat -c '%a' "$SITE_CONFIG")
  restore_sql "$sql" || return 1
  install_site_files "$public" "$private" || return 1
  cp -- "$saved" "$SITE_CONFIG" || return 1
  chown "$owner:$group" "$SITE_CONFIG" || return 1
  chmod "$mode" "$SITE_CONFIG" || return 1
  [[ "$(config_sha)" == "$before" ]] || return 1
  assert_database_readable || return 1
  live_tables > "$work/files/live-tables.txt" || return 1
  cmp -s "$work/files/tables.txt" "$work/files/live-tables.txt" || return 1
  [[ "$(files_manifest "$PUBLIC_FILES")" == "$selected_public" ]] || return 1
  [[ "$(files_manifest "$PRIVATE_FILES")" == "$selected_private" ]] || return 1
}
verify_saved_state() {
  local live
  [[ "$(git_head "$APP_DIR")" == "${OP[from_commit]}" ]] || return 1
  if [[ -n "${OP[safety_backup]}" ]]; then
    [[ "$(git_head "$FRAPPE_DIR")" == "$(record_get "${OP[safety_backup]}" frappe_commit)" ]] || return 1
    [[ "$(git_head "$ERPNEXT_DIR")" == "$(record_get "${OP[safety_backup]}" erpnext_commit)" ]] || return 1
  fi
  if [[ -n "${OP[config_sha256]}" ]]; then is_sha256 "${OP[config_sha256]}" || return 1; [[ "$(config_sha)" == "${OP[config_sha256]}" ]] || return 1; fi
  if [[ "${OP[database_changed]}" == "1" || -n "${OP[db_fingerprint]}" ]]; then
    is_sha256 "${OP[db_fingerprint]}" || return 1
    is_sha256 "${OP[public_files_sha256]}" || return 1
    is_sha256 "${OP[private_files_sha256]}" || return 1
    live=$(db_fingerprint) || return 1
    [[ "$live" == "${OP[db_fingerprint]}" ]] || return 1
    [[ "$(files_manifest "$PUBLIC_FILES")" == "${OP[public_files_sha256]}" ]] || return 1
    [[ "$(files_manifest "$PRIVATE_FILES")" == "${OP[private_files_sha256]}" ]] || return 1
  fi
}
verify_heads() {
  [[ "$(git_head "$APP_DIR")" == "${OP[from_commit]}" ]] || return 1
  if [[ -n "${OP[safety_backup]}" ]]; then
    [[ "$(git_head "$FRAPPE_DIR")" == "$(record_get "${OP[safety_backup]}" frappe_commit)" ]] || return 1
    [[ "$(git_head "$ERPNEXT_DIR")" == "$(record_get "${OP[safety_backup]}" erpnext_commit)" ]] || return 1
  fi
  if [[ -n "${OP[config_sha256]}" ]]; then
    is_sha256 "${OP[config_sha256]}" || return 1
    [[ "$(config_sha)" == "${OP[config_sha256]}" ]] || return 1
  fi
}
checkout_from_commit() {
  assert_objects_restorable || return 1
  if [[ "$(git_head "$APP_DIR")" != "${OP[from_commit]}" ]]; then
    git_app checkout --detach "${OP[from_commit]}" || return 1
  fi
  [[ "$(git_head "$APP_DIR")" == "${OP[from_commit]}" ]] || return 1
  if [[ -n "${OP[safety_backup]}" ]]; then
    [[ "$(git_head "$FRAPPE_DIR")" == "$(record_get "${OP[safety_backup]}" frappe_commit)" ]] || return 1
    [[ "$(git_head "$ERPNEXT_DIR")" == "$(record_get "${OP[safety_backup]}" erpnext_commit)" ]] || return 1
  fi
}
recover_site() {
  local finish=0 need_code=0 need_db=0
  recovering=1
  load_op || { recovering=0; return 1; }
  [[ "${OP[operation]}" == "rollback" || "${OP[operation]}" == "deploy" ]] || { recovering=0; return 1; }
  [[ "${OP[from_commit]}" == "$TARGET" ]] || { recovering=0; return 1; }
  [[ "${OP[from_commit]}" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]] || { recovering=0; return 1; }
  if [[ "${OP[operation]}" == "rollback" && "${OP[status]}" == "in-progress" ]]; then finish=1; fi
  if [[ "$finish" == "1" || "${OP[code_changed]}" == "1" ]]; then need_code=1; fi
  if [[ "$finish" == "1" || "${OP[database_changed]}" == "1" ]]; then need_db=1; fi
  if [[ "$need_db" == "1" ]]; then need_code=1; fi
  if [[ "$need_code" == "0" && "$(git_head "$APP_DIR")" != "${OP[from_commit]}" ]]; then
    fail_closed "code-recovery-failed" || true
    recovering=0
    return 1
  fi
  if [[ "$need_code" == "1" || "$need_db" == "1" || "${OP[maintenance]}" == "1" ]]; then
    if ! maintenance_is on; then enable_maintenance || { fail_closed "maintenance-clear-failed" || true; recovering=0; return 1; }; fi
    stop_workers recover || { fail_closed "worker-restart-failed" || true; recovering=0; return 1; }
  fi
  if [[ "$need_code" == "1" ]]; then
    checkout_from_commit || { fail_closed "code-recovery-failed" || true; recovering=0; return 1; }
  fi
  if [[ "$need_db" == "1" ]]; then
    is_sha256 "${OP[db_fingerprint]}" || { fail_closed "database-recovery-failed" || true; recovering=0; return 1; }
    is_sha256 "${OP[public_files_sha256]}" || { fail_closed "database-recovery-failed" || true; recovering=0; return 1; }
    is_sha256 "${OP[private_files_sha256]}" || { fail_closed "database-recovery-failed" || true; recovering=0; return 1; }
    is_sha256 "${OP[config_sha256]}" || { fail_closed "database-recovery-failed" || true; recovering=0; return 1; }
    validate_backup_record "${OP[safety_backup]}" || { fail_closed "database-recovery-failed" || true; recovering=0; return 1; }
    apply_restore "${OP[safety_backup]}" || { fail_closed "database-recovery-failed" || true; recovering=0; return 1; }
    verify_saved_state || { fail_closed "database-recovery-failed" || true; recovering=0; return 1; }
  fi
  if [[ "$need_code" == "1" || "$need_db" == "1" ]]; then
    build_app || { fail_closed "code-recovery-failed" || true; recovering=0; return 1; }
    if ! verify_saved_state; then
      OP[database_changed]=1
      OP[phase]=database-restore
      flush_op || { fail_closed "database-recovery-failed" || true; recovering=0; return 1; }
      validate_backup_record "${OP[safety_backup]}" || { fail_closed "database-recovery-failed" || true; recovering=0; return 1; }
      apply_restore "${OP[safety_backup]}" || { fail_closed "database-recovery-failed" || true; recovering=0; return 1; }
      verify_saved_state || { fail_closed "database-recovery-failed" || true; recovering=0; return 1; }
    fi
    OP[phase]=verified
    flush_op || { fail_closed "database-recovery-failed" || true; recovering=0; return 1; }
  fi
  if [[ "${OP[maintenance]}" == "1" || "$need_code" == "1" || "$need_db" == "1" ]]; then
    restart_front || { fail_closed "worker-restart-failed" || true; recovering=0; return 1; }
    start_intended || { fail_closed "worker-restart-failed" || true; recovering=0; return 1; }
    verify_supervisor_restored || { fail_closed "worker-restart-failed" || true; recovering=0; return 1; }
    clear_maintenance || { fail_closed "maintenance-clear-failed" || true; recovering=0; return 1; }
    maintenance_is off || { fail_closed "maintenance-clear-failed" || true; recovering=0; return 1; }
    verify_supervisor_restored || { fail_closed "worker-restart-failed" || true; recovering=0; return 1; }
    verify_heads || { fail_closed "code-recovery-failed" || true; recovering=0; return 1; }
  fi
  cleanup_plaintext || { printf '%s\n' "cleanup-failed" >&2; OP[status]=needs-recovery; flush_op || true; recovering=0; return 1; }
  [[ ! -e "$ATTEMPT_RECORD" && ! -s "$PLAINTEXT_LIST" ]] || { printf '%s\n' "cleanup-failed" >&2; OP[status]=needs-recovery; flush_op || true; recovering=0; return 1; }
  OP[status]=recovered
  OP[phase]=recovered
  OP[code_changed]=0
  OP[database_changed]=0
  OP[maintenance]=0
  OP[hold_maintenance]=0
  flush_op || { recovering=0; return 1; }
  retire_grant_snapshot || { recovering=0; return 1; }
  recovering=0
}
on_exit() {
  local status=$1
  trap - EXIT
  if [[ "$finished" -eq 1 && "$status" -eq 0 ]]; then exit 0; fi
  if [[ "$skip_recovery" -eq 1 || "$work_started" -ne 1 ]]; then exit "$status"; fi
  if [[ "$recovering" -eq 1 ]]; then printf '%s\n' "recovery-failed" >&2; exit 1; fi
  load_op || true
  if [[ "${OP[status]:-}" == "complete" || "${OP[status]:-}" == "rolled-back" || "${OP[status]:-}" == "recovered" ]]; then exit 1; fi
  if recover_site; then printf '%s\n' "operation-failed recovery-finished" >&2
  else printf '%s\n' "recovery-failed" >&2
  fi
  exit 1
}
main() {
  local previous frappe_commit erpnext_commit
  trap 'on_exit $?' EXIT
  require_runtime
  acquire_lock
  reconcile_mdl_instrument
  assert_architecture
  [[ "${1:-}" == "--confirm" && -n "${2:-}" ]] || die "usage: qa-rollback.sh --confirm <commit>"
  resolve_confirm "$2"
  [[ ! -s "$PLAINTEXT_LIST" && ! -f "$ATTEMPT_RECORD" ]] || die "backup-partial-present"
  if [[ ! -f "$OP_RECORD" && ( -e "$GRANT_SNAPSHOT" || -L "$GRANT_SNAPSHOT" ) ]]; then
    die "grant snapshot is not bound to an operation record"
  fi
  [[ -f "$OP_RECORD" ]] || die "there is no operation record to roll back"
  load_op || die "operation record is unreadable"
  [[ "${OP[from_commit]}" == "$TARGET" ]] || die "confirm commit does not match the recorded previous commit"
  case "${OP[status]}" in
    prepared)
      [[ "${OP[operation]}" == "deploy" && "${OP[code_changed]}" == "0" && "${OP[database_changed]}" == "0" && "${OP[maintenance]}" == "0" ]] || die "prepared operation does not match the site"
      [[ "$(git_head "$APP_DIR")" == "$TARGET" ]] || die "prepared operation does not match the site"
      maintenance_is off || die "prepared operation does not match the site"
      OP[status]=recovered
      OP[phase]=unchanged
      flush_op
      retire_grant_snapshot || die "grant snapshot was not removed"
      skip_recovery=1
      printf '%s\n' "rollback-not-needed" >&2
      exit 1
      ;;
    in-progress|needs-recovery)
      [[ "${OP[operation]}" == "rollback" || "${OP[operation]}" == "deploy" ]] || die "an unfinished site operation is recorded"
      work_started=1
      if recover_site; then skip_recovery=1; printf '%s\n' "recovery-finished" >&2; exit 1; fi
      skip_recovery=1
      printf '%s\n' "recovery-failed" >&2
      exit 1
      ;;
    complete)
      [[ "${OP[operation]}" == "deploy" ]] || die "only a completed deploy can be rolled back"
      [[ "$(git_head "$APP_DIR")" == "${OP[to_commit]}" ]] || die "qa checkout is not the recorded deploy commit"
      previous=${OP[safety_backup]}
      validate_backup_record "$previous" || die "deploy safety backup cannot be restored"
      [[ "$(record_get "$previous" instacertify_commit)" == "$TARGET" ]] || die "safety backup does not match the previous commit"
      [[ "$(record_get "$previous" frappe_commit)" == "$(git_head "$FRAPPE_DIR")" ]] || die "frappe commit moved since the safety backup"
      [[ "$(record_get "$previous" erpnext_commit)" == "$(git_head "$ERPNEXT_DIR")" ]] || die "erpnext commit moved since the safety backup"
      is_sha256 "${OP[db_fingerprint]}" || die "original database fingerprint is absent"
      is_sha256 "${OP[public_files_sha256]}" || die "original public file fingerprint is absent"
      is_sha256 "${OP[private_files_sha256]}" || die "original private file fingerprint is absent"
      is_sha256 "${OP[config_sha256]}" || die "original config fingerprint is absent"
      assert_objects_restorable || die "procedures, functions, or events cannot be restored"
      retire_grant_snapshot || die "grant snapshot was not removed"
      require_program_roles || die "supervisor programs are not all running"
      frappe_commit=$(git_head "$FRAPPE_DIR")
      erpnext_commit=$(git_head "$ERPNEXT_DIR")
      OP[operation]=rollback
      OP[status]=in-progress
      OP[phase]=maintenance
      OP[restore_backup]=$previous
      OP[code_changed]=0
      OP[database_changed]=0
      OP[hold_maintenance]=0
      OP[maintenance]=1
      flush_op
      append_history
      work_started=1
      sudo -u "$BENCH_USER" -H --chdir="$BENCH" "$BENCH/env/bin/bench" --site "$SITE" set-config allow_reads_during_maintenance 0
      sudo -u "$BENCH_USER" -H --chdir="$BENCH" "$BENCH/env/bin/bench" --site "$SITE" set-config maintenance_mode 1
      maintenance_is on
      stop_workers initial
      assert_objects_restorable || die "procedures, functions, or events cannot be restored"
      OP[code_changed]=1
      OP[phase]=code-checkout
      flush_op
      assert_objects_restorable || die "procedures, functions, or events cannot be restored"
      git_app checkout --detach "$TARGET"
      [[ "$(git_head "$APP_DIR")" == "$TARGET" ]] || die "rollback checkout did not verify"
      [[ "$(git_head "$FRAPPE_DIR")" == "$frappe_commit" && "$(git_head "$ERPNEXT_DIR")" == "$erpnext_commit" ]] || die "core checkout changed"
      OP[database_changed]=1
      OP[phase]=database-restore
      flush_op
      apply_restore "$previous" || die "safety backup restore failed"
      verify_saved_state || die "rolled-back state did not verify"
      build_app
      if ! verify_saved_state; then
        OP[database_changed]=1
        OP[phase]=database-restore
        flush_op
        apply_restore "$previous" || die "safety backup restore failed"
        verify_saved_state || die "rolled-back state did not verify after build"
      fi
      OP[phase]=verified
      flush_op
      restart_front
      start_intended
      verify_supervisor_restored
      clear_maintenance
      maintenance_is off
      verify_supervisor_restored
      [[ "$(git_head "$APP_DIR")" == "$TARGET" ]] || die "rollback checkout did not remain in place"
      verify_heads
      cleanup_plaintext
      OP[status]=rolled-back
      OP[phase]=complete
      OP[code_changed]=0
      OP[database_changed]=0
      OP[maintenance]=0
      OP[hold_maintenance]=0
      flush_op
      retire_grant_snapshot || die "grant snapshot was not removed"
      append_history
      printf 'rollback-ok %s\n' "$TARGET"
      finished=1
      ;;
    rolled-back|recovered)
      retire_grant_snapshot || die "grant snapshot was not removed"
      die "the recorded operation is already closed"
      ;;
    *)
      die "the recorded operation cannot be rolled back"
      ;;
  esac
}
main "$@"
