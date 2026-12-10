<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { withBase } from 'vitepress'
import { DEVICE_PRESETS, type DevicePresetId, type PadOrientation } from './schema'

export interface WireStateFrame {
  t: 's'
  mx: number
  my: number
  rx: number
  ry: number
  b: number
  n?: string
}

const props = defineProps<{
  cleanedSpec: Record<string, unknown>
  specVersion: number
  device: DevicePresetId
  deviceOrientation: 'landscape' | 'portrait'
  safariBar: boolean
  seat: number
  activePhase: string | null
  effectiveSpecOrientation: PadOrientation
  interactionMode: 'play' | 'inspect'
  isMobileLayout: boolean
}>()

const emit = defineEmits<{
  (e: 'wire-frame', frame: Record<string, unknown>): void
  (e: 'haptic', pattern: unknown): void
  (e: 'phase-sync', phase: string): void
  (e: 'widget-select', payload: { id: string; subIndex: number | null }): void
  (e: 'update:interactionMode', mode: 'play' | 'inspect'): void
  (e: 'rotate-to-match', orient: 'landscape' | 'portrait'): void
  (e: 'preview-reset'): void
}>()

const previewUrl = computed(() => withBase('/pad-preview.html'))

const stageCanvasRef = ref<HTMLElement | null>(null)
const iframeRef = ref<HTMLIFrameElement | null>(null)
const frameReady = ref(false)
const scale = ref(1)
const latchedCount = ref(0)
const fullscreen = ref(false)
const lastError = ref<string | null>(null)
const syncedPhaseFromTv = ref<string | null | undefined>(undefined)

let resizeObserver: ResizeObserver | null = null
let mountTimer: ReturnType<typeof setTimeout> | null = null

const logicalDims = computed(() => {
  const preset = DEVICE_PRESETS[props.device]
  const box = props.deviceOrientation === 'landscape' ? preset.landscape : preset.portrait
  return {
    w: box.w,
    h: props.safariBar ? box.safariH : box.h,
    label: preset.name,
  }
})

const scaledDims = computed(() => ({
  w: Math.max(1, Math.round(logicalDims.value.w * scale.value)),
  h: Math.max(1, Math.round(logicalDims.value.h * scale.value)),
  pct: Math.round(scale.value * 100),
}))

const orientationMismatch = computed<'landscape' | 'portrait' | null>(() => {
  if (props.effectiveSpecOrientation === 'auto') return null
  if (props.effectiveSpecOrientation !== props.deviceOrientation) {
    return props.effectiveSpecOrientation
  }
  return null
})

function recomputeScale() {
  const host = stageCanvasRef.value
  if (!host) return
  const padX = props.device === 'ipad' ? 40 : (props.deviceOrientation === 'landscape' ? 50 : 40)
  const padY = props.device === 'ipad' ? 40 : (props.deviceOrientation === 'portrait' ? 50 : 40)
  const availW = Math.max(160, host.clientWidth - padX)
  const availH = Math.max(160, host.clientHeight - padY)
  const s = Math.min(availW / logicalDims.value.w, availH / logicalDims.value.h, 1)
  scale.value = Math.max(0.22, s)
}

function postToFrame(msg: Record<string, unknown>) {
  const win = iframeRef.value?.contentWindow
  if (!win) return
  const targetOrigin =
    typeof window !== 'undefined' && window.location.origin && window.location.origin !== 'null'
      ? window.location.origin
      : '*'
  win.postMessage(msg, targetOrigin)
}

function mountNow(resetStorage: boolean, notifyReset: boolean) {
  if (!frameReady.value) return
  lastError.value = null
  latchedCount.value = 0
  if (notifyReset) emit('preview-reset')
  postToFrame({
    type: 'ck-mount',
    spec: JSON.parse(JSON.stringify(props.cleanedSpec)),
    seat: props.seat,
    phase: props.activePhase,
    resetStorage,
  })
  postToFrame({ type: 'ck-inspect', on: props.interactionMode === 'inspect' })
}

function scheduleMount(resetStorage: boolean, notifyReset: boolean) {
  if (mountTimer) clearTimeout(mountTimer)
  mountTimer = setTimeout(() => {
    mountTimer = null
    mountNow(resetStorage, notifyReset)
  }, 80)
}

function sendTvMessage(payload: Record<string, unknown>) {
  if (!frameReady.value) return
  postToFrame({ type: 'ck-tv', payload })
}

function releaseLatches() {
  postToFrame({ type: 'ck-release-latches' })
}

