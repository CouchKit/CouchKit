<script setup lang="ts">
import { ref, computed, watch, nextTick, onMounted, onUnmounted } from 'vue'
import { withBase } from 'vitepress'
import { activePlaySession, closeBrowserPlay, setBackgroundInert } from './browser-play-state'
import CompanionPhoneBezel, { type CompanionPadConfig, type PhoneStorageSnapshot } from './CompanionPhoneBezel.vue'

const dialogEl = ref<HTMLElement | null>(null)
const theaterEl = ref<HTMLElement | null>(null)
const headEl = ref<HTMLElement | null>(null)
const footEl = ref<HTMLElement | null>(null)
const phoneToggleBtn = ref<HTMLButtonElement | null>(null)
const rotateBtn = ref<HTMLButtonElement | null>(null)
const keysBtn = ref<HTMLButtonElement | null>(null)
const muteBtn = ref<HTMLButtonElement | null>(null)
const newTabLink = ref<HTMLAnchorElement | null>(null)
const closeBtn = ref<HTMLButtonElement | null>(null)
const iframeEl = ref<HTMLIFrameElement | null>(null)
const quickstartLink = ref<HTMLAnchorElement | null>(null)
const companionRef = ref<InstanceType<typeof CompanionPhoneBezel> | null>(null)

const muted = ref(false)
const audioUnlocked = ref(true)
const safariAudioHint = ref(false)
const keysOpen = ref(false)
const phoneOpen = ref(true)
const phoneOrientation = ref<'portrait' | 'landscape'>('portrait')
const lockedOrientationMode = ref<'auto' | 'portrait' | 'landscape'>('auto')
const padConfig = ref<CompanionPadConfig | null>(null)
const headWrapped = ref(false)
// Persists companion phone storage across Phone: Off -> On toggles within one modal session
// (cleared when modal closes/switches games) so mid-hand reconnects reclaim the original seat token.
const phoneSessionStorage = ref<PhoneStorageSnapshot>({ local: {}, session: {} })

interface StageGeometry {
  theaterW: number
  stacked: boolean
  showStand: boolean
  tvCanvasW: number
  tvCanvasH: number
  phoneScreenW: number
  phoneScreenH: number
  phoneScale: number
  stageGap: number
}

const stageGeom = ref<StageGeometry>({
  theaterW: 1140,
  stacked: false,
  showStand: true,
  tvCanvasW: 900,
  tvCanvasH: 506,
  phoneScreenW: 256,
  phoneScreenH: 554,
  phoneScale: 256 / 390,
  stageGap: 24,
})

let layoutObs: ResizeObserver | null = null
let layoutRaf: number | null = null
let safariHintTimer: ReturnType<typeof setTimeout> | null = null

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

const activeControlsHint = computed(() => {
  const s = activePlaySession.value
  if (!s) return ''
  return phoneOpen.value ? s.phoneHint : s.soloHint
})

const audioNeedsUnlock = computed(() => !muted.value && !audioUnlocked.value)

