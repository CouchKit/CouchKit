<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { withBase } from 'vitepress'
import PhonePreviewFrame from './PhonePreviewFrame.vue'
import ZoneTree from './ZoneTree.vue'
import WidgetInspector from './WidgetInspector.vue'
import TelemetryDock, { type DockTab, type TelemetryState } from './TelemetryDock.vue'
import { PAD_PRESETS, type PadPreset } from './presets'
import {
  DEVICE_PRESETS,
  SEAT_COLORS,
  SHARE_HASH_PREFIX,
  buildQuickTvPatches,
  cleanSpec,
  cloneSpec,
  cloneWidget,
  computeRuntimeId,
  createBlankSpec,
  createDefaultSpec,
  createDefaultWidget,
  decodeSpecFromHash,
  encodeSpecToHash,
  getActiveWidgets,
  getEffectiveOrientationMode,
  getMappedBits,
  getPhaseNames,
  getScopeTarget,
  hasOrientationOverride,
  isValidPhaseName,
  resolveRuntimeIdMap,
  resolveRuntimeWidgets,
  toJsSnippet,
  toJson,
  validateSpec,
  type DesignerSpec,
  type DesignerWidget,
  type DevicePresetId,
  type GlobalSettingKey,
  type OrientScope,
  type PadWidgetType,
  type PadZone,
} from './schema'

type MobileTab = 'widgets' | 'inspector' | 'input' | 'code' | 'tv'

const spec = ref<DesignerSpec>(createDefaultSpec())
const specVersion = ref(1)
const activePhase = ref<string | null>(null)
const orientScope = ref<OrientScope>('shared')
const selectedUid = ref<string | null>(spec.value.widgets[0]?._uid ?? null)
const selectedSubIdx = ref<number | null>(null)

const device = ref<DevicePresetId>('iphone')
const deviceOrientation = ref<'landscape' | 'portrait'>('landscape')
const safariBar = ref(false)
const seat = ref(1)
const interactionMode = ref<'play' | 'inspect'>('play')

const dockTab = ref<DockTab>('input')
const dockCollapsed = ref(false)
const includeReader = ref(false)
const mobileTab = ref<MobileTab>('input')
const mobileCodeMode = ref<'code' | 'json'>('code')
const isMobileLayout = ref(false)

const previewRef = ref<InstanceType<typeof PhonePreviewFrame> | null>(null)
const copiedMain = ref(false)
const lastHaptic = ref<string | null>(null)
let hapticTimer: ReturnType<typeof setTimeout> | null = null

const hasActiveTvPatch = ref(false)
const tvResetNotice = ref(false)
const lastTvSent = ref<string | null>(null)
const undoSnapshot = ref<DesignerSpec | null>(null)
const showPresets = ref(false)
const copiedLink = ref(false)
let linkSyncTimer: ReturnType<typeof setTimeout> | null = null

const telemetry = reactive<TelemetryState>({
  mx: 0,
  my: 0,
  rx: 0,
  ry: 0,
  b: 0,
  log: [],
})

function bumpSpec(keepUndo = false) {
  if (!keepUndo) undoSnapshot.value = null
  specVersion.value++
}

const cleanedSpec = computed(() => {
  void specVersion.value
  return cleanSpec(spec.value)
})

const jsonText = computed(() => {
  void specVersion.value
  return toJson(spec.value)
})

const specByteSize = computed(() => new Blob([jsonText.value]).size)

const jsSnippet = computed(() => {
  void specVersion.value
  return toJsSnippet(spec.value, includeReader.value)
})

const validationIssues = computed(() => {
  void specVersion.value
  return validateSpec(spec.value)
})

const mappedBits = computed(() => {
  void specVersion.value
  return getMappedBits(spec.value, activePhase.value)
})

const activeWidgets = computed(() => {
  void specVersion.value
  return getActiveWidgets(spec.value, activePhase.value, orientScope.value)
})

const selectedWidget = computed<DesignerWidget | null>(() => {
  if (!selectedUid.value) return null
  return activeWidgets.value.find((w) => w._uid === selectedUid.value) ?? null
})

const selectedRuntimeId = computed(() => {
  if (!selectedUid.value) return ''
  return computeRuntimeId(activeWidgets.value, selectedUid.value)
})

const effectiveSpecOrientation = computed(() => {
  void specVersion.value
  return getEffectiveOrientationMode(spec.value, activePhase.value)
})

const inheritedOrientView = computed<'landscape' | 'portrait' | null>(() => {
  void specVersion.value
  if (orientScope.value === 'shared') return null
  return hasOrientationOverride(spec.value, activePhase.value, orientScope.value) ? null : orientScope.value
})

const quickPatches = computed(() => {
  void specVersion.value
  return buildQuickTvPatches(spec.value, activePhase.value, deviceOrientation.value)
})

const hasCardTray = computed(() => {
  void specVersion.value
  const all: DesignerWidget[] = [
    ...spec.value.widgets,
    ...(spec.value.landscape?.widgets ?? []),
    ...(spec.value.portrait?.widgets ?? []),
  ]
  if (spec.value.phases) {
    for (const ph of Object.values(spec.value.phases)) {
      all.push(...ph.widgets, ...(ph.landscape?.widgets ?? []), ...(ph.portrait?.widgets ?? []))
    }
  }
  return all.some((w) => w.type === 'cardTray')
})

