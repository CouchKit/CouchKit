<script setup lang="ts">
import { ref, computed, watch, nextTick, onMounted, onUnmounted } from 'vue'
import { withBase } from 'vitepress'
import { activePlaySession, closeBrowserPlay, setBackgroundInert } from './browser-play-state'

const dialogEl = ref<HTMLElement | null>(null)
const theaterEl = ref<HTMLElement | null>(null)
const headEl = ref<HTMLElement | null>(null)
const bezelEl = ref<HTMLElement | null>(null)
const frameWrapEl = ref<HTMLElement | null>(null)
const standEl = ref<HTMLElement | null>(null)
const footEl = ref<HTMLElement | null>(null)
const muteBtn = ref<HTMLButtonElement | null>(null)
const newTabLink = ref<HTMLAnchorElement | null>(null)
const closeBtn = ref<HTMLButtonElement | null>(null)
const iframeEl = ref<HTMLIFrameElement | null>(null)
const quickstartLink = ref<HTMLAnchorElement | null>(null)
const muted = ref(false)
const headWrapped = ref(false)

let chromeObs: ResizeObserver | null = null
let measureRaf: number | null = null
let lastChromePx = 0

function measureChrome(): void {
  const theater = theaterEl.value
  const head = headEl.value
  const bezel = bezelEl.value
  const frameWrap = frameWrapEl.value
  const foot = footEl.value
  if (!theater || !head || !bezel || !frameWrap || !foot) return

  const headRect = head.getBoundingClientRect()
  const headCs = getComputedStyle(head)
  const headH = headRect.height + parseFloat(headCs.marginBottom || '0')
  headWrapped.value = headRect.height > 54

  const bezelChromeH = Math.max(
    28,
    bezel.getBoundingClientRect().height - frameWrap.getBoundingClientRect().height
  )
  const standH = standEl.value ? standEl.value.getBoundingClientRect().height : 0
  const footRect = foot.getBoundingClientRect()
  const footCs = getComputedStyle(foot)
  const footH = footRect.height + parseFloat(footCs.marginTop || '0')

  const overlayCs = dialogEl.value ? getComputedStyle(dialogEl.value) : null
  const overlayPadY = overlayCs
    ? parseFloat(overlayCs.paddingTop || '0') + parseFloat(overlayCs.paddingBottom || '0')
    : 24
  const vh = window.innerHeight || document.documentElement.clientHeight || 720
  const extraOverFivePct = Math.max(0, overlayPadY - vh * 0.05)

  const raw = Math.ceil(headH + bezelChromeH + standH + footH + extraOverFivePct) + 4
  const next = Math.max(148, Math.min(Math.floor(vh * 0.65), raw))

  if (Math.abs(next - lastChromePx) >= 1) {
    lastChromePx = next
    theater.style.setProperty('--ck-play-chrome', `${next}px`)
  }
}

function scheduleMeasureChrome(): void {
  if (measureRaf !== null) return
  measureRaf = window.requestAnimationFrame(() => {
    measureRaf = null
    measureChrome()
  })
}

function detachChromeObserver(): void {
  if (measureRaf !== null) {
    window.cancelAnimationFrame(measureRaf)
    measureRaf = null
  }
  chromeObs?.disconnect()
  chromeObs = null
  lastChromePx = 0
  headWrapped.value = false
}

function attachChromeObserver(): void {
  detachChromeObserver()
  measureChrome()
  if (typeof ResizeObserver === 'function') {
    chromeObs = new ResizeObserver(scheduleMeasureChrome)
    if (headEl.value) chromeObs.observe(headEl.value)
    if (footEl.value) chromeObs.observe(footEl.value)
    if (standEl.value) chromeObs.observe(standEl.value)
    if (dialogEl.value) chromeObs.observe(dialogEl.value)
  }
}

function onWindowResize(): void {
  if (!activePlaySession.value || !theaterEl.value) return
  theaterEl.value.style.removeProperty('--ck-play-chrome')
  lastChromePx = 0
  measureChrome()
}

