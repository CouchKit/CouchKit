/// <reference path="../../Sources/CouchKit/Resources/couchkit.d.ts" />
/// <reference path="../../Sources/CouchKit/Resources/couchkit-phone.d.ts" />

// Static type-check fixture verifying CouchPad widget declarations match runtime contracts.
const _padLayoutCheck = {
  orientation: 'landscape',
  left: {
    type: 'joystick',
    axis: 'left',
    deadzone: 0.2,
    shoulder: {
      id: 'dash',
      label: 'DASH',
      sublabel: 'L1',
      color: 'gold',
      action: 'dash',
      payload: { boost: true },
      haptic: false,
      disabled: false,
      holdMs: 200,
    },
  },
  center: {
    type: 'buzzer',
    label: 'BUZZ',
    sublabel: 'HOLD TO LOCK',
    color: 'red',
    action: 'buzz',
    payload: { team: 'red' },
    haptic: false,
    disabled: false,
    holdMs: 300,
    lockoutMs: 1500,
  },
  right: {
    type: 'joystick',
    axis: 'right',
    shoulder: { label: 'R1', bit: 5 },
  },
} satisfies CouchPadLayoutSpec;

const _buzzerDefaultsCheck: CouchPadBuzzerWidget = {
  type: 'buzzer',
  haptic: 'heavy',
};

const _buttonHapticVariants: CouchPadButtonItem[] = [
  { label: 'MUTE', action: 'a', haptic: false },
  { label: 'KIND', action: 'b', haptic: 'medium' },
  { label: 'MS', bit: 0, haptic: 20 },
];

const _transportConfigCheck: CouchKitConfig[] = [
  { transport: 'lan' },
  { transport: 'relay', relay: { url: 'https://relay.example.com' } },
  { transport: 'localTls' },
];
const _resolvedConfigCheck: CouchKitResolvedConfig = CouchKit.configure(_transportConfigCheck[1]);
// @ts-expect-error relay.url is required for the relay transport (no hosted default relay)
const _relayWithoutUrlCheck: CouchKitConfig = { transport: 'relay' };
const _currentConfigCheck: CouchKitResolvedConfig = CouchKit.config();

const _secureWidgetFallbackCheck: CouchPadLayoutSpec = {
  orientation: 'landscape',
  center: {
    type: 'tilt',
    maxAngle: 35,
    fallback: 'drag',
  },
  right: {
    type: 'button',
    label: 'SWING',
    action: 'swing',
    requires: ['secureContext'],
    fallback: 'flick',
  },
};

const _lobbyAutoReadyCheck: CouchLobbyOptions = {
  title: 'Card Night',
  autoReadyPhones: true,
};

declare global {
  interface CouchPhoneWidgetRegistry {
    swing: { sensitivity?: number };
  }
}

function _checkCustomPhoneWidgetMount(root: HTMLElement): void {
  CouchPhone.defineWidget(
    'swing',
    (cfg) => ({
      el: document.createElement('div'),
      patch: () => {
        void cfg.fallback;
      },
    }),
    { requires: ['secureContext'] },
  );
  const reqs: CouchPadCapability[] = CouchPhone.widgetRequirements('swing');
  const secure: boolean = CouchPhone.isSecureContext();
  const handle = CouchPhone.mount(root, {
    title: 'Bowling',
    center: { type: 'swing', id: 'bowl', fallback: 'flick' },
  });
  handle.setPhase({ center: { type: 'swing', id: 'bowl2' } });
  // @ts-expect-error Built-in button clusters require an array.
  CouchPhone.mount(root, { center: { type: 'buttons', items: 42 } });
  // @ts-expect-error Custom registrations must preserve built-in tilt options.
  handle.setPhase({ center: { type: 'tilt', maxAngle: 'wide' } });
  void reqs;
  void secure;
}

void _padLayoutCheck;
void _buzzerDefaultsCheck;
void _buttonHapticVariants;
void _lobbyAutoReadyCheck;
void _transportConfigCheck;
void _relayWithoutUrlCheck;
void _resolvedConfigCheck;
void _currentConfigCheck;
void _secureWidgetFallbackCheck;
void _checkCustomPhoneWidgetMount;

export {};
