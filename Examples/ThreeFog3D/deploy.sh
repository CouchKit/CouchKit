#!/usr/bin/env bash
# Build ThreeFog3D (Release) and run it on an Apple TV.
# Usage: DEVICE_ID=<apple-tv-udid> ./deploy.sh [-tf_capture 1] [-tf_render_scale 0.6]
# Optional: DEVICE_CTL=<devicectl-compatible wrapper> (defaults to `xcrun devicectl`), DERIVED_DATA, LAUNCH_SECONDS.
set -euo pipefail
cd "$(dirname "$0")"
DEVICE_ID="${DEVICE_ID:?Set DEVICE_ID to your Apple TV UDID (xcrun devicectl list devices)}"
DERIVED_DATA="${DERIVED_DATA:-/tmp/ThreeFog3D-ReleaseDD}"
read -r -a CTL <<< "${DEVICE_CTL:-xcrun devicectl}"

npm install --silent --no-audit --no-fund
npm run -s build
xcodebuild -project tvos/ThreeFog3D.xcodeproj -scheme ThreeFog3D -configuration Release \
  -destination 'generic/platform=tvOS' -derivedDataPath "$DERIVED_DATA" -allowProvisioningUpdates build -quiet
APP="$DERIVED_DATA/Build/Products/Release-appletvos/ThreeFog3D.app"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")"
"${CTL[@]}" device install app --device "$DEVICE_ID" "$APP"
"${CTL[@]}" device process launch --device "$DEVICE_ID" --terminate-existing "$BUNDLE_ID" -- "$@"
echo "Running $BUNDLE_ID. Stats: ${CTL[*]} device copy from --device $DEVICE_ID --domain-type appDataContainer --domain-identifier $BUNDLE_ID --source Library/Caches --destination ./out"
