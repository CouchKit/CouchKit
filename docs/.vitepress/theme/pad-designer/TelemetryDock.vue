<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import {
  W3C_BITS,
  parseSpecJson,
  type DesignerSpec,
  type QuickTvPatch,
  type ValidationIssue,
} from './schema'

export type DockTab = 'input' | 'code' | 'json' | 'tv'

export interface TelemetryState {
  mx: number
  my: number
  rx: number
  ry: number
  b: number
  log: { ts: string; json: string }[]
}

const props = defineProps<{
  activeTab: DockTab
  collapsed: boolean
  isMobileLayout: boolean
  seat: number
  telemetry: TelemetryState
  mappedBits: Set<number>
  lastHaptic: string | null
  jsSnippet: string
  includeReader: boolean
  jsonText: string
  quickPatches: QuickTvPatch[]
  tvResetNotice: boolean
  lastTvSent: string | null
  hasCardTray: boolean
}>()

const emit = defineEmits<{
  (e: 'update:activeTab', tab: DockTab): void
  (e: 'update:collapsed', collapsed: boolean): void
  (e: 'update:includeReader', val: boolean): void
  (e: 'clear-log'): void
  (e: 'copy-snippet'): void
  (e: 'apply-json', spec: DesignerSpec): void
  (e: 'send-tv', payload: Record<string, unknown>): void
}>()

const jsonDraft = ref(props.jsonText)
const jsonDirty = ref(false)
const specChangedWhileDirty = ref(false)
const jsonIssues = ref<ValidationIssue[]>([])
const tvCustomInput = ref('{"couchPatch":{"title":"ROUND 2"}}')
const tvError = ref<string | null>(null)
const copiedJson = ref(false)
const copiedSnippet = ref(false)

watch(
  () => props.jsonText,
  (next) => {
    if (!jsonDirty.value) {
      jsonDraft.value = next
      jsonIssues.value = []
      specChangedWhileDirty.value = false
    } else {
      specChangedWhileDirty.value = true
    }
  }
)

const hexMask = computed(() => {
  const mask = (props.telemetry.b >>> 0) & 0x1ffff
  return `0x${mask.toString(16).toUpperCase().padStart(4, '0')}`
})

function fmtAxis(v: number): string {
  const n = Number.isFinite(v) ? v : 0
  return (Object.is(n, -0) ? 0 : n).toFixed(3)
}

function dotStyle(x: number, y: number) {
  const cx = 50 + Math.max(-1, Math.min(1, x)) * 42
  const cy = 50 + Math.max(-1, Math.min(1, y)) * 42
  return { left: `${cx}%`, top: `${cy}%` }
}

function onJsonInput(raw: string) {
  jsonDraft.value = raw
  jsonDirty.value = raw !== props.jsonText
  const res = parseSpecJson(raw)
  jsonIssues.value = res.issues
}

function applyJsonDraft() {
  const res = parseSpecJson(jsonDraft.value)
  jsonIssues.value = res.issues
  if (res.spec) {
    jsonDirty.value = false
    specChangedWhileDirty.value = false
    emit('apply-json', res.spec)
  }
}

function revertJsonDraft() {
  jsonDraft.value = props.jsonText
  jsonDirty.value = false
  specChangedWhileDirty.value = false
  jsonIssues.value = []
}

async function copyText(text: string, which: 'snippet' | 'json') {
  try {
    await navigator.clipboard.writeText(text)
    if (which === 'snippet') {
      copiedSnippet.value = true
      setTimeout(() => { copiedSnippet.value = false }, 1400)
    } else {
      copiedJson.value = true
      setTimeout(() => { copiedJson.value = false }, 1400)
    }
  } catch {
    // Clipboard unavailable in restricted contexts; emit fallback
    if (which === 'snippet') emit('copy-snippet')
  }
}

function sendCustomTv() {
  tvError.value = null
  try {
    const parsed = JSON.parse(tvCustomInput.value)
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      tvError.value = 'TV payload must be a JSON object.'
      return
    }
    emit('send-tv', parsed as Record<string, unknown>)
  } catch (err) {
    tvError.value = err instanceof Error ? err.message : 'Invalid JSON payload.'
  }
}