const embedUrl = computed(() =>
  activePlaySession.value
    ? withBase(`/play/index.html?game=${encodeURIComponent(activePlaySession.value.game)}&embed=1`)
    : ''
)
const standaloneUrl = computed(() =>
  activePlaySession.value
    ? withBase(`/play/index.html?game=${encodeURIComponent(activePlaySession.value.game)}`)
    : ''
)

watch(activePlaySession, async (session) => {
  if (session) {
    muted.value = false
    await nextTick()
    attachChromeObserver()
    dialogEl.value?.focus()
    focusIframeCanvas()
  } else {
    detachChromeObserver()
  }
})

function focusIframeCanvas(): void {
  const frame = iframeEl.value
  if (!frame) return
  try {
    frame.focus()
    frame.contentWindow?.focus()
    frame.contentWindow?.postMessage({ type: 'couchkit-focus-canvas' }, window.location.origin)
  } catch (_) {}
}

function onIframeLoad(): void {
  focusIframeCanvas()
  window.setTimeout(focusIframeCanvas, 120)
}

function toggleMute(): void {
  muted.value = !muted.value
  try {
    iframeEl.value?.contentWindow?.postMessage(
      { type: 'couchkit-set-muted', muted: muted.value },
      window.location.origin
    )
  } catch (_) {}
  focusIframeCanvas()
}

function isModalControlFocused(): boolean {
  const active = document.activeElement
  return (
    active === muteBtn.value ||
    active === newTabLink.value ||
    active === closeBtn.value ||
    active === quickstartLink.value
  )
}

function shouldForwardGameKey(e: KeyboardEvent): boolean {
  if (e.metaKey || e.ctrlKey || e.altKey) return false
  if (e.key === 'Enter' || e.key === ' ' || e.key === 'Backspace') return true
  if (e.key.startsWith('Arrow')) return true
  return e.key.length === 1
}

function forwardKeyToIframe(eventType: 'keydown' | 'keyup', e: KeyboardEvent): void {
  if (!activePlaySession.value || isModalControlFocused()) return
  if (!shouldForwardGameKey(e)) return
  e.preventDefault()
  try {
    iframeEl.value?.contentWindow?.postMessage(
      { type: 'couchkit-key', eventType, key: e.key, code: e.code, shiftKey: e.shiftKey },
      window.location.origin
    )
  } catch (_) {}
  if (eventType === 'keydown') focusIframeCanvas()
}

function onDialogKeydown(e: KeyboardEvent): void {
  if (!activePlaySession.value) return
  if (e.key === 'Escape') {
    e.preventDefault()
    closeBrowserPlay()
    return
  }
  if (e.key === 'Tab') {
    const headerControls = [muteBtn.value, newTabLink.value, closeBtn.value].filter(
      (el): el is HTMLElement => !!el
    )
    const footerLink = quickstartLink.value
    if (headerControls.length === 0 && !footerLink) return
    const firstHeader = headerControls[0] ?? footerLink
    const lastHeader = headerControls[headerControls.length - 1] ?? footerLink
    const active = document.activeElement as HTMLElement | null

    if (!e.shiftKey) {
      if (active === lastHeader && active !== footerLink) {
        e.preventDefault()
        focusIframeCanvas()
      } else if (active === footerLink) {
        e.preventDefault()
        firstHeader?.focus()
      } else if (active === dialogEl.value) {
        e.preventDefault()
        firstHeader?.focus()
      }
    } else {
      if (active === firstHeader) {
        e.preventDefault()
        if (footerLink && footerLink !== firstHeader) {
          footerLink.focus()
        } else {
          focusIframeCanvas()
        }
      } else if (active === footerLink) {
        e.preventDefault()
        focusIframeCanvas()
      } else if (active === dialogEl.value) {
        e.preventDefault()
        ;(footerLink ?? lastHeader)?.focus()
      }
    }
    return
  }
  forwardKeyToIframe('keydown', e)
}

function onDialogKeyup(e: KeyboardEvent): void {
  forwardKeyToIframe('keyup', e)
}

