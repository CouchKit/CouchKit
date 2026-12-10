<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import {
  PAD_ZONES,
  W3C_BITS,
  WIDGET_COLOR_SWATCHES,
  type DesignerBettingPreset,
  type DesignerButtonItem,
  type DesignerCardEntry,
  type DesignerChoiceItem,
  type DesignerWidget,
  type PadWidgetColor,
  type PadZone,
  type ValidationIssue,
} from './schema'

const props = defineProps<{
  widget: DesignerWidget | null
  runtimeId: string
  selectedSubIdx: number | null
  inheritedOrient: 'landscape' | 'portrait' | null
  issues: ValidationIssue[]
}>()

const emit = defineEmits<{
  (e: 'change'): void
  (e: 'duplicate', uid: string): void
  (e: 'delete', uid: string): void
  (e: 'select-sub', subIdx: number | null): void
  (e: 'fork-orient', orient: 'landscape' | 'portrait'): void
}>()

const payloadDraft = ref('')
const payloadError = ref<string | null>(null)
const cardsDraft = ref('')
const presetsDraft = ref('')

const activeButtonItem = computed<DesignerButtonItem | null>(() => {
  const w = props.widget
  if (!w) return null
  if (w.type === 'button') return w
  if (w.type === 'buttons' && props.selectedSubIdx !== null) {
    return w.items[props.selectedSubIdx] ?? null
  }
  if (w.type === 'bettingBar' && props.selectedSubIdx !== null && w.actions) {
    return w.actions[props.selectedSubIdx] ?? null
  }
  return null
})

const activeChoiceItem = computed<DesignerChoiceItem | null>(() => {
  const w = props.widget
  if (!w || w.type !== 'choices' || props.selectedSubIdx === null) return null
  return w.choices[props.selectedSubIdx] ?? null
})

function formatCardList(cards?: DesignerCardEntry[]): string {
  if (!cards || cards.length === 0) return ''
  return cards
    .map((c) => {
      if (typeof c === 'string') return c
      return c.back ? '?' : `${c.rank}${c.suit ?? ''}`
    })
    .join(', ')
}

function formatPresetList(presets?: DesignerBettingPreset[]): string {
  if (!presets || presets.length === 0) return ''
  return presets
    .map((p) => (typeof p === 'string' ? p : `${p.label}=${p.value}`))
    .join(', ')
}

watch(
  () => [props.widget?._uid, props.selectedSubIdx],
  () => {
    payloadError.value = null
    const btn = activeButtonItem.value
    payloadDraft.value = btn?.payload ? JSON.stringify(btn.payload) : ''
    if (props.widget?.type === 'cardTray') {
      cardsDraft.value = formatCardList(props.widget.cards)
    }
    if (props.widget?.type === 'bettingBar') {
      presetsDraft.value = formatPresetList(props.widget.presets)
    }
  },
  { immediate: true }
)

function notify() {
  emit('change')
}

function setButtonOutputMode(target: DesignerButtonItem | { bit?: number; action?: string; payload?: Record<string, unknown> }, mode: 'bit' | 'action', defaultAction: string) {
  if (mode === 'bit') {
    if (target.bit === undefined) target.bit = 0
    delete target.action
    delete target.payload
    payloadDraft.value = ''
    payloadError.value = null
  } else {
    delete target.bit
    if (!target.action) target.action = defaultAction
  }
  notify()
}

function updatePayload(btn: DesignerButtonItem, raw: string) {
  payloadDraft.value = raw
  const trimmed = raw.trim()
  if (trimmed === '') {
    delete btn.payload
    payloadError.value = null
    notify()
    return
  }
  try {
    const parsed = JSON.parse(trimmed)
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      payloadError.value = 'Payload must be a JSON object.'
      return
    }
    btn.payload = parsed as Record<string, unknown>
    payloadError.value = null
    notify()
  } catch {
    payloadError.value = 'Invalid JSON object.'
  }
}

function updateCards(raw: string) {
  cardsDraft.value = raw
  if (props.widget?.type !== 'cardTray') return
  const parts = raw
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean)
  props.widget.cards = parts
  notify()
}

function updatePresets(raw: string) {
  presetsDraft.value = raw
  if (props.widget?.type !== 'bettingBar') return
  const parts = raw
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean)
  props.widget.presets = parts.map((tok) => {
    const eq = tok.indexOf('=')
    if (eq > 0) {
      const label = tok.slice(0, eq).trim()
      const val = Number(tok.slice(eq + 1).trim())
      if (label && Number.isFinite(val)) return { label, value: val }
    }
    return tok
  })
  notify()
}

function toggleShoulder(enabled: boolean) {
  if (props.widget?.type !== 'joystick') return
  if (enabled) {
    props.widget.shoulder = { label: props.widget.axis === 'right' ? 'RB' : 'LB', bit: props.widget.axis === 'right' ? 5 : 4 }
  } else {
    delete props.widget.shoulder
  }
  notify()
}

function addClusterItem() {
  const w = props.widget
  if (!w) return
  if (w.type === 'buttons') {
    const used = new Set(w.items.map((i) => i.bit).filter((b): b is number => typeof b === 'number'))
    const freeBit = W3C_BITS.find((b) => !used.has(b.bit))?.bit ?? 0
    w.items.push({ label: W3C_BITS[freeBit]?.short ?? 'BTN', color: 'blue', bit: freeBit })
    notify()
    emit('select-sub', w.items.length - 1)
  } else if (w.type === 'bettingBar') {
    if (!w.actions) w.actions = []
    w.actions.push({ label: 'ACTION', color: 'blue', action: 'act' })
    notify()
    emit('select-sub', w.actions.length - 1)
  } else if (w.type === 'choices') {
    const palette: PadWidgetColor[] = ['blue', 'gold', 'green', 'red']
    const idx = w.choices.length
    w.choices.push({ label: `Option ${idx + 1}`, color: palette[idx % 4], value: String(idx + 1) })
    notify()
    emit('select-sub', w.choices.length - 1)
  }
}

function removeSelectedSubItem() {
  const w = props.widget
  if (!w || props.selectedSubIdx === null) return
  if (w.type === 'buttons') {
    w.items.splice(props.selectedSubIdx, 1)
  } else if (w.type === 'bettingBar' && w.actions) {
    w.actions.splice(props.selectedSubIdx, 1)
  } else if (w.type === 'choices') {
    w.choices.splice(props.selectedSubIdx, 1)
  }
  emit('select-sub', null)
  notify()
}

function moveSelectedSubItem(delta: -1 | 1) {
  const w = props.widget
  if (!w || props.selectedSubIdx === null) return
  const arr =
    w.type === 'buttons'
      ? w.items
      : w.type === 'bettingBar'
        ? (w.actions ?? [])
        : w.type === 'choices'
          ? w.choices
          : null
  if (!arr) return
  const nextIdx = props.selectedSubIdx + delta
  if (nextIdx < 0 || nextIdx >= arr.length) return
  const [item] = arr.splice(props.selectedSubIdx, 1)
  arr.splice(nextIdx, 0, item)
  emit('select-sub', nextIdx)
  notify()
}