function computeStageGeometry(): void {
  if (typeof window === 'undefined' || !activePlaySession.value) return
  const vw = window.innerWidth || document.documentElement.clientWidth || 1280
  const vh = window.innerHeight || document.documentElement.clientHeight || 720

  const headRect = headEl.value?.getBoundingClientRect()
  const headCs = headEl.value ? getComputedStyle(headEl.value) : null
  const headH = headRect
    ? headRect.height + parseFloat(headCs?.marginBottom || '0')
    : 48
  headWrapped.value = (headRect?.height ?? 0) > 60

  const footRect = footEl.value?.getBoundingClientRect()
  const footCs = footEl.value ? getComputedStyle(footEl.value) : null
  const footH = footRect
    ? footRect.height + parseFloat(footCs?.marginTop || '0')
    : 26

  const overlayCs = dialogEl.value ? getComputedStyle(dialogEl.value) : null
  const overlayPadY = overlayCs
    ? parseFloat(overlayCs.paddingTop || '0') + parseFloat(overlayCs.paddingBottom || '0')
    : 24
  const overlayPadX = overlayCs
    ? parseFloat(overlayCs.paddingLeft || '0') + parseFloat(overlayCs.paddingRight || '0')
    : 32

  const maxTheaterW = Math.min(
    phoneOpen.value ? 1380 : 1140,
    Math.floor(vw * (phoneOpen.value ? 0.96 : 0.95)),
    Math.max(320, vw - overlayPadX)
  )
  const maxTheaterH = Math.min(Math.floor(vh * 0.95), Math.max(320, vh - overlayPadY))
  const availH = Math.max(240, maxTheaterH - Math.ceil(headH + footH) - 4)

  // Device bezel chrome constants (matching CSS below)
  const tvPadX = 20 // 9px padding * 2 + 2px border
  const tvTopAndChin = 31 // 9px top + 20px chin + 2px border
  const cueH = 18 // TV SCREEN / PHONE CONTROLLER micro-header

  if (!phoneOpen.value) {
    const showStand = vw > 680 && vh >= 520
    const standH = showStand ? 19 : 0
    const maxTvH = Math.max(180, availH - cueH - tvTopAndChin - standH)
    const maxTvW = Math.max(320, maxTheaterW - tvPadX)
    const tvCanvasW = Math.floor(Math.min(maxTvW, (maxTvH * 16) / 9))
    const tvCanvasH = Math.floor((tvCanvasW * 9) / 16)
    stageGeom.value = {
      theaterW: Math.min(maxTheaterW, Math.max(tvCanvasW + tvPadX, Math.min(maxTheaterW, 920))),
      stacked: false,
      showStand,
      tvCanvasW,
      tvCanvasH,
      phoneScreenW: 0,
      phoneScreenH: 0,
      phoneScale: 1,
      stageGap: 0,
    }
    return
  }

  const isLandscape = phoneOrientation.value === 'landscape'
  const phoneLogicalW = isLandscape ? 844 : 390
  const phoneLogicalH = isLandscape ? 390 : 844
  const phonePadX = isLandscape ? 31 : 21 // landscape: 18+10+3; portrait: 9+9+3
  const phonePadY = isLandscape ? 21 : 31 // landscape: 9+9+3; portrait: 18+10+3

  // Portrait phone: side-by-side on desktop/wide tablet (>= 960px), compact stacked below 960px.
  if (!isLandscape && vw >= 960) {
    const gap = vw >= 1360 ? 28 : 22
    const showStand = true
    const standH = 19
    const maxPhoneScreenH = Math.max(220, Math.min(phoneLogicalH, availH - cueH - phonePadY))
    let phoneScale = maxPhoneScreenH / phoneLogicalH
    let phoneScreenW = Math.round(phoneLogicalW * phoneScale)
    let phoneScreenH = Math.round(phoneLogicalH * phoneScale)

    // Keep TV >= 680px wide whenever the viewport allows it.
    const minTvCanvasW = maxTheaterW >= 1000 ? 680 : 480
    const maxPhoneOuterW = Math.max(190, maxTheaterW - (minTvCanvasW + tvPadX) - gap)
    if (phoneScreenW + phonePadX > maxPhoneOuterW) {
      phoneScale = Math.max(0.32, (maxPhoneOuterW - phonePadX) / phoneLogicalW)
      phoneScreenW = Math.round(phoneLogicalW * phoneScale)
      phoneScreenH = Math.round(phoneLogicalH * phoneScale)
    }

    const remTvW = Math.max(320, maxTheaterW - (phoneScreenW + phonePadX) - gap - tvPadX)
    const maxTvH = Math.max(200, availH - cueH - tvTopAndChin - standH)
    const tvCanvasW = Math.floor(Math.min(remTvW, (maxTvH * 16) / 9))
    const tvCanvasH = Math.floor((tvCanvasW * 9) / 16)

    const contentRowW = tvCanvasW + tvPadX + gap + phoneScreenW + phonePadX
    stageGeom.value = {
      theaterW: Math.min(maxTheaterW, Math.max(contentRowW, Math.min(maxTheaterW, 980))),
      stacked: false,
      showStand,
      tvCanvasW,
      tvCanvasH,
      phoneScreenW,
      phoneScreenH,
      phoneScale,
      stageGap: gap,
    }
    return
  }

  // Landscape phone on wide low-height screens (width >= 1180px && height < 820px, e.g. 1280x720):
  // keep side-by-side (~460-480 x 215-225 px phone beside >= 680 px TV) only when both fit without clipping.
  const minLandscapePhoneOuterW = Math.ceil((phoneLogicalW * 200) / phoneLogicalH) + phonePadX
  const sideBySideGap = 22
  const minLandscapeRowW = 680 + tvPadX + sideBySideGap + minLandscapePhoneOuterW
  if (isLandscape && vw >= 1180 && vh < 820 && maxTheaterW >= minLandscapeRowW) {
    const gap = sideBySideGap
    const showStand = true
    const standH = 19
    const targetPhoneOuterW = Math.min(504, Math.max(minLandscapePhoneOuterW, maxTheaterW - (688 + tvPadX) - gap))
    const maxPhoneScreenW = Math.min(phoneLogicalW, targetPhoneOuterW - phonePadX)
    const maxPhoneScreenH = Math.max(200, availH - cueH - phonePadY)
    const phoneScale = Math.min(maxPhoneScreenW / phoneLogicalW, maxPhoneScreenH / phoneLogicalH)
    const phoneScreenW = Math.round(phoneLogicalW * phoneScale)
    const phoneScreenH = Math.round(phoneLogicalH * phoneScale)

    const remTvW = Math.max(680, maxTheaterW - (phoneScreenW + phonePadX) - gap - tvPadX)
    const maxTvH = Math.max(220, availH - cueH - tvTopAndChin - standH)
    const tvCanvasW = Math.floor(Math.min(remTvW, (maxTvH * 16) / 9))
    const tvCanvasH = Math.floor((tvCanvasW * 9) / 16)

    const contentRowW = tvCanvasW + tvPadX + gap + phoneScreenW + phonePadX
    stageGeom.value = {
      theaterW: Math.min(maxTheaterW, contentRowW),
      stacked: false,
      showStand,
      tvCanvasW,
      tvCanvasH,
      phoneScreenW,
      phoneScreenH,
      phoneScale,
      stageGap: gap,
    }
    return
  }

  // Docked centered below TV (landscape on tall screens >= 820px or narrow < 1180px, or narrow portrait < 960px).
  const gap = 14
  const showStand = false // Reclaim 19px when phone docks underneath TV
  const totalChromeY = cueH * 2 + tvTopAndChin + phonePadY + gap
  const usableY = Math.max(260, availH - totalChromeY)

  // Target >= 200px landscape phone height while keeping TV >= 680px wide when viewport permits.
  let phoneScreenH: number
  let phoneScreenW: number
  let phoneScale: number
  if (isLandscape) {
    const minTvHFor680 = vw >= 760 ? Math.ceil((680 * 9) / 16) : 210
    const maxPhoneH = Math.max(200, usableY - minTvHFor680)
    const targetPhoneH = Math.min(250, Math.max(205, Math.min(maxPhoneH, Math.floor(usableY * 0.36))))
    phoneScale = Math.min(
      targetPhoneH / phoneLogicalH,
      (maxTheaterW - phonePadX) / phoneLogicalW,
      1
    )
    phoneScreenW = Math.round(phoneLogicalW * phoneScale)
    phoneScreenH = Math.round(phoneLogicalH * phoneScale)
  } else {
    const targetPhoneH = Math.max(200, Math.floor(usableY * 0.44))
    phoneScale = Math.min(
      targetPhoneH / phoneLogicalH,
      (maxTheaterW - phonePadX) / phoneLogicalW,
      0.7
    )
    phoneScreenW = Math.round(phoneLogicalW * phoneScale)
    phoneScreenH = Math.round(phoneLogicalH * phoneScale)
  }

  const maxTvH = Math.max(180, usableY - phoneScreenH)
  const maxTvW = Math.max(300, maxTheaterW - tvPadX)
  const tvCanvasW = Math.floor(Math.min(maxTvW, (maxTvH * 16) / 9))
  const tvCanvasH = Math.floor((tvCanvasW * 9) / 16)

  stageGeom.value = {
    theaterW: Math.min(maxTheaterW, Math.max(tvCanvasW + tvPadX, phoneScreenW + phonePadX, Math.min(maxTheaterW, 1140))),
    stacked: true,
    showStand,
    tvCanvasW,
    tvCanvasH,
    phoneScreenW,
    phoneScreenH,
    phoneScale,
    stageGap: gap,
  }
}

