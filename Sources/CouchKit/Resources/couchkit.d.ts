// TypeScript declarations for the CouchKit JavaScriptCore runtime (couchkit-shim.js).
// Use from plain JS with `// @ts-check` and `/// <reference path="couchkit.d.ts" />`,
// or list this file in `jsconfig.json` / `tsconfig.json` "include".
//
// Standard DOM/Web globals provided by couchkit-shim.js on JavaScriptCore (typed via `lib="dom"`):
// `window`, `self`, `document` (`createElement`, `createElementNS`, `getElementById`, `querySelector`),
// `requestAnimationFrame`, `cancelAnimationFrame`, `performance.now`, `localStorage`, `navigator.getGamepads`,
// `setTimeout`, `setInterval`, `clearTimeout`, `clearInterval` (frame precision), `console`,
// `HTMLImageElement` / `Image` (`data:` and `blob:` URLs), `ImageBitmap` / `createImageBitmap` (including `Blob`),
// `Path2D`, `DOMMatrix`, `DOMMatrixReadOnly`, `TextDecoder` / `TextEncoder` (UTF-8),
// `AbortController` / `AbortSignal` (`abort`, `any`, `throwIfAborted`), `Blob` (`slice`, `arrayBuffer`, `bytes`, `text`),
// `URL` (`createObjectURL`, `revokeObjectURL`), and local `fetch` (`blob:` and `data:` URLs only; network URLs reject).
// `Audio`, `AudioContext`, `WebSocket` and `XMLHttpRequest` type-check but throw an error that names the CouchKit
// replacement.

/// <reference lib="dom" />

/** Controller family, used to pick button glyphs and colors. */
type CouchPadStyle = 'ps' | 'xbox' | 'nintendo' | 'siri' | 'phone';

/** Canonical hardware controller family for platform-native button glyphs. */
type CouchControllerFamily = 'dualsense' | 'dualshock' | 'xbox' | 'switch' | 'siri_remote' | 'keyboard' | 'generic';

/** Oscillator for `CouchKit.playTone`: 0 = sine, 1 = square, 2 = triangle, 3 = sawtooth. */
type CouchWave = 0 | 1 | 2 | 3;

/**
 * Passing this to `playTone` / `playNoise` plays a mixed voice: it overlaps other sounds instead of
 * queueing behind them, and can start at an exact time on the `CouchKit.audioTime()` clock.
 */
interface CouchVoiceOptions {
  /** Absolute start on the `audioTime()` clock in seconds; 0 or a past time plays now. Capped at 2 s ahead. */
  at?: number;
  /** Linear attack in ms (default 6). */
  attack?: number;
  /** Linear release at the end of the voice in ms (default 35). */
  release?: number;
  /** Exponential decay per second; about 9 falls 80 dB over one second. Default 0 (hold). */
  decay?: number;
  /** `'music'` follows the music volume and `duckMusic`; default `'sfx'`. */
  bus?: 'sfx' | 'music';
}

/** Options for `CouchKit.playSound`. */
interface CouchSoundOptions {
  /** Voice-stealing priority when all 12 SFX voices are busy (default `0`; higher wins, ties steal oldest). */
  priority?: number;
}

/** Built-in haptic presets. Hosts may register extra named presets, so any string is accepted. */
type CouchHapticKind = 'light' | 'medium' | 'heavy' | 'impact' | 'success' | 'error' | (string & {});

/** Face/menu buttons understood by `CouchKit.drawPadBadge`. Unknown labels are drawn as text. */
type CouchPadButton =
  | 'A' | 'B' | 'X' | 'Y' | 'MENU'
  | 'SELECT' | 'PLAY' | 'PLAYPAUSE' | 'BACK'
  | 'CROSS' | 'CIRCLE' | 'SQUARE' | 'TRIANGLE' | 'X_PS'
  | (string & {});

/**
 * Runtime-owned image handle. `drawImage` and `createPattern` accept only images, image bitmaps, canvases
 * and contexts that the runtime created. A copy, a spread, an `Object.create` derivative, a Proxy or a plain object
 * with an `_id` draws nothing and creates no pattern.
 */
interface CouchImage {
  /** Becomes zero on native cache eviction. An evicted image cannot be drawn or used as a pattern. */
  readonly _id: number;
  readonly width: number;
  readonly height: number;
  readonly complete: true;
}

/**
 * Opaque handle to a recorded static native Canvas2D display list (`ctx.beginDrawList()` / `ctx.endDrawList()`).
 * Replayed in a single JS→native crossing via `ctx.drawList(list, dx?, dy?)`. Handles are recognized by
 * identity: the members throw a `TypeError` on any object that `endDrawList()` did not return, and the
 * constructor throws `TypeError: Illegal constructor`.
 */
interface CouchDrawList {
  /** Number of recorded native draw commands (`1`–`8192`). */
  readonly commandCount: number;
  /** True after `dispose()` has been called. */
  readonly disposed: boolean;
  /** Release native storage immediately (idempotent; `FinalizationRegistry` is a backstop). */
  dispose(): void;
}

/** Player profile sent from a phone pad (`couchkit:profile` message). */
interface CouchPadProfile {
  readonly slot: number;
  /** Trimmed to 18 characters. */
  readonly name: string;
  /** Trimmed to 8 characters. */
  readonly emoji: string;
  /** CSS color string, trimmed to 24 characters. */
  readonly color: string;
  /** Data URL of the player's photo, or `''`. */
  readonly photo: string;
  readonly avatarImage: CouchImage | null;
}

/** The signed-in Game Center player on the host device. */
interface CouchHostProfile {
  readonly name: string;
  /** Data URL of the player's photo, or `''`. */
  readonly photo: string;
  readonly avatarImage: CouchImage | null;
}