function numOrUndef(raw: string): number | undefined {
  if (raw.trim() === '') return undefined
  const n = Number(raw)
  return Number.isFinite(n) ? n : undefined
}

function hapticSelectValue(haptic?: string | number): string {
  if (typeof haptic === 'number') return `num:${haptic}`
  return typeof haptic === 'string' && haptic !== '' ? haptic : 'light'
}

function onHapticSelectChange(target: DesignerButtonItem, raw: string) {
  if (raw.startsWith('num:')) {
    const n = Number(raw.slice(4))
    target.haptic = Number.isFinite(n) ? n : undefined
  } else {
    target.haptic = raw === 'light' ? undefined : raw
  }
  notify()
}
</script>

<template>
  <aside class="pd-rail pd-rail-right" aria-label="Widget inspector">
    <div v-if="!widget" class="pd-empty-inspector">
      <p class="pd-empty-title">No widget selected</p>
      <p class="pd-empty-body">
        Pick a widget in the left zone tree, switch the stage to Inspect mode and click a control, or add one with <strong>+ Add</strong>.
      </p>
    </div>

    <div v-else class="pd-inspector-body">
      <div class="pd-insp-header">
        <div>
          <div class="pd-insp-title">
            <template v-if="selectedSubIdx !== null && (widget.type === 'buttons' || widget.type === 'bettingBar' || widget.type === 'choices')">
              <button type="button" class="pd-back-link" @click="emit('select-sub', null)">
                {{ widget.type }}
              </button>
              <span class="pd-crumb-sep">/</span>
              <span>item #{{ selectedSubIdx + 1 }}</span>
            </template>
            <template v-else>
              Widget · {{ widget.type }}
            </template>
          </div>
          <div class="pd-insp-sub">
            Patch target: <code>{{ runtimeId }}</code>
          </div>
        </div>
        <span class="pd-zone-pill">{{ widget.zone }}</span>
      </div>

      <div v-if="inheritedOrient" class="pd-inherited-bar">
        <span>Showing inherited Shared widgets. Fork {{ inheritedOrient }} to edit separately.</span>
        <button
          type="button"
          class="pd-btn pd-btn-sm pd-btn-primary"
          @click="emit('fork-orient', inheritedOrient)"
        >
          Fork {{ inheritedOrient }}
        </button>
      </div>

      <fieldset class="pd-insp-fieldset" :disabled="Boolean(inheritedOrient)">
      <template v-if="selectedSubIdx !== null && (widget.type === 'buttons' || widget.type === 'bettingBar') && activeButtonItem">
        <div class="pd-field">
          <label class="pd-field-label" for="pd-sub-label">Label</label>
          <input
            id="pd-sub-label"
            type="text"
            class="pd-ctrl-input"
            :value="activeButtonItem.label"
            @input="activeButtonItem.label = ($event.target as HTMLInputElement).value; notify()"
          />
        </div>

        <div class="pd-two-col">
          <div class="pd-field">
            <label class="pd-field-label" for="pd-sub-sublabel">Sublabel</label>
            <input
              id="pd-sub-sublabel"
              type="text"
              class="pd-ctrl-input"
              placeholder="optional"
              :value="activeButtonItem.sublabel ?? ''"
              @input="activeButtonItem.sublabel = ($event.target as HTMLInputElement).value || undefined; notify()"
            />
          </div>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-sub-id">Item patch ID</label>
            <input
              id="pd-sub-id"
              type="text"
              class="pd-ctrl-input"
              placeholder="optional"
              :value="activeButtonItem.id ?? ''"
              @input="activeButtonItem.id = ($event.target as HTMLInputElement).value.trim() || undefined; notify()"
            />
          </div>
        </div>

        <div class="pd-field">
          <span class="pd-field-label">Color</span>
          <div class="pd-swatches">
            <button
              v-for="sw in WIDGET_COLOR_SWATCHES"
              :key="sw.id"
              type="button"
              class="pd-swatch"
              :title="sw.label"
              :aria-label="sw.label"
              :aria-pressed="(activeButtonItem.color ?? 'dark') === sw.id"
              :style="{ background: sw.hex }"
              @click="activeButtonItem.color = sw.id; notify()"
            />
          </div>
        </div>

        <div class="pd-field">
          <span class="pd-field-label">Output type</span>
          <div class="pd-seg pd-seg-full">
            <button
              type="button"
              :aria-pressed="activeButtonItem.bit !== undefined"
              @click="setButtonOutputMode(activeButtonItem, 'bit', 'act')"
            >
              Gamepad Bit
            </button>
            <button
              type="button"
              :aria-pressed="activeButtonItem.bit === undefined"
              @click="setButtonOutputMode(activeButtonItem, 'action', activeButtonItem.label.toLowerCase() || 'act')"
            >
              Pad Action
            </button>
          </div>
        </div>

        <div v-if="activeButtonItem.bit !== undefined" class="pd-field">
          <label class="pd-field-label" for="pd-sub-bit">W3C Button Bit (0–16)</label>
          <select
            id="pd-sub-bit"
            class="pd-ctrl-select"
            :value="activeButtonItem.bit"
            @change="activeButtonItem.bit = Number(($event.target as HTMLSelectElement).value); notify()"
          >
            <option v-for="b in W3C_BITS" :key="b.bit" :value="b.bit">
              {{ b.bit }} · {{ b.short }} ({{ b.label }})
            </option>
          </select>
        </div>

        <template v-else>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-sub-action">Action name (<code>{ a }</code>)</label>
            <input
              id="pd-sub-action"
              type="text"
              class="pd-ctrl-input"
              placeholder="e.g. fold, raise, attack"
              :value="activeButtonItem.action ?? ''"
              @input="activeButtonItem.action = ($event.target as HTMLInputElement).value.trim() || undefined; notify()"
            />
          </div>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-sub-payload">Extra payload JSON</label>
            <input
              id="pd-sub-payload"
              type="text"
              class="pd-ctrl-input pd-mono"
              placeholder='{"slot": 1}'
              :value="payloadDraft"
              @input="updatePayload(activeButtonItem, ($event.target as HTMLInputElement).value)"
            />
            <span v-if="payloadError" class="pd-inline-error">{{ payloadError }}</span>
          </div>
        </template>

        <div v-if="widget.type === 'bettingBar'" class="pd-field">
          <label class="pd-field-label" for="pd-sub-amt">Attach stepper amount (<code>amt</code>)</label>
          <select
            id="pd-sub-amt"
            class="pd-ctrl-select"
            :value="activeButtonItem.amt === undefined ? 'auto' : String(activeButtonItem.amt)"
            @change="
              activeButtonItem.amt =
                ($event.target as HTMLSelectElement).value === 'auto'
                  ? undefined
                  : ($event.target as HTMLSelectElement).value === 'true';
              notify()
            "
          >
            <option value="auto">Auto (attach on raise / bet)</option>
            <option value="true">Always attach amt</option>
            <option value="false">Never attach amt</option>
          </select>
        </div>

        <div class="pd-two-col">
          <div class="pd-field">
            <label class="pd-field-label" for="pd-sub-hold">Hold-to-confirm (ms)</label>
            <input
              id="pd-sub-hold"
              type="number"
              min="0"
              step="50"
              class="pd-ctrl-input"
              :value="activeButtonItem.holdMs ?? 0"
              @input="activeButtonItem.holdMs = Math.max(0, Number(($event.target as HTMLInputElement).value) || 0) || undefined; notify()"
            />
          </div>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-sub-haptic">Haptic cue</label>
            <select
              id="pd-sub-haptic"
              class="pd-ctrl-select"
              :value="hapticSelectValue(activeButtonItem.haptic)"
              @change="onHapticSelectChange(activeButtonItem, ($event.target as HTMLSelectElement).value)"
            >
              <option v-if="typeof activeButtonItem.haptic === 'number'" :value="`num:${activeButtonItem.haptic}`">
                {{ activeButtonItem.haptic }}ms (custom)
              </option>
              <option value="light">light (default)</option>
              <option value="medium">medium</option>
              <option value="heavy">heavy</option>
              <option value="select">select</option>
              <option value="success">success</option>
              <option value="warn">warn</option>
            </select>
          </div>
        </div>

        <label class="pd-check-row">
          <span>Disabled</span>
          <input
            type="checkbox"
            :checked="activeButtonItem.disabled === true"
            @change="activeButtonItem.disabled = ($event.target as HTMLInputElement).checked || undefined; notify()"
          />
        </label>

        <div class="pd-action-row">
          <button type="button" class="pd-btn pd-btn-sm" @click="moveSelectedSubItem(-1)">Move Up</button>
          <button type="button" class="pd-btn pd-btn-sm" @click="moveSelectedSubItem(1)">Move Down</button>
          <button type="button" class="pd-btn pd-btn-sm pd-btn-danger" @click="removeSelectedSubItem">Remove</button>
        </div>
      </template>

      <!-- Nested Choice Item Inspector (choices.choices[i]) -->
      <template v-else-if="selectedSubIdx !== null && widget.type === 'choices' && activeChoiceItem">
        <div class="pd-field">
          <label class="pd-field-label" for="pd-ch-label">Choice label</label>
          <input
            id="pd-ch-label"
            type="text"
            class="pd-ctrl-input"
            :value="activeChoiceItem.label"
            @input="activeChoiceItem.label = ($event.target as HTMLInputElement).value; notify()"
          />
        </div>
        <div class="pd-two-col">
          <div class="pd-field">
            <label class="pd-field-label" for="pd-ch-val">Outgoing value</label>
            <input
              id="pd-ch-val"
              type="text"
              class="pd-ctrl-input"
              placeholder="defaults to index"
              :value="activeChoiceItem.value ?? ''"
              @input="activeChoiceItem.value = ($event.target as HTMLInputElement).value || undefined; notify()"
            />
          </div>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-ch-sub">Sublabel</label>
            <input
              id="pd-ch-sub"
              type="text"
              class="pd-ctrl-input"
              placeholder="optional"
              :value="activeChoiceItem.sublabel ?? ''"
              @input="activeChoiceItem.sublabel = ($event.target as HTMLInputElement).value || undefined; notify()"
            />
          </div>
        </div>
        <div class="pd-field">
          <span class="pd-field-label">Color (default cycles palette)</span>
          <div class="pd-swatches">
            <button
              v-for="sw in WIDGET_COLOR_SWATCHES"
              :key="sw.id"
              type="button"
              class="pd-swatch"
              :title="sw.label"
              :aria-label="sw.label"
              :aria-pressed="activeChoiceItem.color === sw.id"
              :style="{ background: sw.hex }"
              @click="activeChoiceItem.color = activeChoiceItem.color === sw.id ? undefined : sw.id; notify()"
            />
          </div>
        </div>
        <label class="pd-check-row">
          <span>Disabled</span>
          <input
            type="checkbox"
            :checked="activeChoiceItem.disabled === true"
            @change="activeChoiceItem.disabled = ($event.target as HTMLInputElement).checked || undefined; notify()"
          />
        </label>
        <div class="pd-action-row">
          <button type="button" class="pd-btn pd-btn-sm" @click="moveSelectedSubItem(-1)">Move Up</button>
          <button type="button" class="pd-btn pd-btn-sm" @click="moveSelectedSubItem(1)">Move Down</button>
          <button type="button" class="pd-btn pd-btn-sm pd-btn-danger" @click="removeSelectedSubItem">Remove</button>
        </div>
      </template>

      <!-- Top-level Widget Inspector -->
      <template v-else>
        <!-- Shared Base Fields -->
        <div class="pd-two-col">
          <div class="pd-field">
            <label class="pd-field-label" for="pd-w-zone">Zone</label>
            <select
              id="pd-w-zone"
              class="pd-ctrl-select"
              :value="widget.zone"
              @change="widget.zone = ($event.target as HTMLSelectElement).value as PadZone; notify()"
            >
              <option v-for="z in PAD_ZONES" :key="z" :value="z">{{ z }}</option>
            </select>
          </div>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-w-id">Patch ID</label>
            <input
              id="pd-w-id"
              type="text"
              class="pd-ctrl-input"
              placeholder="optional"
              :value="widget.id ?? ''"
              @input="widget.id = ($event.target as HTMLInputElement).value.trim() || undefined; notify()"
            />
          </div>
        </div>

        <div class="pd-field">
          <label class="pd-field-label" for="pd-w-flex">CSS flex (optional)</label>
          <input
            id="pd-w-flex"
            type="text"
            class="pd-ctrl-input"
            placeholder="e.g. 1 or 0 0 auto"
            :value="widget.flex ?? ''"
            @input="
              widget.flex = ($event.target as HTMLInputElement).value.trim() === ''
                ? undefined
                : Number.isFinite(Number(($event.target as HTMLInputElement).value))
                  ? Number(($event.target as HTMLInputElement).value)
                  : ($event.target as HTMLInputElement).value.trim();
              notify()
            "
          />
        </div>

        <!-- JOYSTICK -->
        <template v-if="widget.type === 'joystick'">
          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-joy-axis">Stick axis</label>
              <select
                id="pd-joy-axis"
                class="pd-ctrl-select"
                :value="widget.axis ?? 'left'"
                @change="widget.axis = ($event.target as HTMLSelectElement).value as 'left' | 'right'; notify()"
              >
                <option value="left">left (axes 0, 1)</option>
                <option value="right">right (axes 2, 3)</option>
              </select>
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-joy-mode">Mode</label>
              <select
                id="pd-joy-mode"
                class="pd-ctrl-select"
                :value="widget.mode ?? 'dynamic'"
                @change="widget.mode = ($event.target as HTMLSelectElement).value as 'dynamic' | 'static'; notify()"
              >
                <option value="dynamic">dynamic (float)</option>
                <option value="static">static (fixed)</option>
              </select>
            </div>
          </div>

          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-joy-dz">Deadzone (0–0.9)</label>
              <input
                id="pd-joy-dz"
                type="number"
                min="0"
                max="0.9"
                step="0.02"
                class="pd-ctrl-input"
                :value="widget.deadzone ?? 0.12"
                @input="widget.deadzone = numOrUndef(($event.target as HTMLInputElement).value); notify()"
              />
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-joy-rad">Radius (px, auto)</label>
              <input
                id="pd-joy-rad"
                type="number"
                min="32"
                max="120"
                class="pd-ctrl-input"
                placeholder="auto"
                :value="widget.radius ?? ''"
                @input="widget.radius = numOrUndef(($event.target as HTMLInputElement).value); notify()"
              />
            </div>
          </div>

          <div class="pd-field">
            <label class="pd-field-label" for="pd-joy-label">Caption label</label>
            <input
              id="pd-joy-label"
              type="text"
              class="pd-ctrl-input"
              placeholder="optional"
              :value="widget.label ?? ''"
              @input="widget.label = ($event.target as HTMLInputElement).value || undefined; notify()"
            />
          </div>

          <label class="pd-check-row">
            <span>Edge rim haptic</span>
            <input
              type="checkbox"
              :checked="widget.edgeHaptic !== false"
              @change="widget.edgeHaptic = ($event.target as HTMLInputElement).checked; notify()"
            />
          </label>

          <label class="pd-check-row">
            <span>Shoulder button above stick</span>
            <input
              type="checkbox"
              :checked="Boolean(widget.shoulder)"
              @change="toggleShoulder(($event.target as HTMLInputElement).checked)"
            />
          </label>

          <div v-if="widget.shoulder" class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-sh-label">Shoulder label</label>
              <input
                id="pd-sh-label"
                type="text"
                class="pd-ctrl-input"
                :value="widget.shoulder.label"
                @input="widget.shoulder.label = ($event.target as HTMLInputElement).value; notify()"
              />
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-sh-bit">Shoulder bit</label>
              <select
                id="pd-sh-bit"
                class="pd-ctrl-select"
                :value="widget.shoulder.bit"
                @change="widget.shoulder.bit = Number(($event.target as HTMLSelectElement).value); notify()"
              >
                <option v-for="b in W3C_BITS" :key="b.bit" :value="b.bit">
                  {{ b.bit }} · {{ b.short }}
                </option>
              </select>
            </div>
          </div>
        </template>

        <!-- DPAD -->
        <template v-else-if="widget.type === 'dpad'">
          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-dpad-mode">Direction mode</label>
              <select
                id="pd-dpad-mode"
                class="pd-ctrl-select"
                :value="widget.mode ?? '4way'"
                @change="widget.mode = ($event.target as HTMLSelectElement).value as '4way' | '8way'; notify()"
              >
                <option value="4way">4-way (cardinal)</option>
                <option value="8way">8-way (diagonals)</option>
              </select>
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-dpad-dz">Deadzone (0–0.9)</label>
              <input
                id="pd-dpad-dz"
                type="number"
                min="0"
                max="0.9"
                step="0.02"
                class="pd-ctrl-input"
                :value="widget.deadzone ?? 0.2"
                @input="widget.deadzone = numOrUndef(($event.target as HTMLInputElement).value); notify()"
              />
            </div>
          </div>
          <p class="pd-help-note">Uses D-pad bits 12–15 (up, down, left, right).</p>
        </template>

        <!-- SINGLE BUTTON -->
        <template v-else-if="widget.type === 'button'">
          <div class="pd-field">
            <label class="pd-field-label" for="pd-btn-label">Label</label>
            <input
              id="pd-btn-label"
              type="text"
              class="pd-ctrl-input"
              :value="widget.label"
              @input="widget.label = ($event.target as HTMLInputElement).value; notify()"
            />
          </div>

          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-btn-sub">Sublabel</label>
              <input
                id="pd-btn-sub"
                type="text"
                class="pd-ctrl-input"
                placeholder="optional"
                :value="widget.sublabel ?? ''"
                @input="widget.sublabel = ($event.target as HTMLInputElement).value || undefined; notify()"
              />
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-btn-size">Size</label>
              <select
                id="pd-btn-size"
                class="pd-ctrl-select"
                :value="widget.size ?? 'md'"
                @change="widget.size = ($event.target as HTMLSelectElement).value as 'sm' | 'md' | 'lg'; notify()"
              >
                <option value="sm">sm (compact)</option>
                <option value="md">md (default)</option>
                <option value="lg">lg</option>
              </select>
            </div>
          </div>

          <div class="pd-field">
            <span class="pd-field-label">Color</span>
            <div class="pd-swatches">
              <button
                v-for="sw in WIDGET_COLOR_SWATCHES"
                :key="sw.id"
                type="button"
                class="pd-swatch"
                :title="sw.label"
                :aria-label="sw.label"
                :aria-pressed="(widget.color ?? 'dark') === sw.id"
                :style="{ background: sw.hex }"
                @click="widget.color = sw.id; notify()"
              />
            </div>
          </div>

          <div class="pd-field">
            <span class="pd-field-label">Output type</span>
            <div class="pd-seg pd-seg-full">
              <button
                type="button"
                :aria-pressed="widget.bit !== undefined"
                @click="setButtonOutputMode(widget, 'bit', 'act')"
              >
                Gamepad Bit
              </button>
              <button
                type="button"
                :aria-pressed="widget.bit === undefined"
                @click="setButtonOutputMode(widget, 'action', widget.label.toLowerCase() || 'act')"
              >
                Pad Action
              </button>
            </div>
          </div>

          <div v-if="widget.bit !== undefined" class="pd-field">
            <label class="pd-field-label" for="pd-btn-bit">W3C Button Bit (0–16)</label>
            <select
              id="pd-btn-bit"
              class="pd-ctrl-select"
              :value="widget.bit"
              @change="widget.bit = Number(($event.target as HTMLSelectElement).value); notify()"
            >
              <option v-for="b in W3C_BITS" :key="b.bit" :value="b.bit">
                {{ b.bit }} · {{ b.short }} ({{ b.label }})
              </option>
            </select>
          </div>

          <template v-else>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-btn-action">Action name (<code>{ a }</code>)</label>
              <input
                id="pd-btn-action"
                type="text"
                class="pd-ctrl-input"
                :value="widget.action ?? ''"
                @input="widget.action = ($event.target as HTMLInputElement).value.trim() || undefined; notify()"
              />
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-btn-payload">Extra payload JSON</label>
              <input
                id="pd-btn-payload"
                type="text"
                class="pd-ctrl-input pd-mono"
                placeholder='{"power": 2}'
                :value="payloadDraft"
                @input="updatePayload(widget, ($event.target as HTMLInputElement).value)"
              />
              <span v-if="payloadError" class="pd-inline-error">{{ payloadError }}</span>
            </div>
          </template>

          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-btn-hold">Hold-to-confirm (ms)</label>
              <input
                id="pd-btn-hold"
                type="number"
                min="0"
                step="50"
                class="pd-ctrl-input"
                :value="widget.holdMs ?? 0"
                @input="widget.holdMs = Math.max(0, Number(($event.target as HTMLInputElement).value) || 0) || undefined; notify()"
              />
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-btn-haptic">Haptic cue</label>
              <select
                id="pd-btn-haptic"
                class="pd-ctrl-select"
                :value="hapticSelectValue(widget.haptic)"
                @change="onHapticSelectChange(widget, ($event.target as HTMLSelectElement).value)"
              >
                <option v-if="typeof widget.haptic === 'number'" :value="`num:${widget.haptic}`">
                  {{ widget.haptic }}ms (custom)
                </option>
                <option value="light">light (default)</option>
                <option value="medium">medium</option>
                <option value="heavy">heavy</option>
                <option value="select">select</option>
                <option value="success">success</option>
                <option value="warn">warn</option>
              </select>
            </div>
          </div>

          <label class="pd-check-row">
            <span>Disabled</span>
            <input
              type="checkbox"
              :checked="widget.disabled === true"
              @change="widget.disabled = ($event.target as HTMLInputElement).checked || undefined; notify()"
            />
          </label>
          <p class="pd-help-note">To mute haptics globally, uncheck Widget haptics in Layout settings.</p>
        </template>

        <!-- BUTTONS CLUSTER -->
        <template v-else-if="widget.type === 'buttons'">
          <div class="pd-field">
            <label class="pd-field-label" for="pd-btns-layout">Cluster layout</label>
            <select
              id="pd-btns-layout"
              class="pd-ctrl-select"
              :value="widget.layout ?? 'grid-2x2'"
              @change="widget.layout = ($event.target as HTMLSelectElement).value as 'grid-2x2' | 'stack' | 'row'; notify()"
            >
              <option value="grid-2x2">grid-2x2</option>
              <option value="row">row</option>
              <option value="stack">stack</option>
            </select>
          </div>
          <label class="pd-check-row">
            <span>Disable whole cluster</span>
            <input
              type="checkbox"
              :checked="widget.disabled === true"
              @change="widget.disabled = ($event.target as HTMLInputElement).checked || undefined; notify()"
            />
          </label>
          <div class="pd-sub-section">
            <div class="pd-rail-head">
              <span class="pd-field-label">Buttons ({{ widget.items.length }})</span>
              <button type="button" class="pd-btn pd-btn-sm" @click="addClusterItem">+ Button</button>
            </div>
            <div class="pd-item-pills">
              <button
                v-for="(item, idx) in widget.items"
                :key="idx"
                type="button"
                class="pd-item-pill"
                @click="emit('select-sub', idx)"
              >
                <span class="pd-swatch-dot" :style="{ background: WIDGET_COLOR_SWATCHES.find((c) => c.id === (item.color ?? 'dark'))?.hex }" />
                <span>{{ item.label || `#${idx + 1}` }}</span>
                <span class="pd-mono">{{ item.bit !== undefined ? `b${item.bit}` : item.action || '' }}</span>
              </button>
            </div>
          </div>
        </template>

        <!-- TILT -->
        <template v-else-if="widget.type === 'tilt'">
          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-tilt-axis">Steer axis</label>
              <select
                id="pd-tilt-axis"
                class="pd-ctrl-select"
                :value="widget.axis ?? 'left'"
                @change="widget.axis = ($event.target as HTMLSelectElement).value as 'left' | 'right'; notify()"
              >
                <option value="left">left (mx / axes[0])</option>
                <option value="right">right (rx / axes[2])</option>
              </select>
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-tilt-max">Max angle (°)</label>
              <input
                id="pd-tilt-max"
                type="number"
                min="5"
                max="90"
                class="pd-ctrl-input"
                :value="widget.maxAngle ?? 35"
                @input="widget.maxAngle = numOrUndef(($event.target as HTMLInputElement).value); notify()"
              />
            </div>
          </div>
          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-tilt-dz">Deadzone (°)</label>
              <input
                id="pd-tilt-dz"
                type="number"
                min="0"
                max="45"
                step="0.5"
                class="pd-ctrl-input"
                :value="widget.deadzone ?? 4"
                @input="widget.deadzone = numOrUndef(($event.target as HTMLInputElement).value); notify()"
              />
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-tilt-label">Wheel label</label>
              <input
                id="pd-tilt-label"
                type="text"
                class="pd-ctrl-input"
                :value="widget.label ?? 'TILT TO STEER'"
                @input="widget.label = ($event.target as HTMLInputElement).value; notify()"
              />
            </div>
          </div>
          <label class="pd-check-row">
            <span>Invert steering</span>
            <input
              type="checkbox"
              :checked="widget.invert === true"
              @change="widget.invert = ($event.target as HTMLInputElement).checked; notify()"
            />
          </label>
          <label class="pd-check-row">
            <span>Top-bar RECENTER chip</span>
            <input
              type="checkbox"
              :checked="widget.recenterButton === true"
              @change="widget.recenterButton = ($event.target as HTMLInputElement).checked; notify()"
            />
          </label>
          <p class="pd-help-note">Drag the wheel horizontally in the preview to test steering output on desktop.</p>
        </template>

        <!-- BUZZER -->
        <template v-else-if="widget.type === 'buzzer'">
          <div class="pd-field">
            <label class="pd-field-label" for="pd-buz-label">Label</label>
            <input
              id="pd-buz-label"
              type="text"
              class="pd-ctrl-input"
              :value="widget.label ?? 'BUZZ'"
              @input="widget.label = ($event.target as HTMLInputElement).value; notify()"
            />
          </div>
          <div class="pd-field">
            <span class="pd-field-label">Color</span>
            <div class="pd-swatches">
              <button
                v-for="sw in WIDGET_COLOR_SWATCHES"
                :key="sw.id"
                type="button"
                class="pd-swatch"
                :title="sw.label"
                :aria-label="sw.label"
                :aria-pressed="(widget.color ?? 'red') === sw.id"
                :style="{ background: sw.hex }"
                @click="widget.color = sw.id; notify()"
              />
            </div>
          </div>
          <div class="pd-field">
            <span class="pd-field-label">Output type</span>
            <div class="pd-seg pd-seg-full">
              <button
                type="button"
                :aria-pressed="widget.bit !== undefined"
                @click="setButtonOutputMode(widget, 'bit', 'buzz')"
              >
                Gamepad Bit
              </button>
              <button
                type="button"
                :aria-pressed="widget.bit === undefined"
                @click="setButtonOutputMode(widget, 'action', 'buzz')"
              >
                Pad Action
              </button>
            </div>
          </div>
          <div v-if="widget.bit !== undefined" class="pd-field">
            <label class="pd-field-label" for="pd-buz-bit">W3C Button Bit (0–16)</label>
            <select
              id="pd-buz-bit"
              class="pd-ctrl-select"
              :value="widget.bit"
              @change="widget.bit = Number(($event.target as HTMLSelectElement).value); notify()"
            >
              <option v-for="b in W3C_BITS" :key="b.bit" :value="b.bit">
                {{ b.bit }} · {{ b.short }} ({{ b.label }})
              </option>
            </select>
          </div>
          <div v-else class="pd-field">
            <label class="pd-field-label" for="pd-buz-act">Action name (<code>{ a }</code>)</label>
            <input
              id="pd-buz-act"
              type="text"
              class="pd-ctrl-input"
              :value="widget.action ?? 'buzz'"
              @input="widget.action = ($event.target as HTMLInputElement).value.trim() || undefined; notify()"
            />
          </div>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-buz-lock">Lockout cooldown (ms)</label>
            <input
              id="pd-buz-lock"
              type="number"
              min="0"
              step="100"
              class="pd-ctrl-input"
              :value="widget.lockoutMs ?? 0"
              @input="widget.lockoutMs = Math.max(0, Number(($event.target as HTMLInputElement).value) || 0) || undefined; notify()"
            />
          </div>
        </template>

        <!-- CARD TRAY -->
        <template v-else-if="widget.type === 'cardTray'">
          <div class="pd-field">
            <label class="pd-field-label" for="pd-ct-cards">Cards (comma-separated)</label>
            <input
              id="pd-ct-cards"
              type="text"
              class="pd-ctrl-input pd-mono"
              placeholder="AS, 10H, ?, back"
              :value="cardsDraft"
              @input="updateCards(($event.target as HTMLInputElement).value)"
            />
          </div>
          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-ct-badge">Badge</label>
              <input
                id="pd-ct-badge"
                type="text"
                class="pd-ctrl-input"
                placeholder="e.g. BB, DEALER"
                :value="widget.badge ?? ''"
                @input="widget.badge = ($event.target as HTMLInputElement).value || undefined; notify()"
              />
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-ct-label">Label</label>
              <input
                id="pd-ct-label"
                type="text"
                class="pd-ctrl-input"
                placeholder="optional"
                :value="widget.label ?? ''"
                @input="widget.label = ($event.target as HTMLInputElement).value || undefined; notify()"
              />
            </div>
          </div>
          <label class="pd-check-row">
            <span>Hide cards behind peek</span>
            <input
              type="checkbox"
              :checked="widget.peek === true"
              @change="widget.peek = ($event.target as HTMLInputElement).checked; notify()"
            />
          </label>
          <div v-if="widget.peek" class="pd-field">
            <label class="pd-field-label" for="pd-ct-pm">Peek interaction</label>
            <select
              id="pd-ct-pm"
              class="pd-ctrl-select"
              :value="widget.peekMode ?? 'hold'"
              @change="widget.peekMode = ($event.target as HTMLSelectElement).value as 'hold' | 'toggle'; notify()"
            >
              <option value="hold">hold (release hides)</option>
              <option value="toggle">toggle (tap to reveal/hide)</option>
            </select>
          </div>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-ct-empty">Empty label</label>
            <input
              id="pd-ct-empty"
              type="text"
              class="pd-ctrl-input"
              placeholder="NO CARDS"
              :value="widget.emptyLabel ?? ''"
              @input="widget.emptyLabel = ($event.target as HTMLInputElement).value || undefined; notify()"
            />
          </div>
          <p class="pd-help-note">Always pass <code>{ occupant }</code> to <code>CouchKit.sendToPad</code> when patching private hands.</p>
        </template>

        <!-- BETTING BAR -->
        <template v-else-if="widget.type === 'bettingBar'">
          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-bet-val">Value</label>
              <input
                id="pd-bet-val"
                type="number"
                class="pd-ctrl-input"
                :value="widget.value ?? 0"
                @input="widget.value = numOrUndef(($event.target as HTMLInputElement).value); notify()"
              />
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-bet-step">Step</label>
              <input
                id="pd-bet-step"
                type="number"
                min="0.01"
                class="pd-ctrl-input"
                :value="widget.step ?? 1"
                @input="widget.step = numOrUndef(($event.target as HTMLInputElement).value); notify()"
              />
            </div>
          </div>
          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-bet-min">Min</label>
              <input
                id="pd-bet-min"
                type="number"
                class="pd-ctrl-input"
                :value="widget.min ?? 0"
                @input="widget.min = numOrUndef(($event.target as HTMLInputElement).value); notify()"
              />
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-bet-max">Max (blank = unbounded)</label>
              <input
                id="pd-bet-max"
                type="number"
                class="pd-ctrl-input"
                placeholder="unbounded"
                :value="widget.max ?? ''"
                @input="widget.max = numOrUndef(($event.target as HTMLInputElement).value); notify()"
              />
            </div>
          </div>
          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-bet-pot">Pot</label>
              <input
                id="pd-bet-pot"
                type="number"
                class="pd-ctrl-input"
                placeholder="optional"
                :value="widget.pot ?? ''"
                @input="widget.pot = numOrUndef(($event.target as HTMLInputElement).value); notify()"
              />
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-bet-prefix">Prefix</label>
              <input
                id="pd-bet-prefix"
                type="text"
                class="pd-ctrl-input"
                placeholder="$"
                :value="widget.prefix ?? ''"
                @input="widget.prefix = ($event.target as HTMLInputElement).value || undefined; notify()"
              />
            </div>
          </div>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-bet-presets">Presets (comma-separated)</label>
            <input
              id="pd-bet-presets"
              type="text"
              class="pd-ctrl-input"
              placeholder="MIN, ½ POT, POT, ALL-IN"
              :value="presetsDraft"
              @input="updatePresets(($event.target as HTMLInputElement).value)"
            />
          </div>
          <label class="pd-check-row">
            <span>Disabled</span>
            <input
              type="checkbox"
              :checked="widget.disabled === true"
              @change="widget.disabled = ($event.target as HTMLInputElement).checked || undefined; notify()"
            />
          </label>
          <div class="pd-sub-section">
            <div class="pd-rail-head">
              <span class="pd-field-label">Actions ({{ widget.actions?.length ?? 0 }})</span>
              <button type="button" class="pd-btn pd-btn-sm" @click="addClusterItem">+ Action</button>
            </div>
            <div class="pd-item-pills">
              <button
                v-for="(act, idx) in widget.actions ?? []"
                :key="idx"
                type="button"
                class="pd-item-pill"
                @click="emit('select-sub', idx)"
              >
                <span class="pd-swatch-dot" :style="{ background: WIDGET_COLOR_SWATCHES.find((c) => c.id === (act.color ?? 'dark'))?.hex }" />
                <span>{{ act.label || `#${idx + 1}` }}</span>
              </button>
            </div>
          </div>
        </template>

        <!-- CHOICES -->
        <template v-else-if="widget.type === 'choices'">
          <div class="pd-field">
            <label class="pd-field-label" for="pd-ch-prompt">Prompt text</label>
            <input
              id="pd-ch-prompt"
              type="text"
              class="pd-ctrl-input"
              :value="widget.prompt ?? ''"
              @input="widget.prompt = ($event.target as HTMLInputElement).value || undefined; notify()"
            />
          </div>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-ch-action">Action name (<code>{ a }</code>)</label>
            <input
              id="pd-ch-action"
              type="text"
              class="pd-ctrl-input"
              :value="widget.action ?? 'answer'"
              @input="widget.action = ($event.target as HTMLInputElement).value.trim() || undefined; notify()"
            />
          </div>
          <label class="pd-check-row">
            <span>Lock after player answers</span>
            <input
              type="checkbox"
              :checked="widget.lockOnAnswer !== false"
              @change="widget.lockOnAnswer = ($event.target as HTMLInputElement).checked; notify()"
            />
          </label>
          <div class="pd-sub-section">
            <div class="pd-rail-head">
              <span class="pd-field-label">Choices ({{ widget.choices.length }} / 4 max)</span>
              <button type="button" class="pd-btn pd-btn-sm" :disabled="widget.choices.length >= 4" @click="addClusterItem">
                + Choice
              </button>
            </div>
            <div class="pd-item-pills">
              <button
                v-for="(ch, idx) in widget.choices"
                :key="idx"
                type="button"
                class="pd-item-pill"
                @click="emit('select-sub', idx)"
              >
                <span>{{ ch.label || `#${idx + 1}` }}</span>
              </button>
            </div>
          </div>
        </template>

        <!-- PROMPT -->
        <template v-else-if="widget.type === 'prompt'">
          <div class="pd-field">
            <label class="pd-field-label" for="pd-pr-label">Label</label>
            <input
              id="pd-pr-label"
              type="text"
              class="pd-ctrl-input"
              :value="widget.label ?? ''"
              @input="widget.label = ($event.target as HTMLInputElement).value || undefined; notify()"
            />
          </div>
          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-pr-ph">Placeholder</label>
              <input
                id="pd-pr-ph"
                type="text"
                class="pd-ctrl-input"
                :value="widget.placeholder ?? 'Type here…'"
                @input="widget.placeholder = ($event.target as HTMLInputElement).value || undefined; notify()"
              />
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-pr-btn">Submit label</label>
              <input
                id="pd-pr-btn"
                type="text"
                class="pd-ctrl-input"
                :value="widget.submitLabel ?? 'SEND'"
                @input="widget.submitLabel = ($event.target as HTMLInputElement).value || undefined; notify()"
              />
            </div>
          </div>
          <div class="pd-two-col">
            <div class="pd-field">
              <label class="pd-field-label" for="pd-pr-act">Action name</label>
              <input
                id="pd-pr-act"
                type="text"
                class="pd-ctrl-input"
                :value="widget.action ?? 'prompt'"
                @input="widget.action = ($event.target as HTMLInputElement).value.trim() || undefined; notify()"
              />
            </div>
            <div class="pd-field">
              <label class="pd-field-label" for="pd-pr-max">Max length</label>
              <input
                id="pd-pr-max"
                type="number"
                min="1"
                max="500"
                class="pd-ctrl-input"
                :value="widget.maxLength ?? 80"
                @input="widget.maxLength = numOrUndef(($event.target as HTMLInputElement).value); notify()"
              />
            </div>
          </div>
          <div class="pd-field">
            <span class="pd-field-label">Submit button color</span>
            <div class="pd-swatches">
              <button
                v-for="sw in WIDGET_COLOR_SWATCHES"
                :key="sw.id"
                type="button"
                class="pd-swatch"
                :title="sw.label"
                :aria-label="sw.label"
                :aria-pressed="(widget.color ?? 'green') === sw.id"
                :style="{ background: sw.hex }"
                @click="widget.color = sw.id; notify()"
              />
            </div>
          </div>
          <label class="pd-check-row">
            <span>Dismiss keyboard on submit</span>
            <input
              type="checkbox"
              :checked="widget.blurOnSubmit !== false"
              @change="widget.blurOnSubmit = ($event.target as HTMLInputElement).checked; notify()"
            />
          </label>
        </template>

        <!-- TEXT -->
        <template v-else-if="widget.type === 'text'">
          <div class="pd-field">
            <label class="pd-field-label" for="pd-txt-body">Text</label>
            <textarea
              id="pd-txt-body"
              rows="3"
              class="pd-ctrl-textarea"
              :value="widget.text ?? ''"
              @input="widget.text = ($event.target as HTMLTextAreaElement).value; notify()"
            />
          </div>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-txt-size">Text size</label>
            <select
              id="pd-txt-size"
              class="pd-ctrl-select"
              :value="widget.size ?? 'md'"
              @change="widget.size = ($event.target as HTMLSelectElement).value as 'sm' | 'md' | 'lg'; notify()"
            >
              <option value="sm">sm</option>
              <option value="md">md (default)</option>
              <option value="lg">lg</option>
            </select>
          </div>
          <p class="pd-help-note"><code>size</code> is construction-only; live <code>couchPatch</code> updates <code>text</code>.</p>
        </template>

        <!-- LOBBY -->
        <template v-else-if="widget.type === 'lobby'">
          <div class="pd-field">
            <label class="pd-field-label" for="pd-lob-title">Card title</label>
            <input
              id="pd-lob-title"
              type="text"
              class="pd-ctrl-input"
              :value="widget.title ?? 'LOBBY'"
              @input="widget.title = ($event.target as HTMLInputElement).value; notify()"
            />
          </div>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-lob-sub">Subtitle</label>
            <input
              id="pd-lob-sub"
              type="text"
              class="pd-ctrl-input"
              :value="widget.subtitle ?? 'Pick a name and color'"
              @input="widget.subtitle = ($event.target as HTMLInputElement).value; notify()"
            />
          </div>
          <div class="pd-field">
            <label class="pd-field-label" for="pd-lob-ph">Name placeholder</label>
            <input
              id="pd-lob-ph"
              type="text"
              class="pd-ctrl-input"
              :value="widget.namePlaceholder ?? 'Your name'"
              @input="widget.namePlaceholder = ($event.target as HTMLInputElement).value; notify()"
            />
          </div>
          <p class="pd-help-note">Built-in companion for <code>CouchKit.createLobby(...)</code>. Test host state in Simulate TV.</p>
        </template>

        <!-- Widget Actions -->
        <div class="pd-action-row pd-mt-12">
          <button type="button" class="pd-btn pd-flex-1" @click="emit('duplicate', widget._uid)">
            Duplicate
          </button>
          <button type="button" class="pd-btn pd-btn-danger pd-flex-1" @click="emit('delete', widget._uid)">
            Delete
          </button>
        </div>
      </template>
      </fieldset>

      <!-- Live Validation Warnings -->
      <div v-if="issues.length > 0" class="pd-issues-box">
        <div class="pd-issues-title">Layout checks ({{ issues.length }})</div>
        <div
          v-for="(issue, idx) in issues"
          :key="idx"
          class="pd-issue-row"
          :class="issue.severity"
        >
          <span class="pd-issue-badge">{{ issue.severity === 'error' ? 'ERR' : 'WARN' }}</span>
          <span>{{ issue.message }}</span>
        </div>
      </div>
    </div>
  </aside>