function triggerQuickPatch(patch: QuickTvPatch) {
  tvError.value = null
  tvCustomInput.value = JSON.stringify(patch.payload)
  emit('send-tv', patch.payload)
}
</script>

<template>
  <section class="pd-dock" :class="{ collapsed: collapsed && !isMobileLayout }" aria-label="Telemetry and export">
    <div v-if="!isMobileLayout" class="pd-dock-tabs">
      <div class="pd-dock-tab-list" role="tablist">
        <button
          type="button"
          role="tab"
          class="pd-dock-tab"
          :aria-selected="activeTab === 'input'"
          @click="emit('update:activeTab', 'input'); if (collapsed) emit('update:collapsed', false)"
        >
          Live Input
        </button>
        <button
          type="button"
          role="tab"
          class="pd-dock-tab"
          :aria-selected="activeTab === 'code'"
          @click="emit('update:activeTab', 'code'); if (collapsed) emit('update:collapsed', false)"
        >
          setPadLayout()
        </button>
        <button
          type="button"
          role="tab"
          class="pd-dock-tab"
          :aria-selected="activeTab === 'json'"
          @click="emit('update:activeTab', 'json'); if (collapsed) emit('update:collapsed', false)"
        >
          JSON
        </button>
        <button
          type="button"
          role="tab"
          class="pd-dock-tab"
          :aria-selected="activeTab === 'tv'"
          @click="emit('update:activeTab', 'tv'); if (collapsed) emit('update:collapsed', false)"
        >
          Simulate TV
        </button>
      </div>

      <div class="pd-dock-right">
        <span v-if="lastHaptic" class="pd-haptic-pill">Haptic {{ lastHaptic }}</span>
        <span class="pd-sim-pill">Simulated · P{{ seat }}</span>
        <button
          type="button"
          class="pd-btn pd-btn-sm"
          @click="emit('update:collapsed', !collapsed)"
        >
          {{ collapsed ? 'Expand' : 'Collapse' }}
        </button>
      </div>
    </div>

    <div v-show="isMobileLayout || !collapsed" class="pd-dock-body">
      <!-- LIVE INPUT TAB -->
      <div v-if="activeTab === 'input'" class="pd-tele-grid">
        <div class="pd-sticks-pair">
          <div class="pd-stick-card">
            <div class="pd-scope" aria-label="Left stick axes 0 and 1">
              <div class="pd-scope-dot" :style="dotStyle(telemetry.mx, telemetry.my)" />
            </div>
            <div class="pd-scope-readout">L {{ fmtAxis(telemetry.mx) }}, {{ fmtAxis(telemetry.my) }}</div>
          </div>
          <div class="pd-stick-card">
            <div class="pd-scope" aria-label="Right stick axes 2 and 3">
              <div class="pd-scope-dot" :style="dotStyle(telemetry.rx, telemetry.ry)" />
            </div>
            <div class="pd-scope-readout">R {{ fmtAxis(telemetry.rx) }}, {{ fmtAxis(telemetry.ry) }}</div>
          </div>
        </div>

        <div class="pd-bits-panel">
          <div class="pd-panel-mini-head">
            <span>Gamepad buttons[0..16]</span>
            <span class="pd-mono">mask {{ hexMask }}</span>
          </div>
          <div class="pd-bit-strip">
            <div
              v-for="b in W3C_BITS"
              :key="b.bit"
              class="pd-bit-led"
              :class="{
                mapped: mappedBits.has(b.bit),
                on: ((telemetry.b >>> b.bit) & 1) === 1,
              }"
              :title="`Bit ${b.bit} (${b.short}): ${b.label}`"
            >
              <span class="pd-bit-num">{{ b.bit }}</span>
              <span>{{ b.short }}</span>
            </div>
          </div>
        </div>

        <div class="pd-log-panel">
          <div class="pd-panel-mini-head">
            <span>CouchKit.onPadMessage</span>
            <button type="button" class="pd-btn pd-btn-sm" @click="emit('clear-log')">Clear</button>
          </div>
          <div class="pd-log-list">
            <div v-if="telemetry.log.length === 0" class="pd-log-empty">
              Press an action button, buzzer, card peek, choice, or prompt to inspect incoming wire frames.
            </div>
            <div v-for="(row, idx) in telemetry.log" :key="idx" class="pd-log-row">
              <span class="pd-log-ts">{{ row.ts }}</span>
              <span class="pd-log-payload" :title="row.json">{{ row.json }}</span>
            </div>
          </div>
        </div>
      </div>

      <!-- CODE EXPORT TAB -->
      <div v-else-if="activeTab === 'code'" class="pd-code-pane">
        <div class="pd-code-toolbar">
          <label class="pd-inline-check">
            <input
              type="checkbox"
              :checked="includeReader"
              @change="emit('update:includeReader', ($event.target as HTMLInputElement).checked)"
            />
            <span>Include <code>game.ts</code> input reader snippet</span>
          </label>
          <button type="button" class="pd-btn pd-btn-sm" @click="copyText(jsSnippet, 'snippet')">
            {{ copiedSnippet ? 'Copied' : 'Copy snippet' }}
          </button>
        </div>
        <pre class="pd-code-pre"><code>{{ jsSnippet }}</code></pre>
      </div>

      <!-- RAW JSON TAB -->
      <div v-else-if="activeTab === 'json'" class="pd-json-pane">
        <div class="pd-code-toolbar">
          <div class="pd-json-status">
            <span v-if="jsonIssues.some((i) => i.severity === 'error')" class="pd-badge-err">
              {{ jsonIssues.find((i) => i.severity === 'error')?.message }}
            </span>
            <span v-else-if="specChangedWhileDirty" class="pd-badge-warn">
              Visual editor changed since draft started (Apply overwrites)
            </span>
            <span v-else-if="jsonIssues.length > 0" class="pd-badge-warn">
              {{ jsonIssues.length }} {{ jsonIssues.length === 1 ? 'warning' : 'warnings' }}
            </span>
            <span v-else-if="jsonDirty" class="pd-badge-info">Valid JSON ready to apply</span>
            <span v-else class="pd-badge-ok">Synced with visual editor</span>
          </div>
          <div class="pd-inline-btns">
            <button
              v-if="jsonDirty"
              type="button"
              class="pd-btn pd-btn-sm"
              @click="revertJsonDraft"
            >
              Revert
            </button>
            <button
              type="button"
              class="pd-btn pd-btn-sm pd-btn-primary"
              :disabled="!jsonDirty || jsonIssues.some((i) => i.severity === 'error')"
              @click="applyJsonDraft"
            >
              Apply JSON
            </button>
            <button type="button" class="pd-btn pd-btn-sm" @click="copyText(jsonDraft, 'json')">
              {{ copiedJson ? 'Copied' : 'Copy JSON' }}
            </button>
          </div>
        </div>
        <textarea
          class="pd-json-area"
          spellcheck="false"
          aria-label="Raw pad layout JSON"
          :value="jsonDraft"
          @input="onJsonInput(($event.target as HTMLTextAreaElement).value)"
        />
      </div>

      <!-- SIMULATE TV TAB -->
      <div v-else-if="activeTab === 'tv'" class="pd-tv-pane">
        <div class="pd-tv-head">
          <div class="pd-tv-patch-grid">
            <button
              v-for="(p, idx) in quickPatches"
              :key="idx"
              type="button"
              class="pd-btn pd-btn-sm"
              @click="triggerQuickPatch(p)"
            >
              {{ p.label }}
            </button>
          </div>
          <span v-if="tvResetNotice" class="pd-status-badge">Preview reset to spec</span>
          <span v-else-if="lastTvSent" class="pd-status-badge ok">Sent: {{ lastTvSent }}</span>
        </div>

        <div class="pd-tv-custom-row">
          <input
            v-model="tvCustomInput"
            type="text"
            class="pd-tv-input"
            aria-label="Custom TV message JSON"
            placeholder='{"couchPatch":{"title":"ROUND 2"}}'
            @keydown.enter.prevent="sendCustomTv"
          />
          <button type="button" class="pd-btn pd-btn-sm pd-btn-primary" @click="sendCustomTv">
            Send
          </button>
        </div>

        <p v-if="tvError" class="pd-inline-error">{{ tvError }}</p>
        <p class="pd-tv-note">
          Calls <code>handle.handleMessage(payload)</code> on the mounted preview without altering your saved spec.
          <template v-if="hasCardTray">
            In game code, always pass <code>{ occupant }</code> to <code>CouchKit.sendToPad</code> for private hands.
          </template>
          <template v-else>
            In game code, pass <code>{ occupant }</code> to <code>CouchKit.sendToPad</code> for private state patches.
          </template>
        </p>
      </div>
    </div>
  </section>