function scheduleLayout(): void {
  if (layoutRaf !== null) return
  layoutRaf = window.requestAnimationFrame(() => {
    layoutRaf = null
    computeStageGeometry()
  })
}

function detachLayoutObserver(): void {
  if (layoutRaf !== null) {
    window.cancelAnimationFrame(layoutRaf)
    layoutRaf = null
  }
  layoutObs?.disconnect()
  layoutObs = null
  headWrapped.value = false
}

function attachLayoutObserver(): void {
  detachLayoutObserver()
  computeStageGeometry()
  if (typeof ResizeObserver === 'function') {
    layoutObs = new ResizeObserver(scheduleLayout)
    if (headEl.value) layoutObs.observe(headEl.value)
    if (footEl.value) layoutObs.observe(footEl.value)
    if (dialogEl.value) layoutObs.observe(dialogEl.value)
  }
}

function postToTv(msg: Record<string, unknown>): void {
  const win = iframeEl.value?.contentWindow
  if (!win) return
  try {
    win.postMessage(msg, window.location.origin)
  } catch (_) {}
}

function focusIframeCanvas(): void {
  const frame = iframeEl.value
  if (!frame) return
  try {
    frame.focus()
    frame.contentWindow?.focus()
    postToTv({ type: 'couchkit-focus-canvas' })
  } catch (_) {}
}

function attachCompanionBridge(): void {
  if (phoneOpen.value) {
    postToTv({ type: 'couchkit-companion-attach' })
  } else {
    postToTv({ type: 'couchkit-companion-detach' })
  }
}