/** Frame timing and canvas memory telemetry reported by the native host. */
interface CouchPerfMetrics {
  readonly fps: number;
  readonly avgTickMs: number;
  readonly maxTickMs: number;
  readonly avgPresentMs: number;
  readonly avgRasterMs?: number;
  readonly avgSurfaceWaitMs?: number;
  readonly hitches: number;
  readonly offscreenCount?: number;
  readonly peakOffscreenCount?: number;
  readonly totalCanvasMB?: number;
  readonly surfaceWaitCount?: number;
  readonly surfaceFallbackCount?: number;
  /** Phone seats connected. The `pad*` fields below are present only while at least one is. */
  readonly padSeats?: number;
  /** Samples per second, summed over seats. */
  readonly padSamplesPerSec?: number;
  /** Worst seat's p95 age of its newest sample when a frame polled it, in ms. */
  readonly padSampleAgeP95Ms?: number;
  /** Worst seat's p95 arrival delay beyond its fastest recent sample, in ms. */
  readonly padTransitJitterP95Ms?: number;
  /** Worst seat's p95 round-trip time, as its phone measured it, in ms. */
  readonly padRttP95Ms?: number;
  /** Short taps the latch delivered, summed over seats. */
  readonly padTapsLatched?: number;
  /** Repeat taps merged within one frame, summed over seats. */
  readonly padTapsMerged?: number;
  /** Present when resident Metal Canvas2D is configured (`1` while a resident session is active, `0` otherwise). */
  readonly metalCanvasActive?: number;
  /** Total Canvas2D draw calls routed directly to resident Metal. */
  readonly metalRoutedDraws?: number;
  /** Total Canvas2D operations that fell back to CoreGraphics/CPU. */
  readonly metalFallbacks?: number;
  /** Synchronous GPU-to-CPU readbacks triggered by CPU fallback or pixel reads. */
  readonly metalReadbacks?: number;
  /** CPU waits on in-flight Metal submissions. */
  readonly metalWaits?: number;
  /** Current resident Metal texture memory in MiB. */
  readonly metalTextureMB?: number;
}

/** Latency and input-delivery figures for one phone seat (`CouchKit.padStats()`). Times are in ms; a field is
 * missing until it has been measured. */
interface CouchPadSeatStats {
  readonly slot: number;
  /** Samples received since the phone took the seat. */
  readonly samples: number;
  readonly samplesPerSecond: number;
  /** Age of the seat's newest sample when a frame polled it. */
  readonly sampleAgeP50Ms?: number;
  readonly sampleAgeP95Ms?: number;
  /** Arrival delay beyond the fastest recent sample: network queueing and head-of-line stalls. */
  readonly transitJitterP50Ms?: number;
  readonly transitJitterP95Ms?: number;
  readonly transitJitterMaxMs?: number;
  /** Round trip the phone timed with ping/pong and reported. */
  readonly rttP50Ms?: number;
  readonly rttP95Ms?: number;
  /** Presses released before the next frame. The short-tap latch shows each one as down for one frame. */
  readonly tapsLatched: number;
  /** Extra presses of a button that was already pressed and released in the same frame. Those merge into one. */
  readonly tapsMerged: number;
}

/** Built-in procedural foley preset names for `CouchKit.playFoley`. */
type CouchFoleyPreset = 'uiTick' | 'confirm' | 'error' | 'cardSlide' | 'chipClink' | 'buzzer' | 'fanfare' | (string & {});

/** Payload dispatched for `padmessage` events (custom phone-pad messages). */
interface CouchPadMessageEvent {
  readonly type: 'padmessage';
  readonly slot: number;
  /** Raw JSON string sent by the pad page. */
  readonly raw: string;
  /** Occupant id of the phone that sent it. `undefined` on hosts that do not report seat occupancy. */
  readonly occupant?: number;
}

/**
 * Identifies who holds a phone seat. A phone keeps its id when it reconnects with its seat token; a different
 * phone on the same seat always gets a new one. Positive, never reused, and `0` means "nobody".
 */
type CouchPadOccupant = number;

/** `padconnect`: a phone sat down on `slot`, for the first time or again after a drop. */
interface CouchPadConnectEvent {
  readonly type: 'padconnect';
  readonly slot: number;
  readonly occupant: CouchPadOccupant;
  /** The seat's last occupant: `0` if it never had one, equal to `occupant` when the same phone resumed. */
  readonly previousOccupant: CouchPadOccupant;
  /** True when a different phone than the seat's last occupant sat down (`padreplaced` fired just before). */
  readonly replaced: boolean;
}

/** `paddisconnect`: the phone on `slot` dropped or left. */
interface CouchPadDisconnectEvent {
  readonly type: 'paddisconnect';
  readonly slot: number;
  readonly occupant: CouchPadOccupant;
  /** True when the seat is being kept for this phone's token. */
  readonly reserved: boolean;
}

/**
 * `padreplaced`: `slot` now belongs to a different phone than before. Fired just before that phone's
 * `padconnect`. Anything private you kept for `previousOccupant` must not be sent to this seat any more.
 */
interface CouchPadReplacedEvent {
  readonly type: 'padreplaced';
  readonly slot: number;
  readonly occupant: CouchPadOccupant;
  readonly previousOccupant: CouchPadOccupant;
}

/** Options for `CouchKit.sendToPad`. */
interface CouchPadSendOptions {
  /**
   * Send only while this occupant holds the seat; otherwise the message is dropped. Use it for anything
   * private. A guarded send never broadcasts, and a missing or `0` id is always dropped.
   */
  occupant?: CouchPadOccupant;
}

/** Fields CouchKit adds to every gamepad returned by `navigator.getGamepads()`. */
interface CouchGamepadExtras {
  /** True for a Siri Remote / micro gamepad profile. */
  readonly isMicroGamepad: boolean;
  readonly style: CouchPadStyle;
  /** Canonical hardware controller family (`'dualsense'`, `'dualshock'`, `'xbox'`, `'switch'`, `'siri_remote'`, `'keyboard'`, or `'generic'`). */
  readonly family: CouchControllerFamily;
  /** True when the pad is a phone connected through the CouchKit pad server. */
  readonly remote: boolean;
}

interface Gamepad extends CouchGamepadExtras {}

/** A CouchKit gamepad: standard mapping, 4 axes, 17 buttons. */
type CouchGamepad = Gamepad & CouchGamepadExtras;

/** Controller orientation for `CouchKit.setPadLayout`. `'auto'` (default) reflows on rotation; the others lock and show a rotate prompt. */
type CouchPadOrientation = 'auto' | 'landscape' | 'portrait';

/** Named button palette for phone-pad widgets. */
type CouchPadWidgetColor = 'green' | 'gold' | 'blue' | 'red' | 'purple' | 'dark';

/** Pad transport mode. Default `'lan'` stays LAN-only; opt into `'relay'` or `'localTls'` for a browser Secure Context. */
type CouchPadTransportMode = 'lan' | 'relay' | 'localTls';

/** Capabilities a phone widget can require from the pad transport. */
type CouchPadCapability = 'secureContext';