function onWindowMessage(e: MessageEvent): void {
  if (!activePlaySession.value) return
  if (e.origin !== window.location.origin) return
  if (!iframeEl.value || e.source !== iframeEl.value.contentWindow) return
  if (!e.data || typeof e.data !== 'object') return

  if (e.data.type === 'couchkit-close-modal') {
    closeBrowserPlay()
  } else if (e.data.type === 'couchkit-iframe-tab') {
    if (e.data.shiftKey) {
      closeBtn.value?.focus()
    } else if (quickstartLink.value) {
      quickstartLink.value.focus()
    } else {
      muteBtn.value?.focus()
    }
  } else if (e.data.type === 'couchkit-mute-changed' && typeof e.data.muted === 'boolean') {
    muted.value = e.data.muted
  }
}

onMounted(() => {
  window.addEventListener('message', onWindowMessage)
  window.addEventListener('resize', onWindowResize)
})

onUnmounted(() => {
  window.removeEventListener('message', onWindowMessage)
  window.removeEventListener('resize', onWindowResize)
  detachChromeObserver()
  setBackgroundInert(false)
})
</script>

<template>
  <Teleport to="body">
    <div
      v-if="activePlaySession"
      ref="dialogEl"
      class="ck-play-overlay"
      role="dialog"
      aria-modal="true"
      tabindex="-1"
      :aria-label="`${activePlaySession.title} — Apple TV browser preview`"
      @click.self="closeBrowserPlay"
      @keydown="onDialogKeydown"
      @keyup="onDialogKeyup"
    >
      <div ref="theaterEl" class="ck-tv-theater">
        <!-- Floating top control bar -->
        <div ref="headEl" class="ck-play-head" :class="{ wrapped: headWrapped }">
          <div class="ck-play-head-left">
            <img class="ck-tv-mark" :src="withBase('/logo-dark.svg')" alt="" width="20" height="14" aria-hidden="true" />
            <strong>{{ activePlaySession.title }}</strong>
            <span class="ck-play-head-badge">TV Screen Preview</span>
            <span class="ck-play-head-controls">{{ activePlaySession.controls }}</span>
          </div>
          <div class="ck-play-head-right">
            <button
              ref="muteBtn"
              type="button"
              class="ck-play-mute"
              :class="{ muted }"
              :aria-pressed="muted"
              :aria-label="muted ? 'Unmute game audio' : 'Mute game audio'"
              @click="toggleMute"
            >
              <span aria-hidden="true">{{ muted ? '🔇' : '🔊' }}</span> {{ muted ? 'Muted' : 'Sound' }}
            </button>
            <a
              ref="newTabLink"
              class="ck-play-head-link"
              :href="standaloneUrl"
              target="_blank"
              rel="noopener"
            >
              Full tab <span aria-hidden="true">↗</span>
            </a>
            <button
              ref="closeBtn"
              type="button"
              class="ck-play-close"
              aria-label="Close browser player (Shift+Escape)"
              title="Close (Shift+Esc from inside game, or Esc)"
              @click="closeBrowserPlay"
            >
              <span>Close</span>
              <kbd>Shift+Esc</kbd>
            </button>
          </div>
        </div>

        <!-- Living-room 16:9 TV Bezel + Ambient Wall Backglow -->
        <div ref="bezelEl" class="ck-tv-bezel">
          <div ref="frameWrapEl" class="ck-play-frame-wrap">
            <iframe
              ref="iframeEl"
              class="ck-play-iframe"
              :src="embedUrl"
              :title="`${activePlaySession.title} playable browser demo`"
              allow="autoplay; gamepad"
              @load="onIframeLoad"
            ></iframe>
          </div>
          <div class="ck-tv-chin" aria-hidden="true">
            <span class="ck-tv-brand">
              <img class="ck-tv-chin-mark" :src="withBase('/logo-dark.svg')" alt="" width="13" height="9" />
              COUCHKIT
            </span>
            <span class="ck-tv-power-led"></span>
          </div>
        </div>

        <!-- Sleek TV Stand Pedestal -->
        <div ref="standEl" class="ck-tv-stand" aria-hidden="true">
          <div class="ck-tv-neck"></div>
          <div class="ck-tv-base"></div>
        </div>

        <!-- Subtle footer caption -->
        <div ref="footEl" class="ck-play-foot">
          <span>Click Start or play with a keyboard or gamepad. To play with phones, run it on your Mac — see the <a ref="quickstartLink" class="ck-play-foot-link" :href="withBase('/guide/quickstart')" @click="closeBrowserPlay">Quickstart</a>.</span>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.ck-play-overlay {
  position: fixed;
  inset: 0;
  z-index: 10020;
  background:
    radial-gradient(62% 52% at 50% 48%, rgba(124, 240, 200, 0.13) 0%, rgba(92, 184, 255, 0.08) 42%, rgba(3, 6, 13, 0.93) 100%),
    rgba(3, 6, 13, 0.9);
  backdrop-filter: blur(12px);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 12px 16px;
  overflow-y: auto;
  overscroll-behavior: contain;
  outline: none;
}

