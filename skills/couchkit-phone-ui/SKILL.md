---
name: couchkit-phone-ui
description: Design and implement CouchKit Wi-Fi phone & iPad controller UIs using setPadLayout, setPadHTML, lobbies, private hands, and guarded occupant messaging. Use when adding or debugging phone controllers, multiplayer seating, or custom HTML companion apps.
---

# Designing CouchKit Phone & iPad Controllers

Use this skill when building or fixing the phone side of a CouchKit game.

## 1. Choose Declarative Layout vs. Custom HTML

| Need | API | Best for |
|---|---|---|
| Sticks, D-pads, buttons, tilt wheel, private card tray, betting bar, trivia buzzer, choices, built-in name/color lobby | `CouchKit.setPadLayout(spec)` | 90% of games — zero HTML boilerplate, automatic haptics, reconnect, orientation handling |
| Interactive radar/map, drawing canvas, sound mixer, drag-and-drop tile rack, custom HUD, camera selfies | `CouchKit.setPadHTML(html)` + `<script src="/couchkit-phone.js">` | Asymmetric co-op panels, creative/party apps, custom game controllers |

Read the exact schema in `Sources/CouchKit/Resources/couchkit.d.ts` and `Sources/CouchKit/Resources/couchkit-phone.d.ts` (or run `swift run couchkit-harness --print-types phone`).

## 2. Declarative Layout Patterns (`setPadLayout`)

- **Orientation:** `'landscape'` for sticks/D-pads/racers, `'portrait'` for cards/trivia/lobbies, or `'auto'` with separate `landscape` and `portrait` widget specs when both grips make sense.
- **Siri Remote default (tvOS App Review §2.4.3):** Phones are optional companions, not a replacement for Apple TV input. Keep TV menu navigation and gameplay working with the Siri Remote by default, unless the game requires an extended or MFi gamepad.
- **Twin-stick action:** Pair `{ type: 'joystick', zone: 'left', axis: 'left', shoulder: { label: 'DASH', bit: 4 } }` with `{ type: 'joystick', zone: 'right', axis: 'right', shoulder: { label: 'FIRE', bit: 5 } }`. Pass `ignoreMicroGamepads: true` in `CouchKit.createLobby(...)` only for controller-required games and disclose that in tvOS metadata.
- **Phases:** Define `phases: { lobby: ..., play: ..., results: ... }` with `initialPhase: 'lobby'`, and switch all or individual phones via `CouchKit.sendToPad(slot, { couchLayout: 'play' })`.
- **Live updates:** Patch individual widgets without reloading the phone using `CouchKit.sendToPad(slot, { couchPatch: { hand: { cards: ['AS', 'KH'] } } }, { occupant })`.

## 3. Private State & Seat-Safety Invariants (Critical)

Phones join, drop, and reconnect on home Wi-Fi. Prevent seat leaks by following these rules:

1. **Always capture and store `occupant` when binding a player:**
   - Read `CouchKit.padOccupant(slot)` or the 4th argument of `CouchKit.onPadMessage((slot, msg, raw, occupant) => ...)`.
2. **Always guard private sends with `{ occupant }`:**
   ```ts
   CouchKit.sendToPad(slot, { couchPatch: { hand: { cards } } }, { occupant: player.occupant });
   ```
   If the original phone drops and someone else takes that slot, CouchKit drops the guarded message instead of leaking private cards or secret roles.
3. **Filter profile frames in `onPadMessage`:**
   ```ts
   CouchKit.onPadMessage((slot, msg, _raw, occupant) => {
     if (!msg || msg.type === 'couchkit:profile') return;
     // handle gameplay message
   });
   ```
4. **Use `CouchKit.createLobby(...)` for pre-game seating (names, colors, ready/start); use custom HTML for selfies:** The built-in `'lobby'` widget covers player names, colors, ready toggles, and host start. For camera selfies, build a custom pad with `CouchKit.setPadHTML(...)` using `CouchPhone.compressAvatar(file)` + `conn.sendProfile({ name, avatar })` — selfies arrive pre-decoded in `CouchKit.onPadProfile((slot, profile) => ...)` as `profile.avatarImage` ready for `ctx.drawImage(...)`.

## 4. Custom HTML Phone UIs (`setPadHTML`)

When serving custom HTML:
1. Always include `<script src="/couchkit-phone.js"></script>` and connect via `const phone = CouchPhone.connect({ onMessage, onState })`.
2. Add `<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">` and `touch-action: none` on draggable canvases/sliders so iOS Safari never hijacks drags for page scroll or zoom.
3. Respect safe areas (`env(safe-area-inset-top)`, `env(safe-area-inset-bottom)`) so controls never sit under the Dynamic Island or home indicator.
4. Call `CouchPhone.haptic('light' | 'medium' | 'heavy')` on key taps for tactile response on iPhone Safari and Android Chrome.
5. Keep outbound JSON payloads small and throttle continuous pointer drags (e.g. ~30–60 Hz) instead of flooding WebSocket frames.