/** Relay options for `CouchKit.configure({ transport: 'relay', relay })`. */
interface CouchPadRelayOptions {
  /** HTTPS origin of a relay you operate (required; CouchKit has no hosted default relay). */
  url: string;
}

/** Input accepted by `CouchKit.configure(...)`. */
type CouchKitConfig =
  | {
      /** Pad transport mode (default `'lan'`). */
      transport?: 'lan' | 'localTls';
      relay?: never;
    }
  | {
      transport: 'relay';
      /** Relay host configuration (required for `'relay'`). */
      relay: CouchPadRelayOptions;
    };

/** Validated, frozen transport configuration returned by `CouchKit.configure(...)` and `CouchKit.config()`. */
interface CouchKitResolvedConfig {
  readonly transport: CouchPadTransportMode;
  readonly secureContext: boolean;
  readonly relay: { readonly url: string } | null;
}

/** Region a widget occupies: landscape lays out `left | center | right`; portrait stacks them. */
type CouchPadZone = 'left' | 'center' | 'right';

/** Fields shared by every layout widget. */
interface CouchPadWidgetBase {
  /** Stable id used by `couchPatch` messages to update the widget live. */
  id?: string;
  zone?: CouchPadZone;
  /** Optional CSS `flex` value on the widget element. */
  flex?: number | string;
  /** Transport capabilities required by this widget (built-in widgets like `tilt` declare theirs automatically). */
  requires?: CouchPadCapability[];
  /**
   * Explicit non-secure fallback mode when a required capability is unavailable (e.g. `'drag'` on `tilt`,
   * or `'flick'` on a motion widget). Omit this to fail loudly instead of silently degrading.
   */
  fallback?: string;
}

/** Analog stick feeding `mx/my` (`axis: 'left'`) or `rx/ry` (`axis: 'right'`). */
interface CouchPadJoystickWidget extends CouchPadWidgetBase {
  type: 'joystick';
  /** Default `'left'`. */
  axis?: 'left' | 'right';
  /** `'dynamic'` (default) floats under the thumb; `'static'` stays fixed. */
  mode?: 'dynamic' | 'static';
  /** 0–0.9 (clamped), default 0.12. */
  deadzone?: number;
  /** Knob travel radius in CSS pixels. */
  radius?: number;
  /** Optional caption rendered beneath the stick. */
  label?: string;
  /** Haptic tick when hitting the outer rim (default `true`). */
  edgeHaptic?: boolean;
  /** Optional shoulder button drawn above the stick. */
  shoulder?: CouchPadButtonItem;
}

/** Device-orientation steering feeding `mx` (`axis: 'left'`) or `rx` (`axis: 'right'`). */
interface CouchPadTiltWidget extends CouchPadWidgetBase {
  type: 'tilt';
  /** Default `'left'`. */
  axis?: 'left' | 'right';
  /** Degrees for full lock, default 35. */
  maxAngle?: number;
  /** Degrees, default 4. */
  deadzone?: number;
  /** Invert steering direction. */
  invert?: boolean;
  /** Show a `RECENTER` button in the top bar. */
  recenterButton?: boolean;
  /** Label shown on the wheel (default `'TILT TO STEER'`). */
  label?: string;
  permissionLabel?: string;
  /** Label shown when motion APIs require HTTPS (default `'DRAG WHEEL TO STEER (TILT FALLBACK)'`). */
  httpFallbackLabel?: string;
  noDataLabel?: string;
  deniedLabel?: string;
  /**
   * Explicit non-secure fallback when running under `transport: 'lan'`.
   * Set `fallback: 'drag'` to allow the touch-draggable wheel on HTTP; omit it to fail loudly until a secure transport is configured.
   */
  fallback?: 'drag';
}

/** One button. Set `bit` (standard gamepad button index) or `action` (sends `{ a: action }`). */
interface CouchPadButtonItem {
  id?: string;
  label: string;
  sublabel?: string;
  color?: CouchPadWidgetColor;
  size?: 'sm' | 'md' | 'lg';
  bit?: number;
  action?: string;
  /** Extra fields merged into the outgoing `{ a: action, ...payload }` message. */
  payload?: Record<string, unknown>;
  /** Local haptic kind/ms on press (default `'light'`), or `false` to mute. */
  haptic?: string | number | false;
  /**
   * Betting-bar actions only: `true` forces attaching the current stepper amount as `amt`,
   * `false` suppresses it, and omitting it auto-attaches when `action` is `'raise'` or `'bet'` (case-insensitive).
   */
  amt?: boolean;
  disabled?: boolean;
  /** Hold this long (ms) to confirm, with a filling ring; releasing early cancels. */
  holdMs?: number;
}

/** A single button (`type: 'button'`) or a cluster (`type: 'buttons'`). */
type CouchPadButtonsWidget = CouchPadWidgetBase & (
  | ({ type: 'button' } & CouchPadButtonItem)
  | {
      type: 'buttons';
      /** Default `'grid-2x2'`. */
      layout?: 'grid-2x2' | 'stack' | 'row';
      items: CouchPadButtonItem[];
      disabled?: boolean;
    }
);

/** Touch d-pad mapped to standard bits 12–15 (up, down, left, right). */
interface CouchPadDpadWidget extends CouchPadWidgetBase {
  type: 'dpad';
  /** Default `'4way'`. */
  mode?: '4way' | '8way';
  /** Numeric alias for `mode` (`4` or `8`). */
  ways?: 4 | 8;
  /** Boolean alias for `'8way'`. */
  diagonals?: boolean;
  /** Center deadzone ratio (default `0.2`). */
  deadzone?: number;
}

/** Rich card entry for `cardTray` (alternative to compact strings like `'AS'`). */
interface CouchPadCardObject {
  rank: string;
  suit?: string;
  back?: boolean;
}

/** Private card tray. `peek: true` enables peek (sending `{ a: 'peek', on }`); `peekMode` selects `'hold'` (default) or `'toggle'`. */
interface CouchPadCardTrayWidget extends CouchPadWidgetBase {
  type: 'cardTray';
  cards?: (string | CouchPadCardObject)[];
  /** Enable peek button (default `false`). Use `peekMode` to select hold vs. toggle behavior. */
  peek?: boolean;
  /** `'hold'` (default) reveals while held; `'toggle'` taps to reveal/hide. */
  peekMode?: 'hold' | 'toggle';
  label?: string;
  badge?: string;
  emptyLabel?: string;
}