const effectiveDockTab = computed<DockTab>(() => {
  if (!isMobileLayout.value) return dockTab.value
  if (mobileTab.value === 'input') return 'input'
  if (mobileTab.value === 'tv') return 'tv'
  if (mobileTab.value === 'code') return mobileCodeMode.value
  return dockTab.value
})

function ensureValidSelection() {
  const list = getActiveWidgets(spec.value, activePhase.value, orientScope.value)
  if (!selectedUid.value || !list.some((w) => w._uid === selectedUid.value)) {
    selectedUid.value = list[0]?._uid ?? null
    selectedSubIdx.value = null
  }
}

function onUpdateGlobal(payload: { key: GlobalSettingKey; value: unknown }) {
  const target = getScopeTarget(spec.value, activePhase.value)
  const record = target as unknown as Record<string, unknown>
  if (payload.value === '' && (payload.key === 'title' || payload.key === 'name' || payload.key === 'className')) {
    if (activePhase.value) {
      // Explicit empty override in a phase when base has a non-empty value
      record[payload.key] = ''
    } else {
      delete record[payload.key]
    }
  } else {
    record[payload.key] = payload.value
  }
  bumpSpec()
}

function onResetPhaseGlobal(key: GlobalSettingKey) {
  if (!activePhase.value || !spec.value.phases) return
  const ph = spec.value.phases[activePhase.value]
  if (!ph) return
  delete (ph as unknown as Record<string, unknown>)[key]
  bumpSpec()
}

function onSelectPhase(phase: string | null) {
  activePhase.value = phase
  orientScope.value = 'shared'
  ensureValidSelection()
}

function onAddPhase(name: string) {
  if (!isValidPhaseName(name)) return
  if (!spec.value.phases) spec.value.phases = Object.create(null)
  if (!Object.prototype.hasOwnProperty.call(spec.value.phases, name)) {
    spec.value.phases![name] = {
      widgets: [createDefaultWidget('text', 'center')],
    }
    if (!spec.value.initialPhase) {
      spec.value.initialPhase = name
    }
  }
  activePhase.value = name
  orientScope.value = 'shared'
  ensureValidSelection()
  bumpSpec()
}

function onDeletePhase(name: string) {
  if (!spec.value.phases || !spec.value.phases[name]) return
  delete spec.value.phases[name]
  const remaining = Object.keys(spec.value.phases)
  if (remaining.length === 0) {
    delete spec.value.phases
    delete spec.value.initialPhase
    activePhase.value = null
  } else {
    if (spec.value.initialPhase === name) {
      spec.value.initialPhase = remaining[0]
    }
    if (activePhase.value === name) {
      activePhase.value = null
    }
  }
  orientScope.value = 'shared'
  ensureValidSelection()
  bumpSpec()
}

function onSetInitialPhase(name: string | undefined) {
  if (name) spec.value.initialPhase = name
  else delete spec.value.initialPhase
  bumpSpec()
}

function onSelectOrientScope(scope: OrientScope) {
  orientScope.value = scope
  if (scope === 'landscape' || scope === 'portrait') {
    deviceOrientation.value = scope
  }
  ensureValidSelection()
}

function onToggleOrientOverride(orient: 'landscape' | 'portrait', enable: boolean) {
  const target = getScopeTarget(spec.value, activePhase.value)
  if (enable) {
    if (!target[orient]) {
      const selectedIdx = target.widgets.findIndex((w) => w._uid === selectedUid.value)
      target[orient] = {
        widgets: target.widgets.map((w) => cloneWidget(w, { preserveId: true })),
      }
      if (selectedIdx >= 0 && target[orient]!.widgets[selectedIdx]) {
        selectedUid.value = target[orient]!.widgets[selectedIdx]._uid
      }
    }
    orientScope.value = orient
    deviceOrientation.value = orient
  } else {
    delete target[orient]
  }
  ensureValidSelection()
  bumpSpec()
}

function getMutableActiveList(): DesignerWidget[] | null {
  const target = getScopeTarget(spec.value, activePhase.value)
  if (orientScope.value === 'landscape') {
    return target.landscape ? target.landscape.widgets : null
  }
  if (orientScope.value === 'portrait') {
    return target.portrait ? target.portrait.widgets : null
  }
  return target.widgets
}

function onAddWidget(payload: { type: PadWidgetType; zone: PadZone }) {
  const list = getMutableActiveList()
  if (!list) return
  const w = createDefaultWidget(payload.type, payload.zone)
  list.push(w)
  selectedUid.value = w._uid
  selectedSubIdx.value = null
  bumpSpec()
  if (isMobileLayout.value) mobileTab.value = 'inspector'
}

function onMoveWidget(payload: { uid: string; delta: -1 | 1 }) {
  const list = getMutableActiveList()
  if (!list) return
  const idx = list.findIndex((w) => w._uid === payload.uid)
  if (idx < 0) return
  const zone = list[idx].zone
  // Find previous/next widget in the same zone so visual ordering moves one slot cleanly.
  const sameZoneIndices = list
    .map((w, i) => (w.zone === zone ? i : -1))
    .filter((i) => i >= 0)
  const posInZone = sameZoneIndices.indexOf(idx)
  const swapZonePos = posInZone + payload.delta
  if (swapZonePos < 0 || swapZonePos >= sameZoneIndices.length) return
  const otherIdx = sameZoneIndices[swapZonePos]
  const tmp = list[idx]
  list[idx] = list[otherIdx]
  list[otherIdx] = tmp
  bumpSpec()
}