function onIframeLoad(): void {
  attachCompanionBridge()
  focusIframeCanvas()
  window.setTimeout(focusIframeCanvas, 120)
}

function togglePhone(): void {
  phoneOpen.value = !phoneOpen.value
  keysOpen.value = false
  if (phoneOpen.value) {
    postToTv({ type: 'couchkit-companion-attach' })
    postToTv({ type: 'couchkit-request-pad-config' })
  } else {
    postToTv({ type: 'couchkit-pad-detach' })
    postToTv({ type: 'couchkit-companion-detach' })
    focusIframeCanvas()
  }
  void nextTick(computeStageGeometry)
}

function toggleRotate(): void {
  phoneOrientation.value = phoneOrientation.value === 'portrait' ? 'landscape' : 'portrait'
  void nextTick(computeStageGeometry)
}

function toggleKeys(): void {
  keysOpen.value = !keysOpen.value
}

function onSoundClick(): void {
  if (audioNeedsUnlock.value) {
    postToTv({ type: 'couchkit-unlock-audio' })
    window.setTimeout(() => {
      if (!muted.value && !audioUnlocked.value) {
        safariAudioHint.value = true
        if (safariHintTimer) clearTimeout(safariHintTimer)
        safariHintTimer = setTimeout(() => {
          safariAudioHint.value = false
        }, 4200)
      }
    }, 120)
    return
  }
  muted.value = !muted.value
  postToTv({ type: 'couchkit-set-muted', muted: muted.value })
  focusIframeCanvas()
}

function onPhoneWsOpen(connId: string): void {
  if (!phoneOpen.value) return
  postToTv({ type: 'couchkit-pad-open', connId })
}

function onPhoneWsSend(payload: { connId: string; raw: string }): void {
  // Allow clean { t: 'bye' } teardown frame even after phoneOpen flips false.
  if (!phoneOpen.value && !payload.raw.includes('"bye"')) return
  postToTv({ type: 'couchkit-pad-frame', connId: payload.connId, raw: payload.raw })
}

function onPhoneStorageSync(payload: {
  op: 'set' | 'remove' | 'clear'
  area: 'local' | 'session'
  key?: string
  value?: string
}): void {
  const bucket = phoneSessionStorage.value[payload.area]
  if (payload.op === 'set' && payload.key !== undefined && payload.value !== undefined) {
    bucket[payload.key] = payload.value
  } else if (payload.op === 'remove' && payload.key !== undefined) {
    delete bucket[payload.key]
  } else if (payload.op === 'clear') {
    phoneSessionStorage.value[payload.area] = {}
  }
}

function onPhoneWsClose(connId: string): void {
  postToTv({ type: 'couchkit-pad-close', connId, clearReservation: !phoneOpen.value })
}

function onPhoneMeta(payload: {
  phase: string | null
  orientationMode: 'auto' | 'portrait' | 'landscape'
  orientation: string | null
}): void {
  lockedOrientationMode.value = payload.orientationMode
  if (payload.orientationMode === 'landscape' || payload.orientationMode === 'portrait') {
    if (phoneOrientation.value !== payload.orientationMode) {
      phoneOrientation.value = payload.orientationMode
      void nextTick(computeStageGeometry)
    }
  }
}

function onPhoneInteraction(): void {
  postToTv({ type: 'couchkit-phone-interaction' })
}

function onPhoneKey(payload: {
  eventType: 'keydown' | 'keyup'
  key: string
  code: string
  shiftKey: boolean
}): void {
  if (!activePlaySession.value) return
  postToTv({
    type: 'couchkit-key',
    eventType: payload.eventType,
    key: payload.key,
    code: payload.code,
    shiftKey: payload.shiftKey,
  })
}

function onPhoneTab(shiftKey: boolean): void {
  if (shiftKey) {
    focusIframeCanvas()
  } else if (quickstartLink.value) {
    quickstartLink.value.focus()
  } else {
    headerControls()[0]?.focus()
  }
}

function headerControls(): HTMLElement[] {
  return [
    phoneToggleBtn.value,
    phoneOpen.value ? rotateBtn.value : null,
    keysBtn.value,
    muteBtn.value,
    newTabLink.value,
    closeBtn.value,
  ].filter((el): el is HTMLElement => !!el)
}

function isModalControlFocused(): boolean {
  const active = document.activeElement
  if (!active) return false
  return headerControls().includes(active as HTMLElement) || active === quickstartLink.value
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
  postToTv({ type: 'couchkit-key', eventType, key: e.key, code: e.code, shiftKey: e.shiftKey })
  if (eventType === 'keydown') focusIframeCanvas()
}