/** Preset chip for `bettingBar`: a label string or `{ label, value }`. */
type CouchPadBettingPreset = string | { label: string; value: number };

/** `− / +` amount stepper plus an action row; actions carry the current `amt`. */
interface CouchPadBettingBarWidget extends CouchPadWidgetBase {
  type: 'bettingBar';
  value?: number;
  step?: number;
  min?: number;
  max?: number | null;
  pot?: number;
  prefix?: string;
  label?: string;
  disabled?: boolean;
  /** Quick-set chips, e.g. `['MIN', '½ POT', 'POT', 'ALL-IN']` or `{ label, value }[]`. */
  presets?: CouchPadBettingPreset[];
  actions?: CouchPadButtonItem[];
}

/** Choice entry for `choices`: plain label string or button item with optional `value`. */
type CouchPadChoiceItem = string | (CouchPadButtonItem & { value?: unknown });

/** Prompt card with 2–4 answers; a tap sends `{ a: 'answer', choice }`. */
interface CouchPadChoicesWidget extends CouchPadWidgetBase {
  type: 'choices';
  prompt?: string;
  choices: CouchPadChoiceItem[];
  /** Custom action name (default `'answer'`). */
  action?: string;
  /** Lock choices after the player picks one (default `true`). */
  lockOnAnswer?: boolean;
}

/** Full-bleed buzzer. */
interface CouchPadBuzzerWidget extends CouchPadWidgetBase {
  type: 'buzzer';
  /** Default `'BUZZ'`. */
  label?: string;
  sublabel?: string;
  /** Default `'red'`. */
  color?: CouchPadWidgetColor;
  bit?: number;
  action?: string;
  /** Extra fields merged into the outgoing `{ a: action, ...payload }` message. */
  payload?: Record<string, unknown>;
  /** Local haptic kind/ms on press (default `'heavy'`), or `false` to mute. */
  haptic?: string | number | false;
  disabled?: boolean;
  /** Hold this long (ms) to confirm, with a filling ring; releasing early cancels. */
  holdMs?: number;
  /** Cooldown after a press, in ms. */
  lockoutMs?: number;
}

/** Text input; submitting sends `{ a: 'prompt', text }`. */
interface CouchPadPromptWidget extends CouchPadWidgetBase {
  type: 'prompt';
  label?: string;
  placeholder?: string;
  submitLabel?: string;
  action?: string;
  color?: CouchPadWidgetColor;
  maxLength?: number;
  blurOnSubmit?: boolean;
}

/** Static or patchable status text block (`couchPatch` updates `text` or `value` only; `size` is construction-only). */
interface CouchPadTextWidget extends CouchPadWidgetBase {
  type: 'text';
  text?: string;
  size?: 'sm' | 'md' | 'lg';
}

/** Multiplayer lobby card for `CouchKit.createLobby` — name input, color swatches, READY toggle, host START. */
interface CouchPadLobbyWidget extends CouchPadWidgetBase {
  type: 'lobby';
  /** Card title; defaults to `'LOBBY'`. */
  title?: string;
  /** Short caption under the title. */
  subtitle?: string;
  /** Placeholder for the name input. */
  namePlaceholder?: string;
}

type CouchPadWidget =
  | CouchPadJoystickWidget
  | CouchPadTiltWidget
  | CouchPadButtonsWidget
  | CouchPadDpadWidget
  | CouchPadCardTrayWidget
  | CouchPadBettingBarWidget
  | CouchPadChoicesWidget
  | CouchPadBuzzerWidget
  | CouchPadPromptWidget
  | CouchPadTextWidget
  | CouchPadLobbyWidget;

/** Widget arrangement for one orientation or phase. */
interface CouchPadLayoutBody {
  widgets?: CouchPadWidget[];
  /** Zone shorthand alternative to `widgets` with `zone: 'left'`. */
  left?: CouchPadWidget | CouchPadWidget[];
  /** Zone shorthand alternative to `widgets` with `zone: 'center'`. */
  center?: CouchPadWidget | CouchPadWidget[];
  /** Zone shorthand alternative to `widgets` with `zone: 'right'`. */
  right?: CouchPadWidget | CouchPadWidget[];
}

/**
 * Declarative phone/iPad controller for `CouchKit.setPadLayout`. Must be JSON-serializable.
 * Widgets merge into one `{ t: 's', mx, my, rx, ry, b }` gamepad state; `action` widgets arrive via `onPadMessage`.
 * Send `{ couchLayout: phaseName | spec }` or `{ couchPatch: {...} }` with `sendToPad` to change it live.
 */
interface CouchPadLayoutSpec extends CouchPadLayoutBody {
  /** Page title; defaults to the host's pad title. */
  title?: string;
  /** Fallback display name if the player hasn't set a profile name yet. */
  name?: string;
  /** Default `'auto'`. */
  orientation?: CouchPadOrientation;
  /** Enable/disable automatic widget haptics (default `true`). */
  haptics?: boolean;
  /** Show the portrait/landscape grip toggle chip in `'auto'` mode (default `true`). */
  gripToggle?: boolean;
  /** Extra CSS class added to `.cpu-root`. */
  className?: string;
  /** Replaces `widgets` while the device is landscape. */
  landscape?: CouchPadLayoutBody;
  /** Replaces `widgets` while the device is portrait. */
  portrait?: CouchPadLayoutBody;
  /** Named alternative layouts the TV can switch between. */
  phases?: { [name: string]: Omit<CouchPadLayoutSpec, 'phases' | 'initialPhase'> };
  initialPhase?: string;
}

/** Built-in control payload keys recognized by `CouchPhone.mount` when sent via `CouchKit.sendToPad`. */
interface CouchPadControlPayload {
  couchLayout?: string | CouchPadLayoutSpec;
  couchPatch?: Record<string, unknown>;
  [key: string]: unknown;
}

/** Options for `CouchKit.decodeImage` and `CouchKit.loadImageData` (CouchKit3D). */
interface CouchDecodeImageOptions {
  /** Flip rows vertically for bottom-left WebGL UV convention (default `false`). */
  flipY?: boolean;
  /** Premultiply RGB by alpha (default `false`, straight alpha for WebGL). */
  premultiplyAlpha?: boolean;
}

/** Decoded RGBA pixel buffer returned by `CouchKit3D` image helpers (`decodeImage` / `loadImageData`). */
interface CouchDecodedImageData {
  readonly width: number;
  readonly height: number;
  readonly data: Uint8Array;
}

