# Shared helpers for scripts/device-test. Source it; do not run it.
#
# Environment:
#   DEVICE_LOCK  optional path to a device-lock tool. When set, every TV session runs under
#                `$DEVICE_LOCK exec --device <tv> --holder <name> -- ...`, and the `tvctl` next to it
#                wraps devicectl. Unset: devicectl is called directly (one person, one TV).
#   DEVICE_LOCK_WAIT_SEC  how long to wait for a busy TV (default 3600).
#   DEVICE_LOCK_PRIORITY  queue priority passed to the lock (run-all uses `soak` for the soak tier when unset).
#   BUILD_SLOT            optional path to a local build-slot coordinator script (default:
#                         ~/.config/pm/bin/build-slot.mjs if present). When present, heavy xcodebuild and swift
#                         build steps acquire a build slot and cap parallel jobs (`BUILD_SLOT_JOBS`, default 4).
#                         Unset/absent: commands run directly as a clean no-op.
#   PM_SLOT_CLASS         queue class passed to BUILD_SLOT (default: candidate).
#   CHROME                Chrome binary for the browser reference (default: /Applications/Google Chrome.app).

DT_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
DT_INITIAL_PWD=$PWD
DT_TOOL="$DT_ROOT/Tools/DeviceTest"
DT_MANIFEST="$DT_TOOL/scenes.json"
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}

dt_die() { echo "error: $*" >&2; exit 2; }

# devicectl, through tvctl when a device lock is configured.
dt_devicectl() {
  if [[ -n "${DEVICE_LOCK:-}" ]]; then "$(dirname "$DEVICE_LOCK")/tvctl" "$@"; else xcrun devicectl "$@"; fi
}

# Runs "$@" holding <tv>'s lock when a device lock is configured. Under an `any-<class>` lock request the TV that
# was taken is exported as DEVICE_LOCK_DEVICE.
dt_with_tv() {
  local tv=$1; shift
  if [[ -n "${DEVICE_LOCK:-}" ]]; then
    "$DEVICE_LOCK" exec --device "$tv" --holder "device-test-$$" --wait-sec "${DEVICE_LOCK_WAIT_SEC:-3600}" \
      ${DEVICE_LOCK_PRIORITY:+--priority "$DEVICE_LOCK_PRIORITY"} -- "$@"
  else
    DEVICE_LOCK_DEVICE=$tv "$@"
  fi
}

# Reads a value from scenes.json: dt_manifest 'm["soak"]["seconds"]'
dt_manifest() { /usr/bin/python3 -c "import json,sys; m=json.load(open(sys.argv[1])); print($1)" "$DT_MANIFEST"; }

# Builds Tools/DeviceTest's script bundle (npm ci on first use) and the comparison tool.
dt_build_js() {
  (cd "$DT_TOOL" && { [[ -d node_modules ]] || npm ci --silent; } && npm run -s build >/dev/null 2>&1) || dt_die "npm build failed in $DT_TOOL"
  mkdir -p "$DT_TOOL/build"
  if [[ ! -x "$DT_TOOL/build/golden-compare" || "$DT_TOOL/compare/golden-compare.swift" -nt "$DT_TOOL/build/golden-compare" ]]; then
    swiftc -O -o "$DT_TOOL/build/golden-compare" "$DT_TOOL/compare/golden-compare.swift" || dt_die "golden-compare failed to build"
  fi
}

# Resolves BUILD_SLOT against the caller's initial working directory so later `cd` calls do not bypass or retarget it.
dt_build_slot_path() {
  local raw=${BUILD_SLOT:-}
  if [[ -z "$raw" && -n "${HOME:-}" ]]; then
    raw="$HOME/.config/pm/bin/build-slot.mjs"
  fi
  [[ -n "$raw" ]] || return 0
  if [[ "$raw" == /* ]]; then
    printf '%s\n' "$raw"
  else
    printf '%s\n' "$DT_INITIAL_PWD/$raw"
  fi
}

# Runs a heavy build/test command through BUILD_SLOT when present (clean no-op otherwise).
dt_has_build_slot() {
  local slot
  slot=$(dt_build_slot_path)
  [[ -n "$slot" && -f "$slot" ]] && command -v node >/dev/null 2>&1
}

# True when already running inside an active build slot (via env flag or an ancestor coordinator process).
dt_in_build_slot() {
  local slot_base=$1 pid=${PPID:-} next comm comm_base args pre
  [[ -n "${PM_BUILD_SLOT_HELD:-}" ]] && return 0
  while [[ -n "$pid" && "$pid" =~ ^[0-9]+$ && "$pid" -gt 1 ]]; do
    comm=$(ps -o comm= -p "$pid" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' || true)
    comm_base=${comm##*/}
    if [[ "$comm_base" == "node" || "$comm_base" == "$slot_base" ]]; then
      args=$(ps -o args= -p "$pid" 2>/dev/null || true)
      pre=" ${args%% -- *} "
      case "$pre" in
        *"/$slot_base exec "*|*" $slot_base exec "*)
          case "$pre" in
            *" --pool build "*|*" --pool=build "*) return 0 ;;
          esac ;;
      esac
    fi
    next=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d '[:space:]' || true)
    [[ "$next" == "$pid" ]] && break
    pid=$next
  done
  return 1
}