</template>

<style scoped>
.pd-rail-right {
  border-left: 1px solid var(--pd-border);
}

.pd-empty-inspector {
  padding: 24px 16px;
  color: var(--pd-text-2);
}

.pd-empty-title {
  margin: 0 0 6px;
  font-size: 13px;
  font-weight: 700;
  color: var(--pd-text-1);
}

.pd-empty-body {
  margin: 0;
  font-size: 12px;
  line-height: 1.5;
}

.pd-inspector-body {
  padding: 12px 14px 18px;
}

.pd-inherited-bar {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding: 8px 9px;
  margin-bottom: 10px;
  border-radius: 7px;
  border: 1px solid var(--pd-border-strong);
  background: var(--pd-bg-soft);
  font-size: 11.5px;
  color: var(--pd-text-2);
}

.pd-insp-fieldset {
  border: 0;
  margin: 0;
  padding: 0;
  min-width: 0;
}

.pd-insp-fieldset:disabled {
  opacity: 0.6;
}

.pd-insp-header {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 8px;
  padding-bottom: 10px;
  margin-bottom: 10px;
  border-bottom: 1px solid var(--pd-border);
}

.pd-insp-title {
  font-size: 12.5px;
  font-weight: 700;
  color: var(--pd-text-1);
  display: flex;
  align-items: center;
  gap: 5px;
}