/** Process memory snapshot returned by `CouchKit.memoryInfo()` (CouchKit3D). */
interface CouchMemoryInfo {
  /** Physical memory footprint (`phys_footprint`) in bytes — counted by tvOS jetsam. */
  readonly footprint: number;
  /** Resident set size in bytes. */
  readonly resident: number;
  /** Remaining headroom from `os_proc_available_memory()` in bytes on tvOS/iOS, or `-1` elsewhere. */
  readonly available: number;
}

/** One seat in a `CouchLobby`. `kind: 'open'` seats are placeholders until a phone joins or a bot fills them. */
interface CouchLobbySeat {
  readonly index: number;
  readonly kind: 'human' | 'bot' | 'open';
  /** Pad slot (0-based) when `kind === 'human'`; `-1` otherwise. */
  readonly slot: number;
  readonly name: string;
  /** CSS color string the seat is tinted with (hex, named, rgb(), …). */
  readonly color: string;
  readonly avatar: CouchImage | null;
  readonly ready: boolean;
  /** `true` for phones (as opposed to hardware gamepads). */
  readonly remote: boolean;
  /** Occupant id of the phone on this seat (pass it to `sendToPad`'s `occupant` option); `0` for bots, open seats, and hardware gamepads. */
  readonly occupant: CouchPadOccupant;
}

/** A game-defined rule or mode toggled from the TV lobby and shared to all phones. */
interface CouchLobbySetting {
  key: string;
  label: string;
  /** Allowed values; cycled left/right. */
  options: string[];
  /** Starting value; defaults to `options[0]`. */
  value?: string;
}

/** Live lobby state. A fresh snapshot is attached after every mutation; `onChange` receives the same object. */
interface CouchLobbyState {
  readonly open: boolean;
  readonly title: string;
  readonly subtitle: string;
  readonly seats: CouchLobbySeat[];
  readonly settings: { [key: string]: string };
  readonly canStart: boolean;
  readonly humanCount: number;
  readonly readyCount: number;
}

/** Palette for `CouchLobby.draw`. All fields default to CouchKit's built-in lobby theme. */
interface CouchLobbyTheme {
  bg?: string;
  panel?: string;
  accent?: string;
  text?: string;
  dim?: string;
}

interface CouchLobbyOptions {
  /** Shown as the top-left title. */
  title: string;
  /** Short caption under the title (optional). */
  subtitle?: string;
  /** Minimum humans required for `start()`. Default `1`. */
  minPlayers?: number;
  /** Capacity, clamped to 1–16. Default `4`. */
  maxPlayers?: number;
  /** When `true` (default), `start()` fills empty seats with bots named from `botNames`. */
  fillBots?: boolean;
  /** Pool of bot names, cycled in order. Defaults to CouchKit's built-in list. */
  botNames?: string[];
  /** Game rules/modes selectable from the TV. */
  settings?: CouchLobbySetting[];
  /** If set, `start()` broadcasts `{ couchLayout: playPhase }` to switch phones to this layout phase. */
  playPhase?: string;
  /** When `true` (default), `open()` calls `setMenuExitsApp(true)` and `start()`, `close()`, or `destroy()` restores it to `false`. */
  manageMenuExit?: boolean;
  /** When `true`, micro-gamepads (e.g. an idle Apple TV Siri Remote) are ignored when claiming player seats. Useful for twin-stick games. Default `false`. */
  ignoreMicroGamepads?: boolean;
  /**
   * When `true`, joining phones start marked ready without waiting for a `couchLobby: 'ready'` message.
   * When omitted, phones auto-ready while `setPadHTML` is active and wait for `couchLobby: 'ready'` in `setPadLayout` / default pad modes.
   * Set `autoReadyPhones: true` if your phone page or layout has no `'lobby'` widget.
   */
  autoReadyPhones?: boolean;
  /** Called with a fresh `state` after every change. */
  onChange?: (state: CouchLobbyState) => void;
  /** Called by `start()` with the final roster (humans then bots) and the current settings map. */
  onStart?: (roster: CouchLobbySeat[], settings: { [key: string]: string }) => void;
}

/** First-class multiplayer lobby: headless state + TV renderer + phone widget. See `CouchKit.createLobby`. */
interface CouchLobby {
  /** Snapshot of the current lobby state. Replaced (not mutated) on every change. */
  readonly state: CouchLobbyState;
  /** Open the lobby, sync phone/pad seats, and broadcast to connected phones. */
  open(): void;
  /** Close the lobby without starting. */
  close(): void;
  /** Build the final roster, fire `onStart`, and optionally switch phones to `playPhase`. */
  start(): void;
  /** Set a setting to one of its `options`. No-op for unknown keys / values. */
  setSetting(key: string, value: string): void;
  /** Step to the next (`1`) or previous (`-1`) option for `key`. */
  cycleSetting(key: string, dir?: 1 | -1): void;
  /** Drive the lobby from the TV's own gamepad (menu bar / Siri Remote / keyboard). */
  handleInput(action: 'up' | 'down' | 'left' | 'right' | 'select' | 'back'): void;
  /** Poll `pads` (or `navigator.getGamepads()`) and sync seat occupancy. Call each frame while open. */
  update(pads?: (Gamepad | null)[]): void;
  /** Render a themed 1280×720 TV lobby onto `ctx`. */
  draw(ctx: CanvasRenderingContext2D, theme?: CouchLobbyTheme): void;
  /** Tear down listeners; safe to call multiple times. */
  destroy(): void;
}

interface CouchKitAPI {
  /** The main 1280x720 canvas (also returned by `document.getElementById('game')`). */
  readonly canvas: HTMLCanvasElement;

  /**
   * Configure pad transport settings (defaults to `{ transport: 'lan' }`, LAN-only).
   * Opt into `'relay'` (with a required `relay.url` you operate) or `'localTls'` for widgets
   * that require a browser Secure Context. Throws on invalid transport modes, a missing or invalid relay URL, or unexpected `relay` options.
   */
  configure(config: CouchKitConfig): CouchKitResolvedConfig;
  /** Active validated pad transport configuration. */
  config(): CouchKitResolvedConfig;

