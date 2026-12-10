import { ref, nextTick } from 'vue'

export const DEFAULT_CONTROLS: Record<string, string> = {
  CouchPoker: 'Lobby: Arrows + Enter · Table: P Peek · F Fold · C/Space Call · R Raise · ↑/↓ Bet',
  Tsumiki: 'Enter Start · ←/→ Move · ↓ Soft · Space Drop · ↑/X CW · Z CCW · C Hold · F Focus',
  CouchSudoku: 'Lobby: Arrows + Enter · Grid: Arrows/WASD · 1–9 Digit · Shift+1–9 Note · N Notes · H Hint',
  CouchWords: 'Lobby: Arrows + Enter · Board: Arrows Move · A–Z Place · Space Flip Dir · Enter Play',
  CouchShowcase: '1–4 Switch Page · Arrows Navigate · Enter Trigger · Space Alt · M Jazz Loop',
}

export interface BrowserPlaySession {
  game: string
  title: string
  controls: string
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
  opener?: HTMLElement | null
}): void {
  restoreTargetEl = opts.opener ?? (typeof document !== 'undefined' ? (document.activeElement as HTMLElement | null) : null)
  activePlaySession.value = {
    game: opts.game,
    title: opts.title,
    controls: opts.controls || DEFAULT_CONTROLS[opts.game] || 'Arrows + Enter / Space',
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
