# Shared helpers for scripts/device-test. Source it; do not run it.
#
# Environment:
#   DEVICE_LOCK  optional path to a device-lock tool. When set, every TV session runs under
#                `$DEVICE_LOCK exec --device <tv> --holder <name> -- ...`, and the `tvctl` next to it
#                wraps devicectl. Unset: devicectl is called directly (one person, one TV).
#   DEVICE_LOCK_WAIT_SEC  how long to wait for a busy TV (default 3600).
#   DEVICE_LOCK_PRIORITY  queue priority passed to the lock (run-all uses `soak` for the soak tier when unset).
#   CHROME       Chrome binary for the browser reference (default: /Applications/Google Chrome.app).

DT_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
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

# dt_build_app <tool-dir> <derived-data> <log> → prints the .app path. Release, signed with tvos/Config/Local.xcconfig.
dt_build_app() {
  local tool=$1 dd=$2 log=$3
  [[ -f "$tool/tvos/Config/Local.xcconfig" ]] || dt_die "no $tool/tvos/Config/Local.xcconfig: copy Local.xcconfig.example and set your DEVELOPMENT_TEAM, and BUNDLE_ID_PREFIX if needed (docs/guide/testing-on-apple-tv.md)"
  xcodebuild -project "$tool/tvos/DeviceTest.xcodeproj" -scheme DeviceTest -configuration Release \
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