function onDialogKeydown(e: KeyboardEvent): void {
  if (!activePlaySession.value) return
  if (e.key === 'Escape') {
    e.preventDefault()
    if (keysOpen.value && !e.shiftKey) {
      keysOpen.value = false
      keysBtn.value?.focus()
      return
    }
    closeBrowserPlay()
    return
  }
  if (e.key === 'Tab') {
    const controls = headerControls()
    const footerLink = quickstartLink.value
    if (controls.length === 0 && !footerLink) return
    const firstHeader = controls[0] ?? footerLink
    const lastHeader = controls[controls.length - 1] ?? footerLink
    const active = document.activeElement as HTMLElement | null

    if (!e.shiftKey) {
      if (active === lastHeader && active !== footerLink) {
        e.preventDefault()
        focusIframeCanvas()
      } else if (active === footerLink || active === dialogEl.value) {
        e.preventDefault()
        firstHeader?.focus()
      }
    } else {
      if (active === firstHeader) {
        e.preventDefault()
        if (footerLink && footerLink !== firstHeader) {
          footerLink.focus()
        } else if (phoneOpen.value && companionRef.value?.focusPhone(true)) {
          // focused companion phone
        } else {
          focusIframeCanvas()
        }
      } else if (active === footerLink) {
        e.preventDefault()
        if (phoneOpen.value && companionRef.value?.focusPhone(true)) {
          // focused companion phone
        } else {
          focusIframeCanvas()
        }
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

function onOverlayClick(e: MouseEvent): void {
  if (keysOpen.value) {
    const target = e.target as HTMLElement | null
    if (target && !target.closest('.ck-keys-wrap')) {
      keysOpen.value = false
    }
  }
  if (e.target === dialogEl.value) {
    closeBrowserPlay()
  }
}

function onWindowMessage(e: MessageEvent): void {
  if (!activePlaySession.value) return
  if (e.origin !== window.location.origin) return
  if (!iframeEl.value || e.source !== iframeEl.value.contentWindow) return
  if (!e.data || typeof e.data !== 'object') return

  const d = e.data as Record<string, unknown>
  if (d.type === 'couchkit-close-modal') {
    closeBrowserPlay()
  } else if (d.type === 'couchkit-iframe-tab') {
    if (d.shiftKey) {
      const controls = headerControls()
      controls[controls.length - 1]?.focus()
    } else if (phoneOpen.value && companionRef.value?.focusPhone(false)) {
      // focused companion phone
    } else if (quickstartLink.value) {
      quickstartLink.value.focus()
    } else {
      headerControls()[0]?.focus()
    }
  } else if (d.type === 'couchkit-mute-changed' && typeof d.muted === 'boolean') {
    muted.value = d.muted
  } else if (d.type === 'couchkit-audio-state' && typeof d.unlocked === 'boolean') {
    audioUnlocked.value = d.unlocked
    if (d.unlocked) safariAudioHint.value = false
    if (typeof d.muted === 'boolean') muted.value = d.muted
  } else if (d.type === 'couchkit-tv-ready') {
    attachCompanionBridge()
  } else if (d.type === 'couchkit-pad-config') {
    if (d.kind === 'layout' && d.spec && typeof d.spec === 'object') {
      padConfig.value = { kind: 'layout', spec: d.spec as Record<string, unknown> }
    } else if (d.kind === 'html' && typeof d.html === 'string') {
      padConfig.value = { kind: 'html', html: d.html }
    }
  } else if (d.type === 'couchkit-pad-out' && typeof d.connId === 'string' && typeof d.data === 'string') {
    companionRef.value?.deliverTvFrame(d.connId, d.data)
  } else if (d.type === 'couchkit-pad-closed' && typeof d.connId === 'string') {
    companionRef.value?.deliverTvClosed(d.connId)
  }
}

watch(activePlaySession, async (session) => {
  if (session) {
    muted.value = false
    audioUnlocked.value = true
    safariAudioHint.value = false
    keysOpen.value = false
    padConfig.value = null
    phoneSessionStorage.value = { local: {}, session: {} }
    phoneOpen.value = session.defaultPhoneOpen
    phoneOrientation.value = session.defaultOrientation
    lockedOrientationMode.value = 'auto'
    await nextTick()
    attachLayoutObserver()
    dialogEl.value?.focus()
    focusIframeCanvas()
  } else {
    padConfig.value = null
    phoneSessionStorage.value = { local: {}, session: {} }
    keysOpen.value = false
    safariAudioHint.value = false
    detachLayoutObserver()
  }
})

watch([phoneOpen, phoneOrientation], () => {
  void nextTick(computeStageGeometry)
})

function onWindowResize(): void {
  if (!activePlaySession.value) return
  computeStageGeometry()
}

onMounted(() => {
  window.addEventListener('message', onWindowMessage)
  window.addEventListener('resize', onWindowResize)
})

onUnmounted(() => {
  window.removeEventListener('message', onWindowMessage)
  window.removeEventListener('resize', onWindowResize)
  if (safariHintTimer) clearTimeout(safariHintTimer)
  detachLayoutObserver()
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
      :aria-label="phoneOpen ? `${activePlaySession.title} TV and phone controller` : `${activePlaySession.title} TV screen preview`"
      @click="onOverlayClick"
      @keydown="onDialogKeydown"
      @keyup="onDialogKeyup"
    >
      <div
        ref="theaterEl"
        class="ck-tv-theater"
        :class="{ 'has-phone': phoneOpen, 'is-stacked': stageGeom.stacked }"
        :style="{ width: `${stageGeom.theaterW}px` }"
      >
        <!-- Single-row floating top control bar -->
        <div ref="headEl" class="ck-play-head" :class="{ wrapped: headWrapped }">
          <div class="ck-play-head-left">
            <img class="ck-tv-mark" :src="withBase('/logo-dark.svg')" alt="" width="20" height="14" aria-hidden="true" />
            <strong>{{ activePlaySession.title }}</strong>
            <span class="ck-play-head-badge" :class="{ solo: !phoneOpen }">
              {{ phoneOpen ? (phoneOrientation === 'landscape' ? 'TV + Phone (Landscape)' : 'TV + Phone') : 'TV Only' }}
            </span>
            <span class="ck-play-head-controls">{{ activeControlsHint }}</span>
          </div>

          <div class="ck-play-head-right">
            <button
              ref="phoneToggleBtn"
              type="button"
              class="ck-play-pill-btn"
              :class="{ active: phoneOpen }"
              :aria-pressed="phoneOpen"
              @click="togglePhone"
            >
              <span class="ck-pill-dot" aria-hidden="true"></span>
              Phone: {{ phoneOpen ? 'On' : 'Off' }}
            </button>

            <button
              v-if="phoneOpen"
              ref="rotateBtn"
              type="button"
              class="ck-play-pill-btn"
              :title="lockedOrientationMode !== 'auto' ? `Active layout prefers ${lockedOrientationMode}; click to rotate manually` : 'Rotate companion phone'"
              :aria-label="phoneOrientation === 'portrait' ? 'Rotate phone to landscape' : 'Rotate phone to portrait'"
              @click="toggleRotate"
            >
              <span aria-hidden="true">⟳</span>
              {{ phoneOrientation === 'portrait' ? 'Rotate' : 'Portrait' }}
            </button>

            <div class="ck-keys-wrap">
              <button
                ref="keysBtn"
                type="button"
                class="ck-play-pill-btn"
                :class="{ active: keysOpen }"
                :aria-expanded="keysOpen"
                aria-controls="ck-keys-popover"
                @click.stop="toggleKeys"
              >
                ? Keys
              </button>
              <div v-if="keysOpen" id="ck-keys-popover" class="ck-keys-popover" role="region" aria-label="Keyboard shortcuts">
                <div class="ck-keys-title">{{ activePlaySession.title }} keyboard controls</div>
                <p class="ck-keys-body">{{ activePlaySession.controls }}</p>
                <p v-if="phoneOpen && activePlaySession.game === 'CouchPoker'" class="ck-keys-note">
                  Card Night hands betting and peeking to the connected phone. Toggle Phone: Off to use solo keyboard table keys.
                </p>
                <p class="ck-keys-foot">Press <kbd>Shift+Esc</kbd> from either screen to close.</p>
              </div>
            </div>

            <button
              ref="muteBtn"
              type="button"
              class="ck-play-mute"
              :class="{ muted, unlock: audioNeedsUnlock }"
              :aria-pressed="muted"
              :aria-label="audioNeedsUnlock ? 'Enable game audio' : muted ? 'Unmute game audio' : 'Mute game audio'"
              @click="onSoundClick"
            >
              <span aria-hidden="true">{{ muted ? '🔇' : '🔊' }}</span>
              {{ audioNeedsUnlock ? 'Enable sound' : muted ? 'Muted' : 'Sound' }}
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
              title="Close (Shift+Esc from inside game or phone, or Esc)"
              @click="closeBrowserPlay"
            >
              <span>Close</span>
              <kbd>Shift+Esc</kbd>
            </button>
          </div>
        </div>

        <!-- Two-screen stage: distinct TV bezel + spatial gap + scaled iPhone bezel -->
        <div
          class="ck-stage-row"
          :class="{ stacked: stageGeom.stacked }"
          :style="{ gap: `${stageGeom.stageGap}px` }"
        >
          <!-- TV Screen Unit -->
          <div class="ck-tv-unit" :style="{ width: `${stageGeom.tvCanvasW + 20}px` }">
            <div class="ck-tv-cue">
              <span class="ck-cue-label">TV SCREEN</span>
              <span v-if="safariAudioHint" class="ck-audio-inline-hint" role="status">
                Click the TV screen to turn on sound
              </span>
            </div>

            <div class="ck-tv-bezel">
              <div
                class="ck-play-frame-wrap"
                :style="{ width: `${stageGeom.tvCanvasW}px`, height: `${stageGeom.tvCanvasH}px` }"
              >
                <iframe
                  ref="iframeEl"
                  class="ck-play-iframe"
                  :src="embedUrl"
                  :title="`${activePlaySession.title} TV screen preview`"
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

            <div v-if="stageGeom.showStand" class="ck-tv-stand" aria-hidden="true">
              <div class="ck-tv-neck"></div>
              <div class="ck-tv-base"></div>
            </div>
          </div>

          <!-- Companion Phone Controller Unit -->
          <CompanionPhoneBezel
            v-if="phoneOpen"
            ref="companionRef"
            :pad-config="padConfig"
            :orientation="phoneOrientation"
            :screen-w="stageGeom.phoneScreenW"
            :screen-h="stageGeom.phoneScreenH"
            :scale="stageGeom.phoneScale"
            :game-title="activePlaySession.title"
            :session-storage-state="phoneSessionStorage"
            @ws-open="onPhoneWsOpen"
            @ws-send="onPhoneWsSend"
            @ws-close="onPhoneWsClose"
            @storage-sync="onPhoneStorageSync"
            @meta="onPhoneMeta"
            @close-modal="closeBrowserPlay"
            @phone-tab="onPhoneTab"
            @phone-key="onPhoneKey"
            @phone-interaction="onPhoneInteraction"
          />
        </div>

        <!-- Compact 1-line footer caption -->
        <div ref="footEl" class="ck-play-foot">
          <span v-if="phoneOpen">
            Companion phone runs each game's real controller UI in your browser. For physical phones over local Wi-Fi, run <code>couchkit-preview</code> on Mac (<a ref="quickstartLink" class="ck-play-foot-link" :href="withBase('/guide/quickstart')" @click="closeBrowserPlay">Quickstart</a>).
          </span>
          <span v-else>
            Single-screen keyboard and gamepad mode. Toggle <code>Phone: On</code> for the companion controller, or see <a ref="quickstartLink" class="ck-play-foot-link" :href="withBase('/guide/quickstart')" @click="closeBrowserPlay">Quickstart</a> for Wi-Fi phones on Mac.
          </span>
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
    radial-gradient(62% 52% at 50% 48%, rgba(124, 240, 200, 0.13) 0%, rgba(92, 184, 255, 0.08) 42%, rgba(3, 6, 13, 0.94) 100%),
    rgba(3, 6, 13, 0.92);
  backdrop-filter: blur(12px);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 12px 16px;
  overflow: hidden;
  overscroll-behavior: contain;
  outline: none;
}

.ck-tv-theater {
  max-width: min(1380px, 96vw);
  max-height: 95vh;
  max-height: 95dvh;
  display: flex;
  flex-direction: column;
  align-items: center;
  color: #e6eefb;
}

.ck-play-head {
  position: relative;
  width: 100%;
  display: flex;
  flex-wrap: nowrap;
  align-items: center;
  justify-content: space-between;
  gap: 8px 12px;
  padding: 7px 12px;
  margin-bottom: 10px;
  border-radius: 999px;
  background: rgba(13, 20, 36, 0.9);
  border: 1px solid rgba(148, 163, 184, 0.22);
  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.45);
}

.ck-play-head.wrapped {
  flex-wrap: wrap;
  border-radius: 16px;
}

.ck-play-head-left {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
  padding-left: 4px;
  overflow: hidden;
}

.ck-tv-mark {
  display: block;
  height: 14px;
  width: auto;
  flex-shrink: 0;
}

.ck-play-head-left strong {
  font-size: 14px;
  color: #f8fafc;
  white-space: nowrap;
  flex-shrink: 0;
}

.ck-play-head-badge {
  font-size: 10px;
  font-weight: 700;
  letter-spacing: 0.05em;
  text-transform: uppercase;
  padding: 2px 8px;
  border-radius: 999px;
  color: #7cf0c8;
  background: rgba(124, 240, 200, 0.12);
  border: 1px solid rgba(124, 240, 200, 0.28);
  white-space: nowrap;
  flex-shrink: 0;
}

.ck-play-head-badge.solo {
  color: #9bb4d8;
  background: rgba(148, 163, 184, 0.12);
  border-color: rgba(148, 163, 184, 0.26);
}

.ck-play-head-controls {
  font-size: 11.5px;
  color: #9bb4d8;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
  min-width: 0;
}

.ck-play-head-right {
  display: flex;
  align-items: center;
  gap: 7px;
  flex-shrink: 0;
  margin-left: auto;
}

.ck-play-pill-btn,
.ck-play-mute {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 10px;
  border-radius: 999px;
  border: 1px solid rgba(148, 163, 184, 0.26);
  background: #141f33;
  color: #e2ecf8;
  font-size: 11.5px;
  font-weight: 600;
  cursor: pointer;
  white-space: nowrap;
}

.ck-play-pill-btn:hover,
.ck-play-mute:hover {
  border-color: #7cf0c8;
}

.ck-play-pill-btn.active {
  color: #7cf0c8;
  background: rgba(124, 240, 200, 0.12);
  border-color: rgba(124, 240, 200, 0.42);
}

.ck-pill-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: #64748b;
}

.ck-play-pill-btn.active .ck-pill-dot {
  background: #34d399;
  box-shadow: 0 0 6px rgba(52, 211, 153, 0.85);
}

.ck-play-mute.muted {
  opacity: 0.76;
  color: #9bb4d8;
}

.ck-play-mute.unlock {
  color: #fef08a;
  background: rgba(250, 204, 21, 0.15);
  border-color: rgba(250, 204, 21, 0.55);
}

.ck-keys-wrap {
  position: relative;
}

.ck-keys-popover {
  position: absolute;
  top: calc(100% + 10px);
  right: 0;
  z-index: 30;
  width: min(360px, 84vw);
  padding: 12px 14px;
  border-radius: 12px;
  background: rgba(12, 18, 32, 0.97);
  border: 1px solid rgba(124, 240, 200, 0.3);
  box-shadow: 0 18px 46px rgba(0, 0, 0, 0.72);
  color: #e2ecf8;
  text-align: left;
}

.ck-keys-title {
  font-size: 12px;
  font-weight: 700;
  color: #7cf0c8;
  margin-bottom: 6px;
}

.ck-keys-body {
  margin: 0 0 8px;
  font-size: 12px;
  line-height: 1.5;
  color: #e2ecf8;
}

.ck-keys-note {
  margin: 0 0 8px;
  font-size: 11.5px;
  line-height: 1.45;
  color: #9bb4d8;
}

.ck-keys-foot {
  margin: 0;
  font-size: 11px;
  color: #94a9c9;
}

.ck-keys-foot kbd {
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 10px;
  padding: 1px 5px;
  border-radius: 4px;
  background: rgba(15, 23, 42, 0.9);
  border: 1px solid rgba(148, 163, 184, 0.3);
}

.ck-play-head-link {
  font-size: 11.5px;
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
  gap: 5px;
  padding: 4px 10px;
  border-radius: 999px;
  border: 1px solid rgba(148, 163, 184, 0.28);
  background: #182338;
  color: #f1f5f9;
  font-size: 11.5px;
  font-weight: 700;
  cursor: pointer;
  white-space: nowrap;
}

.ck-play-close:hover {
  border-color: #7cf0c8;
  background: #1e2d48;
}

.ck-play-pill-btn:focus-visible,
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

/* Two-screen stage layout */
.ck-stage-row {
  display: flex;
  flex-direction: row;
  align-items: center;
  justify-content: center;
  width: 100%;
  min-height: 0;
}

.ck-stage-row.stacked {
  flex-direction: column;
}

.ck-tv-unit {
  display: flex;
  flex-direction: column;
  align-items: center;
  flex: 0 0 auto;
  min-width: 0;
}

.ck-tv-cue {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  width: 100%;
  padding: 0 6px 5px;
  font-size: 10px;
  font-weight: 700;
  letter-spacing: 0.12em;
  text-transform: uppercase;
  color: rgba(164, 186, 218, 0.78);
  line-height: 1.2;
}

.ck-audio-inline-hint {
  letter-spacing: 0.03em;
  text-transform: none;
  color: #fef08a;
  font-weight: 600;
}

/* Brushed-graphite Living-Room TV Bezel */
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

.ck-play-foot {
  margin-top: 8px;
  text-align: center;
  font-size: 11.5px;
  line-height: 1.4;
  color: #94a9c9;
  max-width: 100%;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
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
  padding: 1px 5px;
  border-radius: 4px;
}

@media (max-width: 1080px) {
  .ck-play-head {
    flex-wrap: wrap;
    border-radius: 16px;
    padding: 6px 10px;
  }
  .ck-play-head-controls {
    display: none;
  }
  .ck-play-foot {
    white-space: normal;
  }
}

@media (prefers-reduced-motion: reduce) {
  .ck-play-overlay,
  .ck-play-overlay * {
    animation: none !important;
    transition: none !important;
  }
}
</style>