.pd-back-link {
  border: 0;
  background: transparent;
  padding: 0;
  color: var(--pd-brand);
  font-weight: 700;
  cursor: pointer;
}

.pd-back-link:hover {
  text-decoration: underline;
}

.pd-crumb-sep {
  color: var(--pd-text-3);
}

.pd-insp-sub {
  margin-top: 2px;
  font-size: 11px;
  color: var(--pd-text-3);
}

.pd-insp-sub code {
  font-family: var(--pd-mono);
  color: var(--pd-text-2);
}

.pd-zone-pill {
  font-family: var(--pd-mono);
  font-size: 11px;
  padding: 2px 7px;
  border-radius: 5px;
  background: var(--pd-bg-soft);
  border: 1px solid var(--pd-border);
  color: var(--pd-text-2);
}

.pd-two-col {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 8px;
}

.pd-ctrl-textarea {
  width: 100%;
  padding: 6px 9px;
  border-radius: 7px;
  border: 1px solid var(--pd-border);
  background: var(--pd-bg-soft);
  color: var(--pd-text-1);
  font-size: 12.5px;
  resize: vertical;
}

.pd-swatches {
  display: flex;
  align-items: center;
  gap: 7px;
}

.pd-swatch {
  width: 24px;
  height: 24px;
  border-radius: 7px;
  border: 2px solid transparent;
  cursor: pointer;
  padding: 0;
}