dt_build_exec() {
  local slot wait_sec holder slot_class
  slot=$(dt_build_slot_path)
  if [[ -n "$slot" && -f "$slot" ]] && command -v node >/dev/null 2>&1 && ! dt_in_build_slot "$(basename "$slot")"; then
    wait_sec=${PM_SLOT_WAIT_SEC:-1800}
    [[ "$wait_sec" =~ ^[0-9]+$ ]] || dt_die "PM_SLOT_WAIT_SEC must be a non-negative integer: $wait_sec"
    holder=${PM_SLOT_HOLDER:-device-test-$$}
    slot_class=${PM_SLOT_CLASS:-candidate}
    PM_BUILD_SLOT_HELD=1 node "$slot" exec --pool=build \
      "--holder=$holder" \
      "--class=$slot_class" \
      "--wait-sec=$wait_sec" -- "$@"
  else
    "$@"
  fi
}

# Prints the parallel-jobs cap when build slotting is active (or BUILD_SLOT_JOBS is set), empty otherwise.
dt_build_jobs() {
  if [[ -n "${BUILD_SLOT_JOBS:-}" ]]; then
    [[ "$BUILD_SLOT_JOBS" =~ ^[1-9][0-9]*$ ]] || dt_die "BUILD_SLOT_JOBS must be a positive integer: $BUILD_SLOT_JOBS"
    printf '%s\n' "$BUILD_SLOT_JOBS"
  elif dt_has_build_slot; then
    printf '%s\n' 4
  fi
}

# dt_build_app <tool-dir> <derived-data> <log> → prints the .app path. Release, signed with tvos/Config/Local.xcconfig.
dt_build_app() {
  local tool=$1 dd=$2 log=$3 jobs jobs_args=()
  [[ -f "$tool/tvos/Config/Local.xcconfig" ]] || dt_die "no $tool/tvos/Config/Local.xcconfig: copy Local.xcconfig.example and set your DEVELOPMENT_TEAM, and BUNDLE_ID_PREFIX if needed (docs/guide/testing-on-apple-tv.md)"
  jobs=$(dt_build_jobs) || return $?
  [[ -n "$jobs" ]] && jobs_args=(-jobs "$jobs")
  dt_build_exec xcodebuild ${jobs_args[@]+"${jobs_args[@]}"} -project "$tool/tvos/DeviceTest.xcodeproj" -scheme DeviceTest -configuration Release \
    -destination 'generic/platform=tvOS' -derivedDataPath "$dd" -allowProvisioningUpdates build -quiet >"$log" 2>&1 \
    || dt_die "xcodebuild failed; see $log"
  echo "$dd/Build/Products/Release-appletvos/DeviceTest.app"
}

dt_bundle_id() { /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Info.plist"; }

# dt_device_info <tv> <out.json>: model, name and OS version from devicectl.
dt_device_info() {
  local tv=$1 out=$2 tmp
  tmp=$(mktemp)
  dt_devicectl device info details --device "$tv" --json-output "$tmp" >/dev/null 2>&1 || true
  /usr/bin/python3 - "$tmp" "$out" "$tv" <<'PY'
import json, sys
try: r = json.load(open(sys.argv[1])).get("result", {})
except Exception: r = {}
hw, dp = r.get("hardwareProperties", {}), r.get("deviceProperties", {})
json.dump({"requested": sys.argv[3], "name": dp.get("name"), "model": hw.get("productType"),
           "marketingName": hw.get("marketingName"), "os": dp.get("osVersionNumber"), "osBuild": dp.get("osBuildUpdate")},
          open(sys.argv[2], "w"))
PY
  rm -f "$tmp"
}

# dt_timeout <seconds> <command...>: runs a command (or function), sending it SIGTERM after <seconds>. macOS has
# no `timeout`.
dt_timeout() {
  local secs=$1; shift
  "$@" &
  local pid=$!
  # The watchdog kills its own sleep when cancelled, so no sleep outlives the command holding its output open.
  ( sleeper=""
    trap '[[ -n "$sleeper" ]] && kill "$sleeper" 2>/dev/null; exit 0' TERM
    sleep "$secs" & sleeper=$!
    wait "$sleeper"
    pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null ) &
  local watchdog=$! rc=0
  wait "$pid" || rc=$?
  kill -TERM "$watchdog" 2>/dev/null; wait "$watchdog" 2>/dev/null || true
  return $rc
}

# dt_launch <tv> <bundle-id> <timeout-s> <log> <app args...>: launch with console attached until the app exits.
dt_launch() {
  local tv=$1 id=$2 secs=$3 log=$4; shift 4
  dt_timeout "$secs" dt_devicectl device process launch --device "$tv" --console --terminate-existing "$id" -- "$@" >"$log" 2>&1 || true
}

# dt_fetch <tv> <bundle-id> <cache-file> <dest>: copy a file the app wrote to Library/Caches.
dt_fetch() {
  dt_devicectl device copy from --device "$1" --domain-type appDataContainer --domain-identifier "$2" \
    --source "Library/Caches/$3" --destination "$4" >/dev/null 2>&1
}

