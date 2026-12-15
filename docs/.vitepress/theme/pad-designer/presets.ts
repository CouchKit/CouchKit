import { nextUid, type DesignerSpec } from './schema'

export interface PadPreset {
  id: string
  label: string
  blurb: string
  // Phase the designer opens on, when the spec's initialPhase is a waiting screen the TV
  // later switches away from. The exported spec keeps its own initialPhase.
  previewPhase?: string
  make: () => DesignerSpec
}

// Starter layouts mirroring the official recipes in docs/guide/controllers.md.
// Each make() returns a fresh spec with unique widget uids so repeated loads never collide.
export const PAD_PRESETS: readonly PadPreset[] = [
  {
    id: 'floating-stick',
    label: 'Floating Stick + Buttons',
    blurb: 'Dynamic stick that appears under the thumb, plus a 2×2 face-button grid.',
    make: () => ({
      title: 'Arena',
      orientation: 'auto',
      haptics: true,
      gripToggle: true,
      widgets: [
        {
          _uid: nextUid(),
          type: 'joystick',
          zone: 'left',
          axis: 'left',
          mode: 'dynamic',
          deadzone: 0.12,
          edgeHaptic: true,
          shoulder: { label: 'LB', bit: 4 },
        },
        {
          _uid: nextUid(),
          type: 'buttons',
          zone: 'right',
          layout: 'grid-2x2',
          items: [
            { label: 'Y', color: 'gold', bit: 3 },
            { label: 'B', color: 'red', bit: 1 },
            { label: 'X', color: 'blue', bit: 2 },
            { label: 'A', color: 'green', bit: 0 },
          ],
        },
      ],
    }),
  },
  {
    id: 'dpad-arcade',
    label: '8-Way D-Pad + Arcade Buttons',
    blurb: 'Classic D-pad on W3C bits 12–15 with two arcade action buttons.',
    make: () => ({
      title: 'Pixel Dungeon',
      orientation: 'landscape',
      haptics: true,
      gripToggle: true,
      widgets: [
        {
          _uid: nextUid(),
          type: 'dpad',
          zone: 'left',
          mode: '8way',
        },
        {
          _uid: nextUid(),
          type: 'buttons',
          zone: 'right',
          layout: 'row',
          items: [
            { label: 'B', sublabel: 'DASH', color: 'red', bit: 1 },
            { label: 'A', sublabel: 'JUMP', color: 'green', bit: 0 },
          ],
        },
      ],
    }),
  },
  {
    id: 'brake-tilt-gas',
    label: 'Brake · Tilt · Gas',
    blurb: 'Tilt steers on axes[0]; two big pedals map to the triggers.',
    make: () => ({
      title: 'Coast GP',
      orientation: 'landscape',
      haptics: true,
      gripToggle: true,
      widgets: [
        {
          _uid: nextUid(),
          type: 'button',
          zone: 'left',
          id: 'brake',
          label: 'BRAKE',
          color: 'red',
          bit: 6,
        },
        {
          _uid: nextUid(),
          type: 'tilt',
          zone: 'center',
          axis: 'left',
          maxAngle: 35,
          deadzone: 4,
          recenterButton: true,
        },
        {
          _uid: nextUid(),
          type: 'button',
          zone: 'right',
          id: 'gas',
          label: 'GAS',
          color: 'green',
          bit: 7,
        },
      ],
    }),
  },
  {
    id: 'card-table',
    label: 'Card Table',
    blurb: 'Private hold-to-peek hole cards with an amount stepper and a hold-to-confirm RAISE.',
    make: () => ({
      title: 'Card Night',
      orientation: 'portrait',
      haptics: true,
      gripToggle: true,
      widgets: [
        {
          _uid: nextUid(),
          type: 'cardTray',
          zone: 'center',
          id: 'hand',
          cards: ['?', '?'],
          peek: true,
        },
        {
          _uid: nextUid(),
          type: 'bettingBar',
          zone: 'center',
          id: 'bet',
          value: 20,
          step: 10,
          min: 20,
          max: 500,
          pot: 0,
          presets: ['MIN', '½ POT', 'POT', 'ALL-IN'],
          actions: [
            { id: 'fold', label: 'FOLD', color: 'dark', action: 'fold' },
            { id: 'call', label: 'CALL', color: 'blue', action: 'call' },
            { id: 'raise', label: 'RAISE', color: 'gold', action: 'raise', holdMs: 600 },
          ],
        },
      ],
    }),
  },
  {
    id: 'buzzer-trivia',
    label: 'Buzzer / Trivia',
    blurb: 'Lobby, buzz, and answer phases the TV switches between with couchLayout.',
    previewPhase: 'buzz',
    make: () => ({
      title: 'Quiz Night',
      orientation: 'portrait',
      haptics: true,
      gripToggle: true,
      widgets: [],
      initialPhase: 'lobby',
      phases: {
        lobby: {
          widgets: [
            {
              _uid: nextUid(),
              type: 'text',
              zone: 'center',
              id: 'status',
              text: 'Waiting for the host…',
              size: 'lg',
            },
            {
              _uid: nextUid(),
              type: 'prompt',
              zone: 'center',
              placeholder: 'Team name',
              submitLabel: 'JOIN',
              maxLength: 18,
              action: 'team',
            },
          ],
        },
        buzz: {
          widgets: [
            {
              _uid: nextUid(),
              type: 'buzzer',
              zone: 'center',
              id: 'buzzer',
              label: 'BUZZ',
              lockoutMs: 1500,
            },
          ],
        },
        answer: {
          widgets: [
            {
              _uid: nextUid(),
              type: 'choices',
              zone: 'center',
              id: 'q',
              prompt: '',
              action: 'answer',
              lockOnAnswer: true,
              choices: [{ label: 'A' }, { label: 'B' }, { label: 'C' }, { label: 'D' }],
            },
          ],
        },
      },
    }),
  },
  {
    id: 'dual-stick-fps',
    label: 'Dual-Stick FPS',
    blurb: 'Left stick moves, right stick aims; FIRE on RT, ADS on LT, jump/crouch/reload, and pause.',
    make: () => ({
      title: 'Frontline',
      orientation: 'landscape',
      haptics: true,
      gripToggle: true,
      widgets: [
        {
          _uid: nextUid(),
          type: 'joystick',
          zone: 'left',
          axis: 'left',
          mode: 'dynamic',
          deadzone: 0.12,
          label: 'MOVE',
          edgeHaptic: true,
          shoulder: { label: 'ADS', bit: 6 },
        },
        {
          _uid: nextUid(),
          type: 'buttons',
          zone: 'center',
          layout: 'grid-2x2',
          items: [
            { label: 'Y', sublabel: 'SWAP', color: 'gold', bit: 3 },
            { label: 'B', sublabel: 'CROUCH', color: 'red', bit: 1 },
            { label: 'X', sublabel: 'RELOAD', color: 'blue', bit: 2 },
            { label: 'A', sublabel: 'JUMP', color: 'green', bit: 0 },
          ],
        },
        {
          _uid: nextUid(),
          type: 'button',
          zone: 'center',
          id: 'pause',
          label: 'PAUSE',
          color: 'dark',
          size: 'sm',
          bit: 9,
        },
        {
          _uid: nextUid(),
          type: 'joystick',
          zone: 'right',
          axis: 'right',
          mode: 'static',
          deadzone: 0.08,
          label: 'AIM',
          shoulder: { label: 'FIRE', bit: 7 },
        },
      ],
    }),
  },
]

export function getPadPreset(id: string): PadPreset | undefined {
  return PAD_PRESETS.find((p) => p.id === id)
}