</template>

<style scoped>
.pd-dock {
  flex: 0 0 auto;
  border-top: 1px solid var(--pd-border);
  background: var(--pd-bg-alt);
  display: flex;
  flex-direction: column;
}

.pd-dock-tabs {
  height: 36px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 0 10px;
  border-bottom: 1px solid var(--pd-border);
  gap: 8px;
}

.pd-dock-tab-list {
  display: flex;
  align-items: center;
  gap: 4px;
}

.pd-dock-tab {
  height: 26px;
  padding: 0 10px;
  border: 1px solid transparent;
  border-radius: 6px;
  background: transparent;
  color: var(--pd-text-2);
  font-size: 12px;
  font-weight: 600;
  cursor: pointer;
}

.pd-dock-tab:hover {
  color: var(--pd-text-1);
  background: var(--pd-bg-soft);
}

.pd-dock-tab[aria-selected='true'] {
  background: var(--pd-brand-soft);
  color: var(--pd-brand);
}

.pd-dock-right {
  display: flex;
  align-items: center;
  gap: 8px;
}

.pd-sim-pill,
.pd-haptic-pill {
  padding: 2px 8px;
  border-radius: 999px;
  font-size: 11px;
  font-family: var(--pd-mono);
  font-weight: 600;
}

.pd-sim-pill {
  background: var(--pd-brand-soft);
  color: var(--pd-brand);
}