function onDuplicateWidget(uid: string) {
  const list = getMutableActiveList()
  if (!list) return
  const idx = list.findIndex((w) => w._uid === uid)
  if (idx < 0) return
  const copy = cloneWidget(list[idx])
  list.splice(idx + 1, 0, copy)
  selectedUid.value = copy._uid
  selectedSubIdx.value = null
  bumpSpec()
}

function onDeleteWidget(uid: string) {
  const list = getMutableActiveList()
  if (!list) return
  const idx = list.findIndex((w) => w._uid === uid)
  if (idx < 0) return
  list.splice(idx, 1)
  if (selectedUid.value === uid) {
    selectedUid.value = list[Math.min(idx, list.length - 1)]?._uid ?? null
    selectedSubIdx.value = null
  }
  bumpSpec()
}

function onSelectWidget(payload: { uid: string; subIdx: number | null }) {
  selectedUid.value = payload.uid
  selectedSubIdx.value = payload.subIdx
  if (isMobileLayout.value) mobileTab.value = 'inspector'
}

function onInspectSelect(payload: { id: string; subIndex: number | null }) {
  const runtimeList = resolveRuntimeWidgets(spec.value, activePhase.value, deviceOrientation.value)
  const idMap = resolveRuntimeIdMap(runtimeList)
  const baseId = payload.id.includes('/') ? payload.id.split('/')[0] : payload.id
  const uid = idMap[payload.id] ?? idMap[baseId]
  if (!uid) return
  // If user is inspecting an orientation-overridden widget, switch orientScope so the inspector shows it.
  const target = getScopeTarget(spec.value, activePhase.value)
  const orientMode = getEffectiveOrientationMode(spec.value, activePhase.value)
  const effOrient = orientMode === 'auto' ? deviceOrientation.value : orientMode
  if (target[effOrient] && target[effOrient]!.widgets.some((w) => w._uid === uid)) {
    orientScope.value = effOrient
  } else {
    orientScope.value = 'shared'
  }
  selectedUid.value = uid
  selectedSubIdx.value = payload.subIndex
  if (isMobileLayout.value) mobileTab.value = 'inspector'
}

function onPhaseSync(phase: string) {
  if (spec.value.phases && Object.prototype.hasOwnProperty.call(spec.value.phases, phase)) {
    activePhase.value = phase
    orientScope.value = 'shared'
    ensureValidSelection()
  }
}

function onWireFrame(frame: Record<string, unknown>) {
  if (frame.t === 's') {
    telemetry.mx = typeof frame.mx === 'number' ? frame.mx : 0
    telemetry.my = typeof frame.my === 'number' ? frame.my : 0
    telemetry.rx = typeof frame.rx === 'number' ? frame.rx : 0
    telemetry.ry = typeof frame.ry === 'number' ? frame.ry : 0
    telemetry.b = typeof frame.b === 'number' ? frame.b : 0
  } else {
    const now = new Date()
    const ts = `${String(now.getHours()).padStart(2, '0')}:${String(now.getMinutes()).padStart(2, '0')}:${String(now.getSeconds()).padStart(2, '0')}`
    telemetry.log.unshift({ ts, json: JSON.stringify(frame) })
    if (telemetry.log.length > 30) telemetry.log.length = 30
  }
}

function onHaptic(pattern: unknown) {
  lastHaptic.value = Array.isArray(pattern) ? `[${pattern.join(',')}]ms` : `${String(pattern)}ms`
  if (hapticTimer) clearTimeout(hapticTimer)
  hapticTimer = setTimeout(() => {
    lastHaptic.value = null
  }, 900)
}

function onSendTv(payload: Record<string, unknown>) {
  hasActiveTvPatch.value = true
  tvResetNotice.value = false
  lastTvSent.value = JSON.stringify(payload).slice(0, 48)
  previewRef.value?.sendTvMessage(payload)
}

function onPreviewReset() {
  if (hasActiveTvPatch.value) {
    hasActiveTvPatch.value = false
    tvResetNotice.value = true
    lastTvSent.value = null
  }
}

function onApplyJson(nextSpec: DesignerSpec) {
  undoSnapshot.value = cloneSpec(spec.value)
  spec.value = cloneSpec(nextSpec)
  const phases = getPhaseNames(spec.value)
  if (phases.length > 0 && spec.value.initialPhase && phases.includes(spec.value.initialPhase)) {
    activePhase.value = spec.value.initialPhase
  } else {
    activePhase.value = null
  }
  orientScope.value = 'shared'
  ensureValidSelection()
  bumpSpec(true)
}

function resetToDefault() {
  undoSnapshot.value = cloneSpec(spec.value)
  spec.value = createDefaultSpec()
  activePhase.value = null
  orientScope.value = 'shared'
  deviceOrientation.value = 'landscape'
  selectedUid.value = spec.value.widgets[0]?._uid ?? null
  selectedSubIdx.value = null
  hasActiveTvPatch.value = false
  tvResetNotice.value = false
  bumpSpec(true)
}

function startBlank() {
  undoSnapshot.value = cloneSpec(spec.value)
  spec.value = createBlankSpec()
  activePhase.value = null
  orientScope.value = 'shared'
  selectedUid.value = null
  selectedSubIdx.value = null
  hasActiveTvPatch.value = false
  tvResetNotice.value = false
  bumpSpec(true)
}