.ck-tv-theater {
  --ck-play-chrome: 148px;
  width: min(1140px, 95vw, calc((95vh - var(--ck-play-chrome)) * 16 / 9 + 18px));
  width: min(1140px, 95vw, calc((95dvh - var(--ck-play-chrome)) * 16 / 9 + 18px));
  max-height: 95vh;
  max-height: 95dvh;
  display: flex;
  flex-direction: column;
  align-items: center;
  color: #e6eefb;
}

.ck-play-head {
  width: 100%;
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 8px 14px;
  padding: 8px 14px;
  margin-bottom: 10px;
  border-radius: 999px;
  background: rgba(13, 20, 36, 0.88);
  border: 1px solid rgba(148, 163, 184, 0.2);
  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.45);
}

.ck-play-head.wrapped {
  border-radius: 16px;
}

.ck-play-head-left {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px 10px;
  min-width: 0;
  padding-left: 4px;
}

.ck-tv-mark {
  display: block;
  height: 14px;
  width: auto;
  flex-shrink: 0;
}

.ck-play-head-left strong {
  font-size: 14.5px;
  color: #f8fafc;
}

.ck-play-head-badge {
  font-size: 10.5px;
  font-weight: 700;
  letter-spacing: 0.05em;
  text-transform: uppercase;
  padding: 2px 9px;
  border-radius: 999px;
  color: #7cf0c8;
  background: rgba(124, 240, 200, 0.12);
  border: 1px solid rgba(124, 240, 200, 0.28);
}

.ck-play-head-controls {
  font-size: 12px;
  color: #9bb4d8;
}

@media (max-width: 1280px), (max-height: 760px) {
  .ck-tv-theater {
    --ck-play-chrome: 184px;
  }
  .ck-play-head {
    border-radius: 16px;
    padding: 6px 12px;
    gap: 5px 10px;
    margin-bottom: 8px;
  }
  .ck-play-head-left {
    gap: 6px 8px;
  }
  .ck-play-head-controls {
    font-size: 11px;
    line-height: 1.3;
  }
  .ck-play-head-right {
    gap: 7px;
  }
  .ck-play-mute,
  .ck-play-close {
    padding: 4px 9px;
    font-size: 11.5px;
  }
  .ck-play-head-link {
    font-size: 11.5px;
  }
  .ck-play-foot {
    margin-top: 6px;
    font-size: 11.5px;
  }
}

@media (max-width: 820px) {
  .ck-play-head {
    border-radius: 14px;
    padding: 8px 12px;
    gap: 6px 10px;
  }
  .ck-play-head-controls {
    flex-basis: 100%;
    font-size: 11px;
    line-height: 1.35;
  }
}

.ck-play-head-right {
  display: flex;
  align-items: center;
  gap: 9px;
  margin-left: auto;
}

.ck-play-mute {
  padding: 5px 11px;
  border-radius: 999px;
  border: 1px solid rgba(148, 163, 184, 0.26);
  background: #141f33;
  color: #e2ecf8;
  font-size: 12px;
  font-weight: 600;
  cursor: pointer;
  white-space: nowrap;
}

.ck-play-mute:hover {
  border-color: #7cf0c8;
}

.ck-play-mute.muted {
  opacity: 0.76;
  color: #9bb4d8;
}

.ck-play-head-link {
  font-size: 12px;
  font-weight: 600;
  color: #7cf0c8;
  text-decoration: none;
  white-space: nowrap;
}

.ck-play-head-link:hover {
  text-decoration: underline;
}

.ck-play-close {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 5px 12px;
  border-radius: 999px;
  border: 1px solid rgba(148, 163, 184, 0.28);
  background: #182338;
  color: #f1f5f9;
  font-size: 12px;
  font-weight: 700;
  cursor: pointer;
}