.pd-haptic-pill {
  background: var(--pd-warn-soft);
  color: var(--pd-warn);
}

.pd-dock-body {
  height: 168px;
  overflow: auto;
  padding: 10px 12px;
}

.pd-tele-grid {
  display: grid;
  grid-template-columns: auto minmax(220px, 1.15fr) minmax(190px, 1fr);
  gap: 12px;
  height: 100%;
  align-items: stretch;
}

.pd-sticks-pair {
  display: flex;
  gap: 10px;
  align-items: center;
}

.pd-stick-card {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 5px;
  padding: 7px 9px;
  border-radius: 8px;
  border: 1px solid var(--pd-border);
  background: var(--pd-bg-soft);
}

.pd-scope {
  position: relative;
  width: 68px;
  height: 68px;
  border-radius: 50%;
  border: 1px solid var(--pd-border-strong);
  background: var(--pd-bg);
}

.pd-scope::before,
.pd-scope::after {
  content: '';
  position: absolute;
  background: var(--pd-border);
}

.pd-scope::before {
  left: 50%;
  top: 4px;
  bottom: 4px;
  width: 1px;
}

.pd-scope::after {
  top: 50%;
  left: 4px;
  right: 4px;
  height: 1px;
}

.pd-scope-dot {
  position: absolute;
  width: 10px;
  height: 10px;
  margin: -5px 0 0 -5px;
  border-radius: 50%;
  background: var(--pd-brand);
  box-shadow: 0 0 8px var(--pd-brand);
  transition: left 0.03s linear, top 0.03s linear;
}

.pd-scope-readout {
  font-family: var(--pd-mono);
  font-size: 10.5px;
  font-variant-numeric: tabular-nums;
  color: var(--pd-text-2);
  white-space: nowrap;
}

.pd-bits-panel,
.pd-log-panel {
  display: flex;
  flex-direction: column;
  min-width: 0;
  min-height: 0;
  padding: 7px 9px;
  border-radius: 8px;
  border: 1px solid var(--pd-border);
  background: var(--pd-bg-soft);
}

.pd-panel-mini-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 6px;
  font-size: 11px;
  color: var(--pd-text-2);
  font-weight: 600;
}

.pd-mono {
  font-family: var(--pd-mono);
  font-variant-numeric: tabular-nums;
}

.pd-bit-strip {
  display: grid;
  grid-template-columns: repeat(9, minmax(0, 1fr));
  gap: 4px;
}