function undoLastReset() {
  if (!undoSnapshot.value) return
  spec.value = cloneSpec(undoSnapshot.value)
  undoSnapshot.value = null
  activePhase.value = null
  orientScope.value = 'shared'
  ensureValidSelection()
  bumpSpec()
}

function adoptSpec(nextSpec: DesignerSpec, opts: { keepUndo: boolean; previewPhase?: string }) {
  undoSnapshot.value = opts.keepUndo ? cloneSpec(spec.value) : null
  spec.value = nextSpec
  const phases = getPhaseNames(spec.value)
  const openPhase = [opts.previewPhase, spec.value.initialPhase].find((p) => p !== undefined && phases.includes(p))
  activePhase.value = openPhase ?? null
  orientScope.value = 'shared'
  deviceOrientation.value = spec.value.orientation === 'portrait' ? 'portrait' : 'landscape'
  ensureValidSelection()
  hasActiveTvPatch.value = false
  tvResetNotice.value = false
  bumpSpec(true)
}

function loadPreset(preset: PadPreset) {
  showPresets.value = false
  adoptSpec(preset.make(), { keepUndo: true, previewPhase: preset.previewPhase })
}

function syncHashToUrl() {
  if (typeof window === 'undefined') return
  try {
    const hash = `#${encodeSpecToHash(spec.value)}`
    if (window.location.hash === hash) return
    window.history.replaceState(window.history.state, '', hash)
  } catch {
    // Hash sync is best-effort and must never break the designer.
  }
}

function restoreFromHash() {
  if (typeof window === 'undefined') return
  const hash = window.location.hash
  if (!hash.startsWith(`#${SHARE_HASH_PREFIX}`)) return
  const result = decodeSpecFromHash(hash)
  if (!result.spec) return
  adoptSpec(result.spec, { keepUndo: false })
}

async function copyShareLink() {
  syncHashToUrl()
  try {
    await navigator.clipboard.writeText(window.location.href)
    copiedLink.value = true
    setTimeout(() => {
      copiedLink.value = false
    }, 1500)
  } catch {
    // Clipboard unavailable; the share link stays in the address bar for manual copy.
  }
}

function onGlobalKeydown(ev: KeyboardEvent) {
  if (ev.key === 'Escape' && showPresets.value) showPresets.value = false
}

watch(specVersion, () => {
  if (linkSyncTimer) clearTimeout(linkSyncTimer)
  linkSyncTimer = setTimeout(() => {
    linkSyncTimer = null
    syncHashToUrl()
  }, 350)
})

async function copyMainSnippet() {
  try {
    await navigator.clipboard.writeText(jsSnippet.value)
    copiedMain.value = true
    setTimeout(() => {
      copiedMain.value = false
    }, 1500)
  } catch {
    dockTab.value = 'code'
    dockCollapsed.value = false
    if (isMobileLayout.value) mobileTab.value = 'code'
  }
}

function updateViewportMode() {
  isMobileLayout.value = typeof window !== 'undefined' && window.innerWidth <= 1060
}

onMounted(() => {
  updateViewportMode()
  window.addEventListener('resize', updateViewportMode)
  window.addEventListener('keydown', onGlobalKeydown)
  restoreFromHash()
})

onBeforeUnmount(() => {
  window.removeEventListener('resize', updateViewportMode)
  window.removeEventListener('keydown', onGlobalKeydown)
  if (hapticTimer) clearTimeout(hapticTimer)
  if (linkSyncTimer) clearTimeout(linkSyncTimer)
})
</script>