  /** URL phones open to join as a controller, or `''` when the pad server is not running. */
  padUrl(): string;
  /**
   * Canonical controller family for the connected gamepad at 0-based `navigator.getGamepads()` index `slot` (default `0`),
   * or `'generic'` when the slot is disconnected, out of range, invalid, or a Wi-Fi phone pad.
   */
  gamepadFamily(slot?: number): CouchControllerFamily;
  /**
   * Rumble pads and/or connected phones: a preset name, or a duration in milliseconds.
   * Omit `slot` (or pass `-1`) to broadcast to all seats; pass a player's `pad.index` (`>= 0`) to target only that seat.
   */
  haptic(kindOrMs: CouchHapticKind | number, slot?: number): void;

  /**
   * Play a synthesized tone.
   * @param freq Hz, default 440.
   * @param durationMs Default 100.
   * @param wave Default 0 (sine).
   * @param volume 0–1, default 0.25.
   * @param endFreq Hz to sweep toward; 0 (default) holds `freq`.
   * @param opts Pass to play a mixed voice that overlaps other sounds; omit to queue behind earlier tones.
   */
  playTone(freq?: number, durationMs?: number, wave?: CouchWave, volume?: number, endFreq?: number, opts?: CouchVoiceOptions): void;
  /**
   * Play a burst of filtered white noise.
   * @param durationMs Default 80.
   * @param volume 0–1, default 0.2.
   * @param cutoffHz Low-pass cutoff; 0 (default) disables the filter.
   * @param opts Mixed-voice options (see `CouchVoiceOptions`); `attack` becomes a swell, `release`/`decay` are ignored.
   */
  playNoise(durationMs?: number, volume?: number, cutoffHz?: number, opts?: CouchVoiceOptions): void;
  /** Seconds on the clock that `CouchVoiceOptions.at` schedules against, or -1 when the host has no audio clock. */
  audioTime(): number;
  /**
   * Counter that increases on background pause and resume and on every audio engine (re)start (0 without audio).
   * Pending mixed voices may have been dropped and the clock may have stalled: re-anchor sequencers when it changes.
   */
  audioEpoch(): number;
  /**
   * Fade out (about 30 ms, click-free) and drop every pending and sounding mixed voice, or only those on `bus`.
   * Legacy queued `playTone`/`playNoise` calls, samples, foley and `playMusic` are unaffected.
   */
  cancelVoices(bus?: 'music' | 'sfx'): void;
  /**
   * Play a bundled sound sample by name on the 12-voice polyphonic SFX pool.
   * @param volume 0–1, default 1.
   * @param options Optional priority for voice stealing when all 12 voices are active (default 0).
   */
  playSound(name: string, volume?: number, options?: CouchSoundOptions): void;
  /** Stop active `playSound` voices matching `name`, or all active sample SFX voices when `name` is omitted or `null`. */
  stopSound(name?: string | null): void;
  /** Set the sound-effects bus volume, clamped to 0–1. */
  setSfxVolume(volume: number): void;
  /** Loop bundled music by name (default `'jazz'`). `volume` is clamped to 0–1; omit to keep the current level. */
  playMusic(name?: string, volume?: number): void;
  /** Set the music bus volume, clamped to 0–1. */
  setMusicVolume(volume: number): void;
  stopMusic(): void;
  /** Play a built-in procedural foley preset (`uiTick`, `confirm`, `error`, `cardSlide`, `chipClink`, `buzzer`, `fanfare`). */
  playFoley(name: CouchFoleyPreset): void;
  /** Smoothly dip music volume to `factor` (0.05–1, default 0.35) for `durationMs` (50–5000, default 450). */
  duckMusic(factor?: number, durationMs?: number): void;

  /**
   * Draw a QR code onto a canvas. Returns false when unsupported or on failure.
   * @param size Edge length in pixels, default 120.
   * @param darkColor Default `'#111111'`.
   * @param lightColor Default `'#ffffff'`.
   */
  drawQR(
    ctx: CanvasRenderingContext2D,
    text: string,
    x: number,
    y: number,
    size?: number,
    darkColor?: string,
    lightColor?: string,
  ): boolean;
  /** Decode a `data:` URL into a drawable image. The 64-entry URL cache invalidates evicted handles. */
  loadImage(dataUrl: string): CouchImage | null;
  /** Read a UTF-8 text file that sits next to the game script, or null if missing. */
  loadText(filename: string): string | null;

  /** Latest profile a phone in `slot` has shared, or null. */
  getPadProfile(slot: number): CouchPadProfile | null;
  /** Called whenever a phone shares or updates its profile. */
  onPadProfile(cb: (slot: number, profile: CouchPadProfile) => void): void;
  /** Game Center player on the host, or null when not signed in or unsupported. */
  hostProfile(): CouchHostProfile | null;

  /** Report a Game Center leaderboard score (truncated to an integer). */
  submitScore(leaderboardId: string, value: number): void;
  /** Report Game Center achievement progress; `percent` defaults to 100. */
  unlockAchievement(achievementId: string, percent?: number): void;
  /** Present the Game Center dashboard. */
  showGameCenter(): void;

  /** Frame timing from the native host, or null when unavailable. */
  perf(): CouchPerfMetrics | null;
  /** Latency figures for each connected phone seat, ordered by slot; empty when none is connected or the host has
   * no pad server. */
  padStats(): CouchPadSeatStats[];

  /**
   * Draw a controller-style button badge centered at (x, y).
   * @param r Radius in pixels, default 12 (minimum 6).
   * @param button Default `'A'`.
   * @param style Default `'xbox'`.
   * Arguments after `style` are ignored. While `ctx` is recording, the arguments follow the
   * `beginDrawList()` primitive rule.
   */
  drawPadBadge(
    ctx: CanvasRenderingContext2D,
    x: number,
    y: number,
    r?: number,
    button?: CouchPadButton,
    style?: CouchPadStyle,
  ): void;
  /** tvOS: whether the Menu button exits the app (true) or is delivered to the game (false). */
  setMenuExitsApp(exits: boolean): void;
  /**
   * Set the target frame rate at runtime, snapped to the nearest even divisor of the display rate: 15, 20, 30 or 60
   * on a 60 Hz TV (ties go to the higher rate), capped at the display's maximum. An even 30 looks smoother than an
   * uneven 40–60. `0` restores the host's configured rate (60 by default). Returns the rate applied, or `null` when
   * the request is refused (negative, non-finite or not a number) or no native host is present (the browser player).
   * Applies to `CADisplayLink.preferredFramesPerSecond` on tvOS, the tick timer in `couchkit-preview`, and the
   * synthetic frame step in `couchkit-harness`.
   */
  setFrameRate(fps: number): number | null;

