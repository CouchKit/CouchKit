// TypeScript declarations for the CouchKit Phone Browser SDK (couchkit-phone.js).
// Reference this file when authoring custom `setPadHTML` pages or `CouchPhone.defineWidget` plugins.

/// <reference path="./couchkit.d.ts" />

type CouchPhoneConnectionStatus =
  | 'idle'
  | 'connecting'
  | 'open'
  | 'seated'
  | 'full'
  | 'reconnecting'
  | 'closed';

type CouchPhoneSoundMode = 'fallback' | 'always' | 'off';

type CouchPhoneHapticKind =
  | 'tap'
  | 'light'
  | 'select'
  | 'medium'
  | 'heavy'
  | 'success'
  | 'warn'
  | 'error'
  | (string & {});

interface CouchPhoneProfile {
  name: string;
  emoji: string;
  color: string;
  avatar: string | null;
}

interface CouchPhoneCompressAvatarOptions {
  /** Output square size in pixels (default `160`). */
  size?: number;
  /** Initial JPEG quality `0–1` (default `0.78`). */
  quality?: number;
  /** Target max byte budget under the 64 KiB WS frame limit (default `49152`). */
  maxBytes?: number;
  /** MIME type (default `'image/jpeg'`). */
  type?: string;
  /** Canvas fill color behind transparent pixels (default `'#111'`). */
  background?: string;
}

interface CouchPhoneHapticOptions {
  /** Force (`true`) or mute (`false`) the Web Audio fallback tick. */
  sound?: boolean;
  /** Internal flag set for unsolicited async pulses from the TV. */
  fromServer?: boolean;
}

interface CouchPhoneConnectOptions {
  url?: string;
  name?: string;
  profile?: boolean | Partial<CouchPhoneProfile>;
  tagToken?: boolean;
  hapticOnPulse?: boolean;
  minDelay?: number;
  maxDelay?: number;
  pingInterval?: number;
  deadAfter?: number;
  onState?: (status: CouchPhoneConnectionStatus, conn: CouchPhoneConnection) => void;
  onOpen?: (conn: CouchPhoneConnection) => void;
  onSeat?: (seat: number, conn: CouchPhoneConnection) => void;
  onFull?: (conn: CouchPhoneConnection) => void;
  onClose?: (conn: CouchPhoneConnection) => void;
  onMessage?: (data: any, conn: CouchPhoneConnection) => void;
  onHaptic?: (ms: number, conn: CouchPhoneConnection, vibrated: boolean) => void;
  /** After each timed ping/pong round trip. */
  onLatency?: (latency: CouchPhoneLatency, conn: CouchPhoneConnection) => void;
}

/** Ping/pong round trips over the last 32 pings, in ms; `null` until the first one. */
interface CouchPhoneLatency {
  readonly rttMs: number | null;
  readonly rttP50Ms: number | null;
  readonly rttP95Ms: number | null;
  readonly count: number;
}

interface CouchPhoneConnectionState {
  readonly status: CouchPhoneConnectionStatus;
  readonly seat: number;
  readonly connected: boolean;
  readonly token: string;
  readonly attempt: number;
}

interface CouchPhoneConnection {
  readonly token: string;
  send(obj: Record<string, unknown>): boolean;
  sendProfile(partial?: Partial<CouchPhoneProfile>): boolean;
  close(): void;
  state(): CouchPhoneConnectionState;
  /** Round-trip times measured with ping/pong. */
  latency(): CouchPhoneLatency;
}

interface CouchPhoneGamepadState {
  readonly mx: number;
  readonly my: number;
  readonly rx: number;
  readonly ry: number;
  readonly b: number;
}

/** Augment with custom widget names and their options alongside runtime registration. */
interface CouchPhoneWidgetRegistry {}

type CouchPhoneCustomWidget = {
  [K in Exclude<keyof CouchPhoneWidgetRegistry & string, CouchPadWidget['type']>]:
    CouchPadWidgetBase & { type: K } & CouchPhoneWidgetRegistry[K]
}[Exclude<keyof CouchPhoneWidgetRegistry & string, CouchPadWidget['type']>];

/** Built-in or custom widget accepted by `CouchPhone.mount` and `ctx.child`. */
type CouchPhoneWidget = CouchPadWidget | CouchPhoneCustomWidget;

/** Widget arrangement for one orientation or phase inside `CouchPhone.mount`. */
interface CouchPhoneLayoutBody {
  widgets?: CouchPhoneWidget[];
  left?: CouchPhoneWidget | CouchPhoneWidget[];
  center?: CouchPhoneWidget | CouchPhoneWidget[];
  right?: CouchPhoneWidget | CouchPhoneWidget[];
}