<template>
  <div class="pd-workbench">
    <!-- Top Studio Toolbar -->
    <header class="pd-toolbar" aria-label="Designer controls">
      <div class="pd-bar-group pd-bar-title-group">
        <span class="pd-brand-label">Phone Gamepad Designer</span>
        <a
          class="pd-doc-link"
          :href="withBase('/guide/controllers#custom-widgets-couchphone-definewidget')"
          title="Need arbitrary HTML/CSS or custom widgets?"
        >
          Custom widgets ↗
        </a>
      </div>

      <span class="pd-bar-sep" aria-hidden="true" />

      <div class="pd-bar-group">
        <div class="pd-seg" role="group" aria-label="Device preset">
          <button
            v-for="id in (['se', 'iphone', 'ipad'] as DevicePresetId[])"
            :key="id"
            type="button"
            :aria-pressed="device === id"
            @click="device = id"
          >
            {{ DEVICE_PRESETS[id].shortLabel }}
          </button>
        </div>

        <div class="pd-seg" role="group" aria-label="Device orientation">
          <button
            type="button"
            :aria-pressed="deviceOrientation === 'landscape'"
            @click="deviceOrientation = 'landscape'"
          >
            Landscape
          </button>
          <button
            type="button"
            :aria-pressed="deviceOrientation === 'portrait'"
            @click="deviceOrientation = 'portrait'"
          >
            Portrait
          </button>
        </div>

        <button
          type="button"
          class="pd-btn"
          :class="{ 'pd-btn-active': safariBar }"
          :aria-pressed="safariBar"
          title="Subtract mobile Safari browser chrome height"
          @click="safariBar = !safariBar"
        >
          Safari bar
        </button>
      </div>

      <span class="pd-bar-sep" aria-hidden="true" />

      <div class="pd-bar-group">
        <span class="pd-bar-label">Seat</span>
        <div class="pd-seat-dots" role="group" aria-label="Simulated player seat">
          <button
            v-for="(hex, idx) in SEAT_COLORS"
            :key="idx"
            type="button"
            class="pd-seat-dot"
            :style="{ background: hex }"
            :aria-pressed="seat === idx + 1"
            :aria-label="`Player ${idx + 1}`"
            @click="seat = idx + 1"
          >
            P{{ idx + 1 }}
          </button>
        </div>
      </div>

      <div class="pd-bar-spacer" />

      <div class="pd-bar-group pd-bar-actions-group">
        <div class="pd-preset-wrap">
          <button
            type="button"
            class="pd-btn"
            :class="{ 'pd-btn-active': showPresets }"
            aria-haspopup="true"
            :aria-expanded="showPresets"
            title="Start from a ready-to-customize recipe"
            @click="showPresets = !showPresets"
          >
            Presets <span aria-hidden="true">▾</span>
          </button>
          <div v-if="showPresets" class="pd-preset-menu" role="menu" aria-label="Starter presets">
            <button
              v-for="p in PAD_PRESETS"
              :key="p.id"
              type="button"
              class="pd-preset-item"
              role="menuitem"
              @click="loadPreset(p)"
            >
              <span class="pd-preset-name">{{ p.label }}</span>
              <span class="pd-preset-blurb">{{ p.blurb }}</span>
            </button>
          </div>
        </div>
        <button v-if="undoSnapshot" type="button" class="pd-btn" @click="undoLastReset">Undo</button>
        <button type="button" class="pd-btn" @click="startBlank">Blank</button>
        <button type="button" class="pd-btn" @click="resetToDefault">Reset</button>
        <button
          type="button"
          class="pd-btn"
          :class="{ 'pd-btn-active': copiedLink }"
          title="Copy a link that restores this exact layout"
          @click="copyShareLink"
        >
          {{ copiedLink ? 'Link copied!' : 'Copy link' }}
        </button>
        <button type="button" class="pd-btn pd-btn-primary" @click="copyMainSnippet">
          {{ copiedMain ? 'Copied!' : 'Copy setPadLayout()' }}
        </button>
      </div>
    </header>

    <!-- Desktop 3-Column Workbench / Mobile Stacked Layout -->
    <div class="pd-main" :class="{ 'is-mobile': isMobileLayout }">
      <!-- Left Rail (Desktop always visible; Mobile when 'widgets') -->
      <ZoneTree
        v-show="!isMobileLayout || mobileTab === 'widgets'"
        :spec="spec"
        :active-phase="activePhase"
        :orient-scope="orientScope"
        :selected-uid="selectedUid"
        :selected-sub-idx="selectedSubIdx"
        :spec-byte-size="specByteSize"
        @update-global="onUpdateGlobal"
        @reset-phase-global="onResetPhaseGlobal"
        @select-phase="onSelectPhase"
        @add-phase="onAddPhase"
        @delete-phase="onDeletePhase"
        @set-initial-phase="onSetInitialPhase"
        @select-orient-scope="onSelectOrientScope"
        @toggle-orient-override="onToggleOrientOverride"
        @select-widget="onSelectWidget"
        @add-widget="onAddWidget"
        @move-widget="onMoveWidget"
        @delete-widget="onDeleteWidget"
      />

      <!-- Center Column: Phone Preview Stage + (Desktop Dock / Mobile Switcher) -->
      <div class="pd-center-col">
        <PhonePreviewFrame
          ref="previewRef"
          :cleaned-spec="cleanedSpec"
          :spec-version="specVersion"
          :device="device"
          :device-orientation="deviceOrientation"
          :safari-bar="safariBar"
          :seat="seat"
          :active-phase="activePhase"
          :effective-spec-orientation="effectiveSpecOrientation"
          :interaction-mode="interactionMode"
          :is-mobile-layout="isMobileLayout"
          @wire-frame="onWireFrame"
          @haptic="onHaptic"
          @phase-sync="onPhaseSync"
          @widget-select="onInspectSelect"
          @update:interaction-mode="interactionMode = $event"
          @rotate-to-match="deviceOrientation = $event"
          @preview-reset="onPreviewReset"
        />

        <!-- Flat Mobile Switcher (<= 1060px) -->
        <nav v-if="isMobileLayout" class="pd-mobile-nav" aria-label="Designer panels">
          <button type="button" :aria-pressed="mobileTab === 'widgets'" @click="mobileTab = 'widgets'">
            Widgets
          </button>
          <button type="button" :aria-pressed="mobileTab === 'inspector'" @click="mobileTab = 'inspector'">
            Inspector
          </button>
          <button type="button" :aria-pressed="mobileTab === 'input'" @click="mobileTab = 'input'">
            Input
          </button>
          <button type="button" :aria-pressed="mobileTab === 'code'" @click="mobileTab = 'code'">
            Code
          </button>
          <button type="button" :aria-pressed="mobileTab === 'tv'" @click="mobileTab = 'tv'">
            TV
          </button>
        </nav>

        <!-- Mobile Code/JSON Switcher inside Code Tab -->
        <div v-if="isMobileLayout && mobileTab === 'code'" class="pd-mobile-subbar">
          <div class="pd-seg">
            <button type="button" :aria-pressed="mobileCodeMode === 'code'" @click="mobileCodeMode = 'code'">
              setPadLayout()
            </button>
            <button type="button" :aria-pressed="mobileCodeMode === 'json'" @click="mobileCodeMode = 'json'">
              Raw JSON
            </button>
          </div>
        </div>

        <TelemetryDock
          v-show="!isMobileLayout || mobileTab === 'input' || mobileTab === 'code' || mobileTab === 'tv'"
          :active-tab="effectiveDockTab"
          :collapsed="dockCollapsed"
          :is-mobile-layout="isMobileLayout"
          :seat="seat"
          :telemetry="telemetry"
          :mapped-bits="mappedBits"
          :last-haptic="lastHaptic"
          :js-snippet="jsSnippet"
          :include-reader="includeReader"
          :json-text="jsonText"
          :quick-patches="quickPatches"
          :tv-reset-notice="tvResetNotice"
          :last-tv-sent="lastTvSent"
          :has-card-tray="hasCardTray"
          @update:active-tab="dockTab = $event"
          @update:collapsed="dockCollapsed = $event"
          @update:include-reader="includeReader = $event"
          @clear-log="telemetry.log = []"
          @copy-snippet="copyMainSnippet"
          @apply-json="onApplyJson"
          @send-tv="onSendTv"
        />
      </div>

      <!-- Right Rail: Widget Inspector -->
      <WidgetInspector
        v-show="!isMobileLayout || mobileTab === 'inspector'"
        :widget="selectedWidget"
        :runtime-id="selectedRuntimeId"
        :selected-sub-idx="selectedSubIdx"
        :inherited-orient="inheritedOrientView"
        :issues="validationIssues"
        @change="bumpSpec()"
        @duplicate="onDuplicateWidget"
        @delete="onDeleteWidget"
        @select-sub="selectedSubIdx = $event"
        @fork-orient="onToggleOrientOverride($event, true)"
      />
    </div>

    <div v-if="showPresets" class="pd-menu-backdrop" @click="showPresets = false"></div>
  </div>
