#!/usr/bin/env bash
set -euo pipefail

# Release-only Apple TV deploy template (never Debug -Onone).
# Supports plain game.js and erasable TypeScript game.ts. For game.ts, the app target must run
# CouchKitTypeScriptPlugin (Build Phases > Run Build Tool Plug-ins), which bundles game.js.
# Usage:
#   DEVICE_ID=<apple-tv-udid> SCHEME=<XcodeScheme> PROJECT=<App.xcodeproj> GAME_BUNDLE=<game.ts|game.js> ./deploy-tvos.sh
# Optional:
#   DEVICE_LOCK=<executable>          Run the whole deploy while holding a per-device lock, so two agents or
#                                     scripts never deploy to the same Apple TV at once. The executable must
#                                     support `held --device <id>` (exit 0 only when this process already
#                                     holds that device's lock) and `exec --device <id> --holder <name> --
#                                     <cmd...>` (run cmd holding the lock; exit non-zero without running it
#                                     when the device is unavailable). DEVICE_LOCK_HOLDER names the holder.
COUCHKIT_DIR="${COUCHKIT_DIR:-Packages/CouchKit}"
GAME_BUNDLE="${GAME_BUNDLE:?Set GAME_BUNDLE to your game.ts or game.js file}"
PROBES_FILE="${PROBES_FILE:-}"
PROJECT="${PROJECT:?Set PROJECT to your .xcodeproj path}"
SCHEME="${SCHEME:?Set SCHEME to your tvOS Xcode scheme}"
DEVICE_ID="${DEVICE_ID:?Set DEVICE_ID to your Apple TV hardware UDID (xcrun xctrace list devices)}"

if [ -n "${DEVICE_LOCK:-}" ] && ! "$DEVICE_LOCK" held --device "$DEVICE_ID" 2>/dev/null; then
  SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  exec "$DEVICE_LOCK" exec --device "$DEVICE_ID" --holder "${DEVICE_LOCK_HOLDER:-deploy-$$}" -- bash "$SELF" "$@"
fi

# Before each step that touches the TV: still ours, and not reserved since the deploy began.
recheck_device_lock() {
  if [ -n "${DEVICE_LOCK:-}" ]; then
    "$DEVICE_LOCK" held --device "$DEVICE_ID" || exit $?
  fi
}
DERIVED_DATA="${DERIVED_DATA:-/tmp/${SCHEME}-ReleaseDD}"
SNAPSHOT_DIR="${SNAPSHOT_DIR:-/tmp/tvos-snapshots}"

case "$GAME_BUNDLE" in
  *.ts|*.mts|*.cts)
    echo "== 0. Statically validating erasable TypeScript ($GAME_BUNDLE)"
    swift run -c release --package-path "$COUCHKIT_DIR" couchkit-harness \
      --check-ts "$GAME_BUNDLE"
    ;;
esac

echo "== 1. Running native CouchCanvasEngine snapshot & frame-budget gate"
if [ -n "$PROBES_FILE" ]; then
  if [ ! -f "$PROBES_FILE" ]; then
    echo "deploy-tvos: PROBES_FILE not found: $PROBES_FILE" >&2
    exit 1
  fi
  swift run -c release --package-path "$COUCHKIT_DIR" couchkit-harness \
    --bundle "$GAME_BUNDLE" \
    --probes "$PROBES_FILE" \
    --out-dir "$SNAPSHOT_DIR" \
    --budget-avg "${BUDGET_AVG:-12}" \
    --budget-max "${BUDGET_MAX:-45}"
else
  swift run -c release --package-path "$COUCHKIT_DIR" couchkit-harness \
    --bundle "$GAME_BUNDLE" \
    --out-dir "$SNAPSHOT_DIR" \
    --budget-avg "${BUDGET_AVG:-12}" \
    --budget-max "${BUDGET_MAX:-45}"
fi

echo "== 2. Building Release tvOS app ($SCHEME)"
recheck_device_lock
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -destination "id=$DEVICE_ID" \
  -configuration Release \
  -derivedDataPath "$DERIVED_DATA" \
  -skipPackagePluginValidation \
  build -quiet

APP_PATH="$DERIVED_DATA/Build/Products/Release-appletvos/${SCHEME}.app"
if [ ! -d "$APP_PATH" ]; then
  echo "deploy-tvos: built app bundle not found at $APP_PATH (check SCHEME='$SCHEME' or product name in $PROJECT)" >&2
  exit 1
fi
case "$GAME_BUNDLE" in
  *.ts|*.mts|*.cts)
    GAME_FILE="$(basename "$GAME_BUNDLE")"
    GAME_SCRIPT="${GAME_FILE%.*}.js"
    # Search subdirectories too: a SwiftPM target's script is in a nested resource bundle.
    if [ -z "$(find "$APP_PATH" -type f -name "$GAME_SCRIPT" -size +0c)" ]; then
      echo "deploy-tvos: $APP_PATH has no $GAME_SCRIPT generated from $GAME_BUNDLE, or it is empty. Add CouchKitTypeScriptPlugin to the target that bundles $GAME_FILE (Build Phases > Run Build Tool Plug-ins)." >&2
      exit 1
    fi
    RAW_TS="$(find "$APP_PATH" -type f \( -name '*.ts' -o -name '*.mts' -o -name '*.cts' \) \
      ! -name '*.d.ts' ! -name '*.d.mts' ! -name '*.d.cts')"
    if [ -n "$RAW_TS" ]; then
      echo "deploy-tvos: the app contains TypeScript source, which tvOS does not run:" >&2
      echo "$RAW_TS" >&2
      echo "Set EXCLUDED_SOURCE_FILE_NAMES = *.ts *.mts *.cts on the target." >&2
      exit 1
    fi
    ;;
esac
echo "== 3. Installing $APP_PATH onto $DEVICE_ID"
recheck_device_lock
xcrun devicectl device install app --device "$DEVICE_ID" "$APP_PATH"
echo "== Done! Inspect keyframes in $SNAPSHOT_DIR"