  /** Replace the phone pad page with custom HTML. */
  setPadHTML(html: string): void;
  /**
   * Serve a declarative controller (see `CouchPadLayoutSpec`) at the pad URL in place of the default pad.
   * A string must be JSON text for a spec object. Phones that are already connected pick it up when they reload.
   */
  setPadLayout(spec: CouchPadLayoutSpec | string): void;
  /**
   * Send a message to the phone in `slot` (-1 broadcasts). Objects are `JSON.stringify`'d;
   * a string payload must already be valid JSON text and is sent as-is.
   * A `slot` that is `null`, `undefined`, or not a number sends nothing.
   * Pass `{ occupant }` for private data: it is delivered only while that occupant holds the seat.
   * Returns `false` when the message was dropped (no such seat, or the occupant no longer holds it).
   */
  sendToPad(slot: number, payload: CouchPadControlPayload | string | unknown, opts?: CouchPadSendOptions): boolean;
  /** Occupant id of the phone connected on `slot`, or `0` when the seat is empty. */
  padOccupant(slot: number): CouchPadOccupant;
  /**
   * Receive custom messages from phone pads. `data` is the parsed JSON, or null if `raw` is not JSON.
   * `occupant` is the sender's occupant id (`0` on hosts that do not report seat occupancy).
   */
  onPadMessage(cb: (slot: number, data: any, raw: string, occupant: CouchPadOccupant) => void): void;

  /** Registers a bundled or filesystem `.ttf` / `.otf` font for the process and returns its family name (or null). */
  loadFont(path: string): string | null;

  /**
   * Create a multiplayer lobby that tracks connected phones/gamepads, lets players set their name/color,
   * cycles game settings, and fills open seats with bots on `start()`. Returns a handle with a headless
   * state machine, an optional themed Canvas2D renderer, and a cooperating `'lobby'` phone widget.
   * See `docs/guide/controllers.md#multiplayer-lobby` for the wire protocol.
   */
  createLobby(opts: CouchLobbyOptions): CouchLobby;

  // --- Optional CouchKit3D companion surface members (present when Couch3DSurface / CouchBinaryAssets / CouchMemory are installed) ---

  /** WebGL 2 (or fallback WebGL 1) rendering context provided by the optional `CouchKit3D` companion package, or `null` if init failed. */
  readonly gl?: WebGL2RenderingContext | WebGLRenderingContext | null;
  /** Canvas-like shim backing `CouchKit.gl`; `width`/`height` match the WebGL drawing buffer dimensions (container × `renderScale`, e.g. 1920×1080 on Apple TV), not fixed 1280×720. */
  readonly canvas3d?: HTMLCanvasElement;
  /** Read a binary asset (e.g. `.glb`, `.png`) sitting next to the game script (CouchKit3D). */
  loadBinary?(path: string): ArrayBuffer | null;
  /** Decode PNG/JPEG/HEIC bytes (ArrayBuffer or TypedArray view) into raw RGBA8 pixels (CouchKit3D). */
  decodeImage?(data: ArrayBuffer | ArrayBufferView, opts?: CouchDecodeImageOptions): CouchDecodedImageData | null;
  /** Read and decode a bundled image into raw RGBA8 pixels (CouchKit3D). */
  loadImageData?(path: string, opts?: CouchDecodeImageOptions): CouchDecodedImageData | null;
  /** Return process memory stats (`footprint`, `resident`, `available` bytes) (CouchKit3D). */
  memoryInfo?(): CouchMemoryInfo | null;
  /** Ask JavaScriptCore to run a synchronous garbage collection cycle (CouchKit3D). */
  collectGarbage?(): void;
  /** Native skeletal pose composition kernel (`CouchKit3D`): composes parent-first TRS nodes (`U`, stride 10) into world matrices (`W`, stride 16). Throws `Error` on invalid buffers or indices. */
  poseCompose?(
    U: Float32Array | Float64Array,
    ord: Int32Array,
    pw: Int32Array,
    count: number,
    W: Float32Array | Float64Array,
  ): void;
  /** Native skeletal skinning palette kernel (`CouchKit3D`): multiplies world matrices `W[nodes[i]]` by inverse bind matrices `ibm` into packed 3×4 rows (`out`, stride 12). Throws `Error` on invalid buffers or indices. */
  posePalette?(
    W: Float32Array | Float64Array,
    nodes: Int32Array,
    ibm: Float32Array | Float64Array,
    out: Float32Array | Float64Array,
  ): void;
  /** Native skeletal clip-evaluation kernel (`CouchKit3D`): evaluates flattened compiled clip groups (`groups` stride 5: `[timeOff, timeLen, chanStart, chanEnd, step]`; `chans` stride 4: `[valOff, dstOff, width, node]`) at `time` into `dst`, advancing `cur`. Optionally copies `base` when `fresh`, or copies `consts` (stride 3: `[dstOff, width, node]`) from `base` when `!fresh`. Throws `Error` on invalid buffers, indices, or overlapping views. */
  poseEvalClip?(
    times: Float32Array | Float64Array,
    values: Float32Array | Float64Array,
    groups: Int32Array,
    chans: Int32Array,
    time: number,
    cur: Int32Array,
    dst: Float32Array | Float64Array,
    flags?: Uint8Array | null | undefined,
    base?: Float32Array | Float64Array | null | undefined,
    consts?: Int32Array | null | undefined,
    fresh?: boolean | undefined,
  ): void;
  /** Native skeletal pose blend kernel (`CouchKit3D`): blends translation (`tNodes` at `+0`), scale (`sNodes` at `+7`, both filtered by optional `flags`), and shortest-arc normalized quaternion rotation (`rNodes[0..rCount-1]` at `+3`) from `src` into `dst` (stride 10 per node). `rCount` is required whenever `rNodes` is provided. Throws `Error` on invalid buffers, indices, or overlapping views. */
  poseBlend?: {
    (
      dst: Float32Array | Float64Array,
      src: Float32Array | Float64Array,
      weight: number,
      tNodes: Int32Array | null | undefined,
      sNodes: Int32Array | null | undefined,
      rNodes: Int32Array,
      rCount: number,
      flags?: Uint8Array | null | undefined,
    ): void;
    (
      dst: Float32Array | Float64Array,
      src: Float32Array | Float64Array,
      weight: number,
      tNodes?: Int32Array | null | undefined,
      sNodes?: Int32Array | null | undefined,
      rNodes?: null | undefined,
      rCount?: 0 | null | undefined,
      flags?: Uint8Array | null | undefined,
    ): void;
  };
  /** Native skeletal quaternion renormalization kernel (`CouchKit3D`): renormalizes quaternions at `nodes[k] * 10 + 3` in `dst` in place. Throws `Error` on invalid buffers, indices, or overlapping views. */
  poseRenormRot?(
    dst: Float32Array | Float64Array,
    nodes: Int32Array,
    count: number,
  ): void;
}