/** Layout specification for `CouchPhone.mount`, allowing custom widgets registered with `CouchPhone.defineWidget`. */
interface CouchPhoneLayoutSpec extends CouchPhoneLayoutBody {
  title?: string;
  name?: string;
  orientation?: CouchPadOrientation;
  haptics?: boolean;
  gripToggle?: boolean;
  className?: string;
  landscape?: CouchPhoneLayoutBody;
  portrait?: CouchPhoneLayoutBody;
  phases?: { [name: string]: Omit<CouchPhoneLayoutSpec, 'phases' | 'initialPhase'> };
  initialPhase?: string;
}

interface CouchPhoneWidgetContext {
  readonly id: string;
  setAxes(axis: 'left' | 'right', x: number, y: number): void;
  setBit(bit: number, on: boolean): void;
  action(name: string, extra?: Record<string, unknown>): boolean;
  send(obj: Record<string, unknown>): boolean;
  haptic(kind: CouchPhoneHapticKind | number): void;
  remember(data: Record<string, unknown>): void;
  blocked(): boolean;
  orientation(): 'landscape' | 'portrait';
  sub(key: string): CouchPhoneWidgetContext;
  child(cfg: CouchPhoneWidget, key: string): CouchPhoneWidgetInstance | null;
  register(key: string, fn: (data: any) => void): void;
}

interface CouchPhoneWidgetInstance {
  readonly id?: string;
  el: HTMLElement;
  patch?(data: Record<string, unknown>): void;
  cancel?(): void;
  recenter?(): void;
  mounted?(): void;
  destroy?(): void;
  wantsRecenterButton?: boolean;
}

type CouchPhoneWidgetFactory = (
  spec: Record<string, unknown>,
  ctx: CouchPhoneWidgetContext,
) => CouchPhoneWidgetInstance;

/** Optional capability metadata passed to `CouchPhone.defineWidget`. */
interface CouchPhoneWidgetMeta {
  /** Capabilities required by this widget (e.g. `['secureContext']`). */
  requires?: CouchPadCapability[];
}

interface CouchPhoneMountSpec extends CouchPhoneLayoutSpec {
  connect?: CouchPhoneConnectOptions;
  conn?: CouchPhoneConnection;
  onMessage?: (data: any, api: CouchPhoneMountHandle) => void;
  onAction?: (msg: Record<string, unknown>, api: CouchPhoneMountHandle) => void;
  onPhase?: (name: string | null, api: CouchPhoneMountHandle) => void;
}

interface CouchPhoneMountHandle {
  readonly conn: CouchPhoneConnection;
  readonly el: HTMLElement;
  setPhase(nameOrSpec: string | CouchPhoneLayoutSpec): boolean;
  /** Apply widget patches from a map (per-widget objects, or scalar/array shorthands wrapped as `{ value }`) or a JSON string. */
  patch(patches: Record<string, unknown> | string): boolean;
  recenter(): boolean;
  handleMessage(data: unknown): boolean;
  phase(): string | null;
  orientation(): 'landscape' | 'portrait';
  state(): CouchPhoneGamepadState;
  widget(id: string): CouchPhoneWidgetInstance | null;
  destroy(): void;
}

interface CouchPhoneAPI {
  readonly __couchkit: true;
  readonly version: string;
  readonly PROFILE_KEY: string;
  readonly GRIP_KEY: string;
  loadProfile(): CouchPhoneProfile;
  saveProfile(partial: Partial<CouchPhoneProfile>): CouchPhoneProfile;
  compressAvatar(
    fileOrDataUrl: File | Blob | string,
    opts?: CouchPhoneCompressAvatarOptions,
  ): Promise<string>;
  haptic(msOrKind: CouchPhoneHapticKind | number, opts?: CouchPhoneHapticOptions): boolean;
  setSoundMode(mode: CouchPhoneSoundMode): CouchPhoneSoundMode;
  unlockAudio(): Promise<boolean>;
  requestWakeLock(): Promise<boolean>;
  releaseWakeLock(): void;
  requestTiltPermission(): Promise<'granted' | 'denied'>;
  connect(opts?: CouchPhoneConnectOptions): CouchPhoneConnection;
  mount(root: HTMLElement | string | null | undefined, spec?: CouchPhoneMountSpec): CouchPhoneMountHandle;
  defineWidget(type: string, factory: CouchPhoneWidgetFactory, meta?: CouchPhoneWidgetMeta): void;
  /** True when the phone pad page is running in a browser Secure Context (`https://` or localhost). */
  isSecureContext(): boolean;
  /** Declared capability requirements for a registered widget `type`. */
  widgetRequirements(type: string): CouchPadCapability[];
}

declare var CouchPhone: CouchPhoneAPI;
