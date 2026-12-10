#!/usr/bin/env bash
set -euo pipefail

# Release-only Apple TV deploy template (never Debug -Onone).
# Supports both plain game.js and no-build erasable TypeScript game.ts.
# Usage:
#   DEVICE_ID=<apple-tv-udid> SCHEME=<XcodeScheme> PROJECT=<App.xcodeproj> GAME_BUNDLE=<game.ts|game.js> ./deploy-tvos.sh
# Optional:
#   STRIPPED_OUT=<path/to/game.js>   Pre-strip game.ts to JS before xcodebuild so tvOS ships zero-overhead JS.

COUCHKIT_DIR="${COUCHKIT_DIR:-Packages/CouchKit}"
GAME_BUNDLE="${GAME_BUNDLE:?Set GAME_BUNDLE to your game.ts or game.js file}"
STRIPPED_OUT="${STRIPPED_OUT:-}"
PROBES_FILE="${PROBES_FILE:-}"
PROJECT="${PROJECT:?Set PROJECT to your .xcodeproj path}"
SCHEME="${SCHEME:?Set SCHEME to your tvOS Xcode scheme}"
DEVICE_ID="${DEVICE_ID:?Set DEVICE_ID to your Apple TV UDID (xcrun devicectl list devices)}"
DERIVED_DATA="${DERIVED_DATA:-/tmp/${SCHEME}-ReleaseDD}"
SNAPSHOT_DIR="${SNAPSHOT_DIR:-/tmp/tvos-snapshots}"

case "$GAME_BUNDLE" in
  *.ts|*.mts|*.cts)
    if [ -n "$STRIPPED_OUT" ]; then
      echo "== 0. Statically validating & pre-stripping $GAME_BUNDLE -> $STRIPPED_OUT"
      swift run -c release --package-path "$COUCHKIT_DIR" couchkit-harness \
        --strip-ts "$GAME_BUNDLE" --out "$STRIPPED_OUT"
    else
      echo "== 0. Statically validating erasable TypeScript ($GAME_BUNDLE)"
      swift run -c release --package-path "$COUCHKIT_DIR" couchkit-harness \
        --check-ts "$GAME_BUNDLE"
    fi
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
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -destination "id=$DEVICE_ID" \
  -configuration Release \
  -derivedDataPath "$DERIVED_DATA" \
  build -quiet

APP_PATH="$DERIVED_DATA/Build/Products/Release-appletvos/${SCHEME}.app"
if [ ! -d "$APP_PATH" ]; then
  echo "deploy-tvos: built app bundle not found at $APP_PATH (check SCHEME='$SCHEME' or product name in $PROJECT)" >&2
  exit 1
fi
echo "== 3. Installing $APP_PATH onto $DEVICE_ID"
xcrun devicectl device install app --device "$DEVICE_ID" "$APP_PATH"
echo "== Done! Inspect keyframes in $SNAPSHOT_DIR"
