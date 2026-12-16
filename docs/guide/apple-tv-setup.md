# Apple TV Setup & Troubleshooting

You do not need an App Store submission to run a CouchKit game on your own Apple TV. Xcode 15+ pairs wirelessly with Apple TV over your local Wi-Fi and installs builds directly.

::: info Official Apple documentation
For Apple's complete device pairing and signing instructions, see [Running your app in Simulator or on a device](https://developer.apple.com/documentation/xcode/running-your-app-in-simulator-or-on-a-device) and [Preparing your app for distribution](https://developer.apple.com/documentation/xcode/preparing-your-app-for-distribution).
:::

## 1. Pair your Apple TV with Xcode

Apple TV 4K has no USB port; pairing happens over your local network.

1. Connect your Mac and Apple TV to the **same Wi-Fi or Ethernet subnet** (disable VPNs on your Mac during pairing).
2. On Apple TV, open **Settings → Remotes and Devices → Remote App and Devices** and leave that screen open.
3. On your Mac, open Xcode → **Window → Devices and Simulators** (`⇧⌘2`), select the **Devices** tab, and wait for your Apple TV to appear under **Discovered**.
4. Click **Pair with Apple TV**, then enter the 6-digit PIN shown on the TV.

Once paired, verify your Apple TV is visible from the command line and copy its identifier (UDID):

```bash
xcrun devicectl list devices
```

## 2. Signing & provisioning profiles

- **Free Personal Team (Apple Account):** Works for local playtesting on your own Apple TV. Apps expire after 7 days and can be re-installed anytime.
- **Apple Developer Program ($99/year):** Required for 1-year signing, TestFlight, Game Center entitlements, and App Store distribution.

The bundled `AppleTVPlaytest` project reads its signing team from a git-ignored config file, so you never edit the project itself:

```bash
cp AppleTVPlaytest/Config/Local.xcconfig.example AppleTVPlaytest/Config/Local.xcconfig
# then set DEVELOPMENT_TEAM = <your 10-character team ID> in Local.xcconfig
```

Bundle identifiers default to `io.github.couchkit.<game>`. If Xcode reports an identifier as unavailable, uncomment `BUNDLE_ID_PREFIX` in `Local.xcconfig` and set a prefix you own.

::: tip Cache the profile once in Xcode GUI before using CLI deploys
Xcode's command-line `xcodebuild` cannot always refresh Apple Account signing tokens on its own. Run your tvOS scheme **once** from Xcode's GUI (**Product → Run**, `⌘R`) on each Apple TV. Xcode caches the `.mobileprovision` file on disk; after that, headless CLI Release deploys (`xcodebuild` + `xcrun devicectl device install app`) work reliably with no GUI.
:::

## 3. Install a Release build from the CLI

Always deploy **`-configuration Release`** to Apple TV hardware. Debug (`-Onone`) builds slow down `CouchCanvasEngine` CPU blits dramatically.

```bash
xcodebuild \
  -project MyApp.xcodeproj \
  -scheme MyTVGame \
  -destination "id=<APPLE_TV_UDID>" \
  -configuration Release \
  -derivedDataPath /tmp/MyTVGameDD \
  build -quiet

xcrun devicectl device install app \
  --device "<APPLE_TV_UDID>" \
  /tmp/MyTVGameDD/Build/Products/Release-appletvos/MyTVGame.app
```

See [CLI & CI](/reference/cli-and-ci) for the reusable `Templates/DownstreamGame/deploy-tvos.sh` script that gates every install on `couchkit-harness`.

## 4. Troubleshooting

### Mac ↔ Apple TV

| Symptom | Likely cause | Fix |
|---|---|---|
| Apple TV does not appear in Xcode **Devices** | Different subnet, VPN active, or Apple TV is asleep | Wake the Apple TV, disconnect any Mac VPN, confirm both devices share the same Wi-Fi/LAN, and reopen **Settings → Remotes and Devices → Remote App and Devices**. |
| `xcodebuild` says `No Accounts` or `No profiles found` | CLI cannot read Xcode GUI Apple Account session tokens | Open the project in Xcode GUI, check **Settings → Accounts**, and run the scheme once on the Apple TV to cache the provisioning profile. |
| `devicectl` install hangs or times out | Apple TV slept mid-transfer or network dropped | Wake the Apple TV with the Siri Remote and re-run `xcrun devicectl device install app`. |
| Game runs slowly (< 30 fps) on Apple TV | Built with `-configuration Debug` (`-Onone`) | Rebuild with `-configuration Release`. `CouchGameViewController` logs a `#if DEBUG` warning when running unoptimized. |

### Phone / iPad ↔ Apple TV (or Mac Preview)

| Symptom | Likely cause | Fix |
|---|---|---|
| QR code scans, but browser shows **Cannot Connect** | Guest Wi-Fi / AP client isolation, or macOS Firewall | Put TV and phones on the main home Wi-Fi (not a guest network). On macOS preview, allow `couchkit-preview` in **System Settings → Network → Firewall**. |
| Phone stays on **OFFLINE / Reconnecting…** | Local Network permission denied on tvOS, or stale tab | Confirm `NSLocalNetworkUsageDescription` and `NSAllowsLocalNetworking` are in `Info.plist` (see [Quickstart](/guide/quickstart#_5-ship-to-apple-tv-release-only)). Reload the phone tab. |
| Port `7742` already in use | Another CouchKit preview or app holds `:7742` | `CouchPadServer` automatically falls back to an ephemeral port — scan the live QR code (or check `CouchKit.padUrl()`), rather than bookmarking `:7742`. |
| Tilt or motion widget shows **SECURE CONTEXT REQUIRED** | iOS only delivers motion and orientation events to secure (`https://`) pages, and the default transport is plain LAN `http://` | Opt into a secure transport with `CouchKit.configure({ transport: 'relay', relay: { url: 'https://your-relay.example' } })` or `{ transport: 'localTls' }`, or set an explicit fallback such as `fallback: 'drag'` on `tilt`. See [Secure Transports](/guide/secure-transports). |