.ck-play-close:hover {
  border-color: #7cf0c8;
  background: #1e2d48;
}

.ck-play-mute:focus-visible,
.ck-play-head-link:focus-visible,
.ck-play-close:focus-visible,
.ck-play-foot-link:focus-visible {
  outline: 2px solid #7cf0c8;
  outline-offset: 2px;
}

.ck-play-close kbd {
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 10px;
  font-weight: 600;
  padding: 1px 5px;
  border-radius: 4px;
  background: rgba(15, 23, 42, 0.8);
  color: #9bb4d8;
  border: 1px solid rgba(148, 163, 184, 0.24);
}

/* Realistic ultra-thin brushed-graphite Living-Room TV Bezel */
.ck-tv-bezel {
  width: 100%;
  padding: 9px 9px 0;
  border-radius: 16px;
  background: linear-gradient(180deg, #2a3448 0%, #141a26 35%, #0c1018 100%);
  border: 1px solid rgba(255, 255, 255, 0.16);
  box-shadow:
    0 34px 90px rgba(0, 0, 0, 0.85),
    0 0 90px rgba(124, 240, 200, 0.12),
    inset 0 1px 0 rgba(255, 255, 255, 0.22);
}

.ck-play-frame-wrap {
  position: relative;
  width: 100%;
  aspect-ratio: 16 / 9;
  max-height: calc(95vh - var(--ck-play-chrome));
  max-height: calc(95dvh - var(--ck-play-chrome));
  border-radius: 8px;
  overflow: hidden;
  background: #050811;
  box-shadow: inset 0 0 0 1px rgba(0, 0, 0, 0.8);
}

.ck-play-iframe {
  width: 100%;
  height: 100%;
  border: 0;
  display: block;
}

.ck-tv-chin {
  height: 20px;
  display: flex;
  align-items: center;
  justify-content: center;
  position: relative;
}

.ck-tv-brand {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 9px;
  font-weight: 700;
  letter-spacing: 0.2em;
  color: rgba(148, 163, 184, 0.52);
}

.ck-tv-chin-mark {
  display: block;
  height: 9px;
  width: auto;
  opacity: 0.58;
  filter: saturate(0.45);
}

.ck-tv-power-led {
  position: absolute;
  right: 16px;
  width: 5px;
  height: 5px;
  border-radius: 50%;
  background: #f8fafc;
  opacity: 0.75;
  box-shadow: 0 0 6px #ffffff;
}

.ck-tv-stand {
  display: flex;
  flex-direction: column;
  align-items: center;
}

.ck-tv-neck {
  width: 76px;
  height: 12px;
  background: linear-gradient(180deg, #0b0f17 0%, #1e2636 100%);
  border-left: 1px solid rgba(255, 255, 255, 0.08);
  border-right: 1px solid rgba(255, 255, 255, 0.08);
}

.ck-tv-base {
  width: 240px;
  height: 7px;
  border-radius: 999px 999px 3px 3px;
  background: linear-gradient(90deg, #141b28 0%, #2d394f 50%, #141b28 100%);
  border-top: 1px solid rgba(255, 255, 255, 0.18);
  box-shadow: 0 8px 20px rgba(0, 0, 0, 0.75);
}

@media (max-width: 680px) {
  .ck-tv-stand {
    display: none;
  }
}

.ck-play-foot {
  margin-top: 10px;
  text-align: center;
  font-size: 12px;
  line-height: 1.45;
  color: #94a9c9;
  max-width: 860px;
}

.ck-play-foot-link {
  color: #7cf0c8;
  font-weight: 600;
  text-decoration: none;
  border-radius: 4px;
}

.ck-play-foot-link:hover {
  text-decoration: underline;
}

.ck-play-foot code {
  font-size: 11px;
  color: #c6d8f2;
  background: rgba(30, 41, 59, 0.7);
  padding: 1.5px 6px;
  border-radius: 4px;
}

@media (prefers-reduced-motion: reduce) {
  .ck-play-overlay,
  .ck-play-overlay * {
    animation: none !important;
    transition: none !important;
  }
}
</style>