</template>

<style>
/* Workbench-scoped design tokens matching docs/.vitepress/theme/custom.css (WCAG AA >= 4.5:1) */
.pd-workbench {
  --pd-bg: var(--vp-c-bg, #ffffff);
  --pd-bg-alt: var(--vp-c-bg-alt, #f6f6f7);
  --pd-bg-soft: var(--vp-c-bg-soft, #f1f3f6);
  --pd-bg-elv: var(--vp-c-bg-elv, #ffffff);
  --pd-border: #d8dee8;
  --pd-border-strong: #bac4d4;
  --pd-text-1: #161d29;
  --pd-text-2: #374357;
  --pd-text-3: #4b5669;
  --pd-brand: #05634a;
  --pd-brand-hover: #044f3b;
  --pd-brand-soft: rgba(5, 99, 74, 0.11);
  --pd-brand-text: #ffffff;
  --pd-warn: #9a4508;
  --pd-warn-soft: rgba(217, 119, 6, 0.14);
  --pd-danger: #c62020;
  --pd-danger-soft: rgba(220, 38, 38, 0.11);
  --pd-stage-bg: #ebeff5;
  --pd-stage-dot: rgba(15, 23, 42, 0.09);
  --pd-bezel-bg: #161b26;
  --pd-bezel-border: #334155;
  --pd-code-bg: #f6f8fa;
  --pd-mono: var(--vp-font-family-mono, ui-monospace, 'SFMono-Regular', Menlo, Monaco, Consolas, monospace);
  --pd-bar-h: 48px;

  background: var(--pd-bg);
  color: var(--pd-text-1);
  font-size: 13px;
  line-height: 1.4;
}

.dark .pd-workbench {
  --pd-bg: #090e1a;
  --pd-bg-alt: #0d1424;
  --pd-bg-soft: #101829;
  --pd-bg-elv: #131e33;
  --pd-border: #202d47;
  --pd-border-strong: #2e4063;
  --pd-text-1: #edf2f9;
  --pd-text-2: #b2c2dd;
  --pd-text-3: #92a6c7;
  --pd-brand: #7cf0c8;
  --pd-brand-hover: #97f5d5;
  --pd-brand-soft: rgba(124, 240, 200, 0.14);
  --pd-brand-text: #05131f;
  --pd-warn: #fbbf24;
  --pd-warn-soft: rgba(251, 191, 36, 0.14);
  --pd-danger: #ff7b89;
  --pd-danger-soft: rgba(255, 107, 120, 0.14);
  --pd-stage-bg: #070b15;
  --pd-stage-dot: rgba(148, 163, 184, 0.12);
  --pd-bezel-bg: #0f141f;
  --pd-bezel-border: #2c3b59;
  --pd-code-bg: #0b1120;
}

.pd-workbench * {
  box-sizing: border-box;
}

.pd-workbench button:focus-visible,
.pd-workbench input:focus-visible,
.pd-workbench select:focus-visible,
.pd-workbench textarea:focus-visible {
  outline: 2px solid var(--pd-brand);
  outline-offset: 1px;
}

/* ---- Top Studio Toolbar ---- */
.pd-toolbar {
  min-height: var(--pd-bar-h);
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px 12px;
  padding: 6px 14px;
  background: var(--pd-bg-alt);
  border-bottom: 1px solid var(--pd-border);
}

.pd-bar-group {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
}

.pd-brand-label {
  font-size: 13px;
  font-weight: 700;
  color: var(--pd-text-1);
}

.pd-doc-link {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--pd-brand);
  text-decoration: none;
  margin-left: 4px;
}

.pd-doc-link:hover {
  text-decoration: underline;
}

.pd-bar-label {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--pd-text-2);
}

.pd-bar-sep {
  width: 1px;
  height: 20px;
  background: var(--pd-border);
}

.pd-bar-spacer {
  flex: 1 1 auto;
}

/* ---- Shared Form & Button Controls ---- */
.pd-workbench .pd-ctrl-select,
.pd-workbench .pd-ctrl-input {
  width: 100%;
  height: 30px;
  padding: 0 9px;
  border-radius: 7px;
  border: 1px solid var(--pd-border);
  background: var(--pd-bg-soft);
  color: var(--pd-text-1);
  font-size: 12.5px;
}

.pd-workbench .pd-ctrl-select {
  appearance: none;
  -webkit-appearance: none;
  padding-right: 26px;
  background-image: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='12' height='12' viewBox='0 0 12 12' fill='none'%3E%3Cpath d='M3 4.5L6 7.5L9 4.5' stroke='%234b5669' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E");
  background-repeat: no-repeat;
  background-position: right 8px center;
  cursor: pointer;
}

.dark .pd-workbench .pd-ctrl-select {
  background-image: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='12' height='12' viewBox='0 0 12 12' fill='none'%3E%3Cpath d='M3 4.5L6 7.5L9 4.5' stroke='%2392a6c7' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E");
}

.pd-workbench .pd-ctrl-select:hover,
.pd-workbench .pd-ctrl-input:hover {
  border-color: var(--pd-border-strong);
}

.pd-workbench .pd-seg {
  display: inline-flex;
  padding: 2px;
  border-radius: 8px;
  background: var(--pd-bg-soft);
  border: 1px solid var(--pd-border);
  gap: 2px;
}

.pd-workbench .pd-seg button {
  height: 24px;
  padding: 0 9px;
  border: 0;
  border-radius: 6px;
  background: transparent;
  color: var(--pd-text-2);
  font-size: 12px;
  font-weight: 600;
  cursor: pointer;
  white-space: nowrap;
}

.pd-workbench .pd-seg button:hover {
  color: var(--pd-text-1);
}

.pd-workbench .pd-seg button[aria-pressed='true'] {
  background: var(--pd-bg-elv);
  color: var(--pd-text-1);
  box-shadow: 0 1px 2px rgba(0, 0, 0, 0.16);
}

.dark .pd-workbench .pd-seg button[aria-pressed='true'] {
  background: #1d2b45;
  color: var(--pd-brand);
}

.pd-seat-dots {
  display: inline-flex;
  align-items: center;
  gap: 4px;
}

.pd-seat-dot {
  width: 24px;
  height: 24px;
  border-radius: 999px;
  border: 1.5px solid rgba(5, 19, 31, 0.28);
  color: #05131f;
  font-size: 10px;
  font-weight: 800;
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  padding: 0;
  opacity: 0.82;
}

.pd-seat-dot:hover {
  opacity: 0.98;
}

.pd-seat-dot[aria-pressed='true'] {
  opacity: 1;
  border-color: #05131f;
  box-shadow: 0 0 0 2px var(--pd-bg-alt), 0 0 0 3.5px var(--pd-text-1);
}

.pd-workbench .pd-btn {
  height: 30px;
  padding: 0 11px;
  border-radius: 7px;
  border: 1px solid var(--pd-border);
  background: var(--pd-bg-soft);
  color: var(--pd-text-1);
  font-size: 12px;
  font-weight: 600;
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  gap: 5px;
  white-space: nowrap;
}

.pd-workbench .pd-btn:hover:not(:disabled) {
  border-color: var(--pd-border-strong);
  background: var(--pd-bg-elv);
}

.pd-workbench .pd-btn:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

.pd-workbench .pd-btn-active {
  border-color: var(--pd-brand);
  background: var(--pd-brand-soft);
  color: var(--pd-brand);
}

.pd-workbench .pd-btn-primary {
  border-color: transparent;
  background: var(--pd-brand);
  color: var(--pd-brand-text);
  font-weight: 700;
}

.dark .pd-workbench .pd-btn-primary {
  background-color: #7cf0c8;
  background-image: linear-gradient(135deg, #7cf0c8, #5cb8ff);
  color: #05131f;
}

.pd-workbench .pd-btn-primary:hover:not(:disabled) {
  background: var(--pd-brand-hover);
}

.dark .pd-workbench .pd-btn-primary:hover:not(:disabled) {
  background-color: #95f5d4;
  background-image: linear-gradient(135deg, #95f5d4, #76c4ff);
}

.pd-workbench .pd-btn-sm {
  height: 25px;
  padding: 0 8px;
  font-size: 11.5px;
}

.pd-workbench .pd-btn-danger {
  color: var(--pd-danger);
  border-color: var(--pd-danger-soft);
  background: var(--pd-danger-soft);
}

.pd-workbench .pd-btn-danger:hover:not(:disabled) {
  border-color: var(--pd-danger);
  background: var(--pd-danger-soft);
}

/* ---- Preset Dropdown & Share Link ---- */
.pd-preset-wrap {
  position: relative;
  display: inline-flex;
}

.pd-menu-backdrop {
  position: fixed;
  inset: 0;
  z-index: 40;
  background: transparent;
}

.pd-preset-menu {
  position: absolute;
  top: calc(100% + 6px);
  left: 0;
  z-index: 50;
  min-width: 268px;
  max-width: 330px;
  padding: 6px;
  border-radius: 10px;
  border: 1px solid var(--pd-border);
  background: var(--pd-bg-elv);
  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.2);
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.pd-preset-item {
  display: flex;
  flex-direction: column;
  gap: 2px;
  text-align: left;
  padding: 8px 10px;
  border: 0;
  border-radius: 7px;
  background: transparent;
  color: var(--pd-text-1);
  cursor: pointer;
}

.pd-preset-item:hover,
.pd-preset-item:focus-visible {
  background: var(--pd-brand-soft);
}

.pd-preset-name {
  font-size: 12.5px;
  font-weight: 700;
}

.pd-preset-blurb {
  font-size: 11.5px;
  line-height: 1.35;
  color: var(--pd-text-3);
}

/* ---- Main 3-Column Studio Grid ---- */
.pd-main {
  height: calc(100vh - var(--vp-nav-height, 64px) - var(--pd-bar-h));
  min-height: 560px;
  display: grid;
  grid-template-columns: 262px minmax(0, 1fr) 308px;
  overflow: hidden;
}

.pd-workbench .pd-rail {
  display: flex;
  flex-direction: column;
  min-height: 0;
  background: var(--pd-bg-alt);
  overflow-y: auto;
}

.pd-workbench .pd-rail-section {
  padding: 11px 12px 10px;
  border-bottom: 1px solid var(--pd-border);
}

.pd-workbench .pd-rail-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 8px;
}

.pd-workbench .pd-rail-title {
  font-size: 11.5px;
  font-weight: 700;
  color: var(--pd-text-2);
  letter-spacing: 0.015em;
}

.pd-workbench .pd-rail-meta {
  font-size: 11px;
  color: var(--pd-text-3);
  font-family: var(--pd-mono);
}

.pd-workbench .pd-field {
  margin-bottom: 8px;
}

.pd-workbench .pd-field:last-child {
  margin-bottom: 0;
}

.pd-workbench .pd-field-label {
  display: block;
  margin-bottom: 4px;
  font-size: 11.5px;
  font-weight: 600;
  color: var(--pd-text-2);
}

.pd-workbench .pd-check-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 5px 0;
  font-size: 12px;
  color: var(--pd-text-1);
  cursor: pointer;
}

.pd-workbench .pd-check-row input[type='checkbox'] {
  accent-color: var(--pd-brand);
  width: 15px;
  height: 15px;
  cursor: pointer;
}

.pd-center-col {
  display: flex;
  flex-direction: column;
  min-width: 0;
  min-height: 0;
  background: var(--pd-stage-bg);
}

/* ---- Mobile Responsive Layout (<= 1060px) ---- */
.pd-mobile-nav {
  display: grid;
  grid-template-columns: repeat(5, minmax(0, 1fr));
  gap: 4px;
  padding: 8px 10px;
  background: var(--pd-bg-alt);
  border-top: 1px solid var(--pd-border);
  border-bottom: 1px solid var(--pd-border);
}

.pd-mobile-nav button {
  height: 32px;
  border-radius: 7px;
  border: 1px solid var(--pd-border);
  background: var(--pd-bg-soft);
  color: var(--pd-text-2);
  font-size: 12px;
  font-weight: 600;
  cursor: pointer;
}

.pd-mobile-nav button[aria-pressed='true'] {
  border-color: var(--pd-brand);
  background: var(--pd-brand-soft);
  color: var(--pd-brand);
}

.pd-mobile-subbar {
  padding: 8px 12px 0;
  background: var(--pd-bg-alt);
}

@media (max-width: 1060px) {
  .pd-bar-sep {
    display: none;
  }
  .pd-main.is-mobile {
    display: flex;
    flex-direction: column;
    height: auto;
    min-height: calc(100vh - var(--vp-nav-height, 64px) - var(--pd-bar-h));
    overflow: visible;
  }
  .pd-main.is-mobile .pd-center-col {
    order: 1;
  }
  .pd-main.is-mobile .pd-stage-wrap {
    height: 360px;
    flex: 0 0 auto;
  }
  .pd-main.is-mobile .pd-rail-left,
  .pd-main.is-mobile .pd-rail-right {
    order: 2;
    border-left: 0;
    border-right: 0;
    overflow: visible;
  }
}

@media (max-width: 640px) {
  .pd-toolbar {
    gap: 5px 7px;
    padding: 6px 10px;
  }
  .pd-bar-spacer {
    display: none;
  }
  .pd-bar-title-group {
    width: 100%;
    justify-content: space-between;
  }
  .pd-workbench .pd-btn {
    height: 27px;
    padding: 0 9px;
    font-size: 11.5px;
  }
  .pd-workbench .pd-seg button {
    height: 22px;
    padding: 0 7px;
    font-size: 11.5px;
  }
  .pd-seat-dot {
    width: 22px;
    height: 22px;
    font-size: 9.5px;
  }
  .pd-bar-label {
    display: none;
  }
  .pd-main.is-mobile .pd-stage-wrap {
    height: 320px;
  }
}
</style>