.pd-bit-led {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  padding: 4px 2px;
  border-radius: 5px;
  border: 1px solid var(--pd-border);
  background: var(--pd-bg);
  font-family: var(--pd-mono);
  font-size: 10px;
  line-height: 1.15;
  color: var(--pd-text-3);
}

.pd-bit-num {
  font-size: 9px;
  opacity: 0.78;
}

.pd-bit-led.mapped {
  border-color: var(--pd-border-strong);
  color: var(--pd-text-1);
}

.pd-bit-led.on {
  background: var(--pd-brand);
  border-color: var(--pd-brand);
  color: var(--pd-brand-text);
  font-weight: 800;
}

.pd-log-list {
  flex: 1 1 auto;
  overflow-y: auto;
  font-family: var(--pd-mono);
  font-size: 11px;
  display: flex;
  flex-direction: column;
  gap: 3px;
}

.pd-log-row {
  display: flex;
  gap: 8px;
  padding: 2px 5px;
  border-radius: 4px;
  background: var(--pd-bg);
  color: var(--pd-text-1);
}

.pd-log-ts {
  color: var(--pd-text-3);
  flex: 0 0 auto;
}

.pd-log-payload {
  color: var(--pd-brand);
  white-space: pre-wrap;
  word-break: break-all;
}

.pd-log-empty {
  color: var(--pd-text-2);
  font-size: 11px;
  line-height: 1.45;
  padding: 4px 0;
}

.pd-code-pane,
.pd-json-pane {
  display: flex;
  flex-direction: column;
  height: 100%;
  min-height: 140px;
}

.pd-code-toolbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
  margin-bottom: 6px;
}

.pd-inline-check {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  color: var(--pd-text-2);
  cursor: pointer;
}

.pd-inline-check code {
  font-family: var(--pd-mono);
  font-size: 11px;
}

.pd-inline-btns {
  display: flex;
  align-items: center;
  gap: 6px;
}

.pd-code-pre,
.pd-json-area {
  flex: 1 1 auto;
  width: 100%;
  min-height: 106px;
  margin: 0;
  padding: 8px 10px;
  border-radius: 7px;
  border: 1px solid var(--pd-border);
  background: var(--pd-code-bg);
  color: var(--pd-text-1);
  font-family: var(--pd-mono);
  font-size: 11.5px;
  line-height: 1.45;
  overflow: auto;
  resize: none;
}

.pd-json-status {
  font-size: 11.5px;
  font-weight: 600;
  min-width: 0;
}

.pd-badge-err { color: var(--pd-danger); }
.pd-badge-warn { color: var(--pd-warn); }
.pd-badge-info { color: var(--pd-brand); }
.pd-badge-ok { color: var(--pd-text-2); }

.pd-tv-pane {
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.pd-tv-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
}

.pd-tv-patch-grid {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  align-items: center;
}

.pd-status-badge {
  font-size: 11px;
  font-family: var(--pd-mono);
  padding: 2px 8px;
  border-radius: 999px;
  background: var(--pd-warn-soft);
  color: var(--pd-warn);
  font-weight: 600;
}

.pd-status-badge.ok {
  background: var(--pd-brand-soft);
  color: var(--pd-brand);
}

.pd-tv-custom-row {
  display: flex;
  gap: 6px;
  align-items: center;
}

.pd-tv-input {
  flex: 1 1 auto;
  min-width: 0;
  height: 28px;
  padding: 0 9px;
  border-radius: 6px;
  border: 1px solid var(--pd-border);
  background: var(--pd-code-bg);
  color: var(--pd-text-1);
  font-family: var(--pd-mono);
  font-size: 11.5px;
}

.pd-tv-note {
  margin: 0;
  font-size: 11.5px;
  line-height: 1.45;
  color: var(--pd-text-2);
}

.pd-tv-note code {
  font-family: var(--pd-mono);
  font-size: 11px;
}

.pd-inline-error {
  margin: 0;
  font-size: 11.5px;
  color: var(--pd-danger);
}

@media (max-width: 1060px) {
  .pd-dock-body {
    height: auto;
    min-height: 220px;
  }
  .pd-tele-grid {
    grid-template-columns: 1fr;
  }
  .pd-sticks-pair {
    justify-content: center;
  }
  .pd-bit-strip {
    grid-template-columns: repeat(6, minmax(0, 1fr));
  }
}
</style>