declare var CouchKit: CouchKitAPI;
/** Published alongside `CouchKit.gl` when `Couch3DSurface` is installed (default `globalName: "gl"`). */
declare var gl: WebGL2RenderingContext | WebGLRenderingContext | null | undefined;

interface WindowEventMap {
  padmessage: CouchPadMessageEvent;
  padconnect: CouchPadConnectEvent;
  paddisconnect: CouchPadDisconnectEvent;
  padreplaced: CouchPadReplacedEvent;
}

interface DocumentEventMap {
  padmessage: CouchPadMessageEvent;
  padconnect: CouchPadConnectEvent;
  paddisconnect: CouchPadDisconnectEvent;
  padreplaced: CouchPadReplacedEvent;
}

interface CanvasDrawImage {
  drawImage(image: CouchImage, dx: number, dy: number): void;
  drawImage(image: CouchImage, dx: number, dy: number, dw: number, dh: number): void;
  drawImage(
    image: CouchImage,
    sx: number,
    sy: number,
    sw: number,
    sh: number,
    dx: number,
    dy: number,
    dw: number,
    dh: number,
  ): void;
}

interface CanvasFillStrokeStyles {
  createPattern(image: CouchImage, repetition: string | null): CanvasPattern | null;
}

interface CanvasTextDrawingStyles {
  /** Supported natively by `CouchCanvasEngine` (`'tabular-nums'` keeps clocks/scores fixed-width). */
  fontVariantNumeric: 'normal' | 'tabular-nums' | (string & {});
}

interface CanvasRenderingContext2D {
  /**
   * Begin capture-only recording of static Canvas2D commands on this context.
   * No pixels are mutated during recording, and outer context state is restored at `endDrawList()`.
   * While recording, arguments must already be primitives of the expected type, image sources must be
   * runtime-created, `setLineDash` is not allowed, and `roundRect` radii must be a single number. Outside the
   * subset the call throws `TypeError` and records nothing. This is a documented limit, not a security boundary.
   * In detail, every argument must already be a primitive of the expected type: a number,
   * a string, a boolean, or `undefined` for an optional argument. Any other value makes the command
   * throw a `TypeError` that names the command, and the command records nothing and charges nothing.
   * Exceptions: runtime `Path2D` objects, runtime-created image sources, and gradients or patterns, which
   * log a warning and are ignored. Every argument stored in a `Path2D` must be a primitive of the expected
   * type when a recording context draws it, or the draw throws a `TypeError` and records nothing.
   * No array is accepted: `setLineDash` throws `TypeError: setLineDash: not allowed while recording a draw
   * list; set the dash on the context that plays the list`, and `roundRect` radii (on the context or in a
   * `Path2D`) must be one number, or it throws `TypeError: roundRect: radii must be one number while
   * recording a draw list`.
   * `putImageData`, `drawQR`, nested `drawList`, `isPointInPath` and `isPointInStroke` are ignored
   * while recording without reading their arguments. Live contexts convert arguments as before.
   * Recorded `drawImage` reads current pixels and resolves omitted dimensions at replay.
   * Replay draws the pixels an image had when it was recorded, even after its `src` changes.
   * Eviction invalidates it.
   * Throws an `Error` if this context is already recording or 16 recordings are already open, and
   * `TypeError: beginDrawList: not allowed while this context is drawing a Path2D` when called from an argument
   * conversion inside a `Path2D` fill, stroke or clip on this context. A recording begun from any other argument
   * conversion takes the rest of that call, or the call throws a `TypeError` and records nothing.
   * A recording context draws only `Path2D` objects the runtime created; live contexts draw other `Path2D`
   * look-alikes (a Proxy or `Object.create()` derivative) as before.
   * In web-play, throws a `TypeError` before capture if a style property cannot be isolated.
   * v1 excludes gradients, patterns, shadows, `filter`, and `clip()` (ignored safely during recording).
   */
  beginDrawList(): void;
  /**
   * Finish capture-only recording and return an opaque `CouchDrawList` handle, or `null` when not recording,
   * when zero commands were recorded, or when the 64-live-list cap is exceeded.
   * Recording stops atomically on exceeding `8192` commands, `65536` path words or 512 KiB of combined
   * text, resolved font family and solid-color payload. Strings cost two bytes per UTF-16 unit.
   * Invalid colors cost nothing. Comma-separated RGB channels must use uniform units. Comma-separated
   * RGB and HSL reject `none`, including for alpha. Live and recording contexts share the same
   * 8192-word path queue on native and in web-play. Layout validation flushes the queue. Creating a
   * pattern from an unsized canvas returns null without flushing. Later commands are ignored after overflow.
   */
  endDrawList(): CouchDrawList | null;
  /**
   * Replay a recorded `CouchDrawList` in a single native call, optionally shifted by `(dx, dy)` in user space.
   * Preserves all caller context state (`save`/`restore` stack, styles, transforms, and current path) and
   * respects the caller's active transform, clip, and `globalAlpha`. Replay uses the last solid fill
   * and stroke colors under gradients or patterns. A recorded stroke uses the line dash of the context that
   * plays it. A disposed list or nested replay is ignored.
   * Throws `TypeError: drawList: argument must be a CouchDrawList returned by endDrawList()` for any other
   * value, including a `Proxy` or `Object.create` copy of a list; the value is never read.
   */
  drawList(list: CouchDrawList, dx?: number, dy?: number): void;
  /**
   * Throws `TypeError: setLineDash: not allowed while recording a draw list; set the dash on the context that
   * plays the list` while this context is recording. A recorded list strokes with the player's dash.
   */
  setLineDash(segments: number[]): void;
  /**
   * While recording, `radii` must be one number or omitted. Arrays and objects throw
   * `TypeError: roundRect: radii must be one number while recording a draw list` before they are read.
   */
  roundRect(x: number, y: number, w: number, h: number, radii?: number | DOMPointInit | (number | DOMPointInit)[]): void;
}