.pd-swatch[aria-pressed='true'] {
  border-color: var(--pd-text-1);
  box-shadow: 0 0 0 2px var(--pd-bg-alt);
}

.pd-seg-full {
  display: flex;
  width: 100%;
}

.pd-seg-full button {
  flex: 1 1 0;
}

.pd-help-note {
  margin: 6px 0 0;
  font-size: 11.5px;
  line-height: 1.45;
  color: var(--pd-text-2);
}

.pd-help-note code {
  font-family: var(--pd-mono);
  font-size: 11px;
}

.pd-inline-error {
  display: block;
  margin-top: 4px;
  font-size: 11px;
  color: var(--pd-danger);
}

.pd-sub-section {
  margin-top: 10px;
  padding-top: 10px;
  border-top: 1px solid var(--pd-border);
}

.pd-item-pills {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
}

.pd-item-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 8px;
  border-radius: 6px;
  border: 1px solid var(--pd-border);
  background: var(--pd-bg-soft);
  color: var(--pd-text-1);
  font-size: 11.5px;
  font-weight: 600;
  cursor: pointer;
}

.pd-item-pill:hover {
  border-color: var(--pd-brand);
  color: var(--pd-brand);
}

.pd-swatch-dot {
  width: 8px;
  height: 8px;
  border-radius: 50%;
}

.pd-action-row {
  display: flex;
  gap: 8px;
}

.pd-flex-1 {
  flex: 1 1 0;
  justify-content: center;
}

.pd-mt-12 {
  margin-top: 12px;
}

.pd-mono {
  font-family: var(--pd-mono);
}

.pd-issues-box {
  margin-top: 14px;
  padding-top: 10px;
  border-top: 1px solid var(--pd-border);
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.pd-issues-title {
  font-size: 11px;
  font-weight: 700;
  color: var(--pd-text-2);
}

.pd-issue-row {
  display: flex;
  align-items: flex-start;
  gap: 6px;
  padding: 6px 8px;
  border-radius: 6px;
  font-size: 11.5px;
  line-height: 1.4;
}

.pd-issue-row.warning {
  background: var(--pd-warn-soft);
  color: var(--pd-warn);
}

.pd-issue-row.error {
  background: var(--pd-danger-soft);
  color: var(--pd-danger);
}

.pd-issue-badge {
  font-family: var(--pd-mono);
  font-size: 9.5px;
  font-weight: 800;
  padding: 1px 4px;
  border-radius: 4px;
  border: 1px solid currentColor;
  flex: 0 0 auto;
  margin-top: 1px;
}
</style>
