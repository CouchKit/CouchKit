import { ref, nextTick } from 'vue'

export const DEFAULT_CONTROLS: Record<string, string> = {
  CouchPoker: 'Lobby: Arrows + Enter · Table: P Peek · F Fold · C/Space Call · R Raise · ↑/↓ Bet',
  Tsumiki: 'Enter Start · ←/→ Move · ↓ Soft · Space Drop · ↑/X CW · Z CCW · C Hold · F Focus',
  CouchSudoku: 'Lobby: Arrows + Enter · Grid: Arrows/WASD · 1–9 Digit · Shift+1–9 Note · N Notes · H Hint',
  CouchWords: 'Lobby: Arrows + Enter · Board: Arrows Move · A–Z Place · Space Flip Dir · Enter Play',
  CouchShowcase: '1–4 Switch Page · Arrows Navigate · Enter Trigger · Space Alt · M Jazz Loop',
}

export interface BrowserPlayGameConfig {
  defaultPhoneOpen: boolean
  defaultOrientation: 'portrait' | 'landscape'
  phoneHint: string
  soloHint: string
}

export const GAME_STAGE_CONFIG: Record<string, BrowserPlayGameConfig> = {
  CouchPoker: {
    defaultPhoneOpen: true,
    defaultOrientation: 'portrait',
    phoneHint: 'Use companion phone (toggle Phone Off for keyboard)',
    soloHint: 'Solo keyboard & gamepad mode · Open ? Keys for controls',
  },
  CouchWords: {
    defaultPhoneOpen: true,
    defaultOrientation: 'portrait',
    phoneHint: 'Drag tiles on the companion phone · Open ? Keys for keyboard',
    soloHint: 'Solo keyboard & gamepad mode · Open ? Keys for controls',
  },
  CouchSudoku: {
    defaultPhoneOpen: true,
    defaultOrientation: 'portrait',
    phoneHint: 'Tap READY and START on phone · Keypad & keyboard both work',
    soloHint: 'Solo keyboard & gamepad mode · Open ? Keys for controls',
  },
  Tsumiki: {
    defaultPhoneOpen: true,
    defaultOrientation: 'portrait',
    phoneHint: 'Tap READY and START on phone · D-pad & keyboard both work',
    soloHint: 'Solo keyboard & gamepad mode · Open ? Keys for controls',
  },
  CouchShowcase: {
    defaultPhoneOpen: true,
    defaultOrientation: 'portrait',
    phoneHint: 'Press 2 for Pads · Cycle presets to live-switch phone controls',
    soloHint: 'Keyboard & gamepad mode · Open ? Keys for controls',
  },
}

export interface BrowserPlaySession {
  game: string
  title: string
  controls: string
  defaultPhoneOpen: boolean
  defaultOrientation: 'portrait' | 'landscape'
  phoneHint: string
  soloHint: string
}

export const activePlaySession = ref<BrowserPlaySession | null>(null)
let restoreTargetEl: HTMLElement | null = null

export function setBackgroundInert(inert: boolean): void {
  if (typeof document === 'undefined') return
  document.body.style.overflow = inert ? 'hidden' : ''
  const appRoot = document.getElementById('app')
  if (appRoot) {
    if (inert) {
      appRoot.setAttribute('inert', '')
      appRoot.setAttribute('aria-hidden', 'true')
    } else {
      appRoot.removeAttribute('inert')
      appRoot.removeAttribute('aria-hidden')
    }
  }
}

export function openBrowserPlay(opts: {
  game: string
  title: string
  controls?: string
  defaultPhoneOpen?: boolean
  opener?: HTMLElement | null
}): void {
  const cfg = GAME_STAGE_CONFIG[opts.game]
  restoreTargetEl = opts.opener ?? (typeof document !== 'undefined' ? (document.activeElement as HTMLElement | null) : null)
  activePlaySession.value = {
    game: opts.game,
    title: opts.title,
    controls: opts.controls || DEFAULT_CONTROLS[opts.game] || 'Arrows + Enter / Space',
    defaultPhoneOpen: opts.defaultPhoneOpen ?? cfg?.defaultPhoneOpen ?? true,
    defaultOrientation: cfg?.defaultOrientation ?? 'portrait',
    phoneHint: cfg?.phoneHint ?? 'Use companion phone (toggle Phone Off for keyboard)',
    soloHint: cfg?.soloHint ?? 'Solo keyboard & gamepad mode · Open ? Keys for controls',
  }
  setBackgroundInert(true)
}

export function closeBrowserPlay(): void {
  if (!activePlaySession.value) return
  activePlaySession.value = null
  setBackgroundInert(false)
  const target = restoreTargetEl
  restoreTargetEl = null
  if (target && typeof target.focus === 'function') {
    void nextTick(() => {
      if (target.isConnected) target.focus()
    })
  }
}