function onWindowMessage(ev: MessageEvent) {
  if (!iframeRef.value || ev.source !== iframeRef.value.contentWindow) return
  if (
    typeof window !== 'undefined' &&
    window.location.origin &&
    window.location.origin !== 'null' &&
    ev.origin !== window.location.origin
  ) {
    return
  }
  const d = ev.data
  if (!d || typeof d !== 'object') return

  if (d.type === 'ck-ready') {
    frameReady.value = true
    mountNow(true, false)
  } else if (d.type === 'ck-wire' && d.frame && typeof d.frame === 'object') {
    emit('wire-frame', d.frame as Record<string, unknown>)
  } else if (d.type === 'ck-haptic') {
    emit('haptic', d.pattern)
  } else if (d.type === 'ck-latches' && typeof d.count === 'number') {
    latchedCount.value = d.count
  } else if (d.type === 'ck-meta') {
    if (d.fromTv === true && typeof d.phase === 'string' && d.phase !== props.activePhase) {
      syncedPhaseFromTv.value = d.phase
      emit('phase-sync', d.phase)
    }
  } else if (d.type === 'ck-select' && typeof d.id === 'string') {
    emit('widget-select', {
      id: d.id,
      subIndex: typeof d.subIndex === 'number' ? d.subIndex : null,
    })
  } else if (d.type === 'ck-error' && typeof d.message === 'string') {
    lastError.value = d.message
  }
}

watch(
  () => props.specVersion,
  () => {
    scheduleMount(false, true)
  }
)

watch(
  () => [props.seat, props.activePhase] as const,
  ([newSeat, newPhase], [oldSeat]) => {
    if (newSeat === oldSeat && syncedPhaseFromTv.value !== undefined && newPhase === syncedPhaseFromTv.value) {
      syncedPhaseFromTv.value = undefined
      return
    }
    syncedPhaseFromTv.value = undefined
    mountNow(false, true)
  }
)

watch(
  () => [props.device, props.deviceOrientation, props.safariBar],
  () => {
    recomputeScale()
    // Clear in-memory grip storage so toolbar orientation always wins over a tapped grip chip.
    mountNow(true, false)
  }
)

watch(
  () => props.interactionMode,
  (mode) => {
    postToFrame({ type: 'ck-inspect', on: mode === 'inspect' })
  }
)

watch(fullscreen, () => {
  requestAnimationFrame(() => recomputeScale())
})

function onKeyDown(e: KeyboardEvent) {
  if (e.key === 'Escape' && fullscreen.value) {
    fullscreen.value = false
  }
}

onMounted(() => {
  window.addEventListener('message', onWindowMessage)
  window.addEventListener('keydown', onKeyDown)
  if (stageCanvasRef.value && typeof ResizeObserver !== 'undefined') {
    resizeObserver = new ResizeObserver(() => recomputeScale())
    resizeObserver.observe(stageCanvasRef.value)
  }
  recomputeScale()
})

onBeforeUnmount(() => {
  window.removeEventListener('message', onWindowMessage)
  window.removeEventListener('keydown', onKeyDown)
  if (resizeObserver) resizeObserver.disconnect()
  if (mountTimer) clearTimeout(mountTimer)
})

defineExpose({ sendTvMessage, releaseLatches })
</script>

<template>
  <div class="pd-stage-wrap" :class="{ 'is-fullscreen': fullscreen }">
    <div class="pd-stage-topbar">
      <div class="pd-stage-meta">
        <span class="pd-mono">
          {{ logicalDims.label }} · {{ logicalDims.w }}×{{ logicalDims.h }} · {{ scaledDims.pct }}%
        </span>
        <span v-if="safariBar" class="pd-meta-pill">Safari chrome</span>
        <button
          v-if="orientationMismatch"
          type="button"
          class="pd-rotate-chip"
          @click="emit('rotate-to-match', orientationMismatch)"
        >
          Rotate device to {{ orientationMismatch }}
        </button>
        <button
          v-if="latchedCount > 0"
          type="button"
          class="pd-latch-chip"
          title="Release all Shift-latched buttons"
          @click="releaseLatches"
        >
          {{ latchedCount }} latched · Release
        </button>
      </div>

      <div class="pd-stage-actions">
        <span v-if="!isMobileLayout && interactionMode === 'play'" class="pd-hint-text">
          Shift-click button to latch
        </span>
        <div class="pd-seg" role="group" aria-label="Interaction mode">
          <button
            type="button"
            :aria-pressed="interactionMode === 'play'"
            @click="emit('update:interactionMode', 'play')"
          >
            Play
          </button>
          <button
            type="button"
            :aria-pressed="interactionMode === 'inspect'"
            @click="emit('update:interactionMode', 'inspect')"
          >
            Inspect
          </button>
        </div>
        <button
          v-if="isMobileLayout || fullscreen"
          type="button"
          class="pd-btn pd-btn-sm"
          @click="fullscreen = !fullscreen"
        >
          {{ fullscreen ? 'Close preview' : 'Full-screen preview' }}
        </button>
      </div>
    </div>

    <div ref="stageCanvasRef" class="pd-stage-canvas">
      <div v-if="lastError" class="pd-frame-error">{{ lastError }}</div>
      <div class="pd-bezel-outer" :class="[device, deviceOrientation]">
        <div class="pd-bezel-island" aria-hidden="true" />
        <div
          class="pd-screen-viewport"
          :style="{ width: `${scaledDims.w}px`, height: `${scaledDims.h}px` }"
        >
          <iframe
            ref="iframeRef"
            title="Live CouchPhone preview"
            :src="previewUrl"
            sandbox="allow-scripts allow-same-origin"
            :style="{
              width: `${logicalDims.w}px`,
              height: `${logicalDims.h}px`,
              transform: `scale(${scale})`,
            }"
          />
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped>
.pd-stage-wrap {
  flex: 1 1 auto;
  min-height: 220px;
  display: flex;
  flex-direction: column;
  position: relative;
  background-color: var(--pd-stage-bg);
  background-image: radial-gradient(var(--pd-stage-dot) 1px, transparent 1px);
  background-size: 18px 18px;
  overflow: hidden;
}

