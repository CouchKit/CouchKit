# Saves, Profiles & Game Center

CouchKit gives a JavaScript game the Apple TV persistence and social features players expect, through browser-shaped APIs: `localStorage` for saves (optionally synced through iCloud), phone player profiles with avatars, and Game Center leaderboards and achievements.

## Saves with `localStorage`

```js
const best = Number(localStorage.getItem('best') || 0);
if (score > best) localStorage.setItem('best', String(score));
```

| Host | Backing store |
|---|---|
| tvOS (`CouchGameViewController`) | `UserDefaults`, under `CouchCanvasConfig.localStoragePrefix` (default `tv_`) |
| tvOS with `useCloudStorage: true` | `UserDefaults` **plus** iCloud key-value storage under `cloudStoragePrefix` (default `icloud_`) |
| `couchkit-preview` | In memory for the preview session. It survives [live reloads](/guide/live-reload) and is cleared when you quit. |
| `couchkit-harness` | In memory, fresh for every run |

`getItem`, `setItem`, and `removeItem` are supported. `clear`, `key`, and `length` are not. Values are strings, so `JSON.stringify` structured saves.

::: tip Give each game its own prefix
`UserDefaults` is shared by everything in your app. If one app hosts several games, or you want to wipe old save formats, set a distinct `localStoragePrefix` (for example `"dots_v2_"`).
:::

### iCloud sync

Turn on `useCloudStorage` and a player's saves follow them to every Apple TV signed in to the same Apple Account:

```swift
let cfg = CouchCanvasConfig(
    scriptResource: "game",
    localStoragePrefix: "dots_",
    cloudStoragePrefix: "dots_",
    useCloudStorage: true,
    padConfig: pad
)
```

- Every `setItem` / `removeItem` writes to `UserDefaults` and mirrors to `NSUbiquitousKeyValueStore`.
- `getItem` prefers the iCloud value when one exists, and falls back to the local value.
- The store is synchronized when the game boots.
- Add the **iCloud → Key-value storage** capability to your tvOS target, or iCloud writes are silently dropped.
- Apple's key-value store is meant for small data (1 MB and 1,024 keys per app). Keep saves to settings, progress, and high scores, not large blobs such as avatar photos.

## Phone player profiles

Every phone keeps a reusable player profile (name, emoji, color, and an optional avatar photo) in its browser storage. The SDK pushes it to the TV automatically when the phone takes a seat, so returning players show up as themselves in every CouchKit game served from the same host and port.

```js
CouchKit.onPadProfile((slot, p) => {
  seats[slot].label  = `${p.emoji} ${p.name}`;
  seats[slot].tint   = p.color;
  seats[slot].avatar = p.avatarImage;   // CouchImage | null, draw with ctx.drawImage
});

const p = CouchKit.getPadProfile(0);    // latest profile for slot 0, or null
```

- Names are trimmed to 18 characters, emoji to 8, and colors to 24. Avatars must be `data:image/` URLs and are decoded natively with a 512 px cap.
- On a custom pad page, `CouchPhone.compressAvatar(file)` turns a camera photo into a 160 px JPEG under 48 KB before `conn.sendProfile({ name, avatar })`.
- The built-in [lobby](/guide/controllers#multiplayer-lobby) widget lets players set a name and color right before a match, and remembers the choice on that phone.

Full wire format and helpers: [Gamepads & Phone Controllers → Player profiles](/guide/controllers#player-profiles-couchkit-profile-v1).

## Game Center

Enable Game Center in the host and the `CouchKit` Game Center calls come alive:

```swift
let cfg = CouchCanvasConfig(scriptResource: "game", useGameCenter: true, padConfig: pad)
```

```js
CouchKit.submitScore('com.example.dots.highscore', score);   // truncated to an integer
CouchKit.unlockAchievement('com.example.dots.first_win');    // percent defaults to 100
CouchKit.unlockAchievement('com.example.dots.marathon', 40); // partial progress, 0–100
CouchKit.showGameCenter();                                   // leaderboards dashboard
```

- At launch, the host authenticates the local player and presents Apple's sign-in UI if needed.
- Every call is a silent no-op until the player is authenticated, and when `useGameCenter` is `false`. The same game code runs unchanged in `couchkit-preview` and `couchkit-harness`.
- Achievements show Apple's completion banner when they reach 100%.
- Add the **Game Center** capability to your target, and create the leaderboard and achievement IDs in App Store Connect.

### The host's own player

The signed-in Game Center player is available as a profile, which is handy for a "Player 1 on the Siri Remote" seat:

```js
window.addEventListener('hostprofile', () => {
  const host = CouchKit.hostProfile();   // { name, photo, avatarImage } or null
  if (host) seats[0].label = host.name;
});
```

`hostprofile` fires when sign-in completes and again when the player's photo finishes loading.

## Pause and resume

When the app resigns active (the Home button, a screen saver, or Siri), the shim dispatches `pagehide`. When it returns, it dispatches `pageshow`. Save there and pause the action:

```js
window.addEventListener('pagehide', () => {
  paused = true;
  localStorage.setItem('save', JSON.stringify(state));
});
window.addEventListener('pageshow', () => { /* show a resume screen */ });
```

Audio pauses and resumes automatically ([Audio & Foley](/guide/audio-and-foley#route-change-and-interruption-recovery)).