.pd-stage-wrap.is-fullscreen {
  position: fixed;
  inset: 0;
  z-index: 200;
  height: 100vh;
}

.pd-stage-topbar {
  flex: 0 0 auto;
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px 10px;
  padding: 8px 14px 4px;
}

.pd-stage-meta {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
  font-size: 11.5px;
  color: var(--pd-text-2);
}

.pd-mono {
  font-family: var(--pd-mono);
  font-variant-numeric: tabular-nums;
}

.pd-meta-pill {
  padding: 1px 7px;
  border-radius: 999px;
  background: var(--pd-bg-soft);
  border: 1px solid var(--pd-border);
  font-size: 11px;
  color: var(--pd-text-2);
}

.pd-rotate-chip,
.pd-latch-chip {
  height: 24px;
  padding: 0 9px;
  border-radius: 999px;
  font-size: 11.5px;
  font-weight: 600;
  cursor: pointer;
  border: 1px solid var(--pd-warn);
  background: var(--pd-warn-soft);
  color: var(--pd-warn);
}

.pd-latch-chip {
  border-color: var(--pd-brand);
  background: var(--pd-brand-soft);
  color: var(--pd-brand);
}

.pd-stage-actions {
  display: flex;
  align-items: center;
  gap: 8px;
}

.pd-hint-text {
  font-size: 11px;
  color: var(--pd-text-3);
}

.pd-stage-canvas {
  flex: 1 1 auto;
  min-height: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 8px 16px 14px;
  overflow: hidden;
  position: relative;
}

.pd-frame-error {
  position: absolute;
  top: 12px;
  left: 50%;
  transform: translateX(-50%);
  z-index: 10;
  padding: 6px 12px;
  border-radius: 7px;
  border: 1px solid var(--pd-danger);
  background: var(--pd-danger-soft);
  color: var(--pd-danger);
  font-size: 12px;
  font-weight: 600;
}

.pd-bezel-outer {
  position: relative;
  border-radius: 28px;
  background: var(--pd-bezel-bg);
  border: 2px solid var(--pd-bezel-border);
  box-shadow: 0 18px 44px rgba(0, 0, 0, 0.36), inset 0 1px 0 rgba(255, 255, 255, 0.08);
  padding: 12px;
  flex: 0 0 auto;
}

.pd-bezel-outer.se.portrait,
.pd-bezel-outer.iphone.portrait {
  padding-top: 22px;
}

.pd-bezel-outer.se.landscape,
.pd-bezel-outer.iphone.landscape {
  padding-left: 22px;
}

.pd-bezel-outer.ipad {
  border-radius: 22px;
  padding: 12px;
}

.pd-bezel-island {
  position: absolute;
  background: #232d42;
  border-radius: 999px;
  z-index: 3;
  pointer-events: none;
}

.pd-bezel-outer.se.portrait .pd-bezel-island,
.pd-bezel-outer.iphone.portrait .pd-bezel-island {
  width: 56px;
  height: 5px;
  top: 8px;
  left: 50%;
  transform: translateX(-50%);
}

.pd-bezel-outer.se.landscape .pd-bezel-island,
.pd-bezel-outer.iphone.landscape .pd-bezel-island {
  width: 5px;
  height: 56px;
  left: 8px;
  top: 50%;
  transform: translateY(-50%);
}

.pd-bezel-outer.ipad .pd-bezel-island {
  display: none;
}

.pd-screen-viewport {
  position: relative;
  overflow: hidden;
  border-radius: 20px;
  background: #0b0d12;
}

.pd-bezel-outer.ipad .pd-screen-viewport {
  border-radius: 12px;
}

.pd-screen-viewport iframe {
  display: block;
  border: 0;
  transform-origin: top left;
  background: #0b0d12;
}
</style>
