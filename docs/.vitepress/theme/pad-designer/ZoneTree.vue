<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import {
  PAD_ZONES,
  WIDGET_CATALOG,
  WIDGET_GROUPS,
  bitShortLabel,
  colorSwatchHex,
  getActiveWidgets,
  getEffectiveGlobal,
  getPhaseNames,
  hasOrientationOverride,
  isValidPhaseName,
  widgetDisplayName,
  widgetIcon,
  widgetSummary,
  type DesignerSpec,
  type DesignerWidget,
  type GlobalSettingKey,
  type OrientScope,
  type PadOrientation,
  type PadWidgetType,
  type PadZone,
} from './schema'

const props = defineProps<{
  spec: DesignerSpec
  activePhase: string | null
  orientScope: OrientScope
  selectedUid: string | null
  selectedSubIdx: number | null
  specByteSize: number
}>()

const emit = defineEmits<{
  (e: 'update-global', payload: { key: GlobalSettingKey; value: unknown }): void
  (e: 'reset-phase-global', key: GlobalSettingKey): void
  (e: 'select-phase', phase: string | null): void
  (e: 'add-phase', name: string): void
  (e: 'delete-phase', name: string): void
  (e: 'set-initial-phase', name: string | undefined): void
  (e: 'select-orient-scope', scope: OrientScope): void
  (e: 'toggle-orient-override', orient: 'landscape' | 'portrait', enable: boolean): void
  (e: 'select-widget', payload: { uid: string; subIdx: number | null }): void
  (e: 'add-widget', payload: { type: PadWidgetType; zone: PadZone }): void
  (e: 'move-widget', payload: { uid: string; delta: -1 | 1 }): void
  (e: 'delete-widget', uid: string): void
}>()

const openAddZone = ref<PadZone | null>(null)
const showAdvancedGlobals = ref(false)
const addingPhase = ref(false)
const newPhaseName = ref('')
const phaseNameError = ref<string | null>(null)
const phaseInputRef = ref<HTMLInputElement | null>(null)

const phaseNames = computed(() => getPhaseNames(props.spec))
const inPhase = computed(() => props.activePhase !== null && phaseNames.value.includes(props.activePhase))

const titleMeta = computed(() => getEffectiveGlobal(props.spec, props.activePhase, 'title'))
const nameMeta = computed(() => getEffectiveGlobal(props.spec, props.activePhase, 'name'))
const orientMeta = computed(() => getEffectiveGlobal(props.spec, props.activePhase, 'orientation'))
const hapticsMeta = computed(() => getEffectiveGlobal(props.spec, props.activePhase, 'haptics'))
const gripMeta = computed(() => getEffectiveGlobal(props.spec, props.activePhase, 'gripToggle'))
const classMeta = computed(() => getEffectiveGlobal(props.spec, props.activePhase, 'className'))

const hasLandscapeOverride = computed(() =>
  hasOrientationOverride(props.spec, props.activePhase, 'landscape')
)
const hasPortraitOverride = computed(() =>
  hasOrientationOverride(props.spec, props.activePhase, 'portrait')
)
const isInheritedOrientView = computed(
  () =>
    props.orientScope !== 'shared' &&
    !(props.orientScope === 'landscape' ? hasLandscapeOverride.value : hasPortraitOverride.value)
)

const activeWidgets = computed(() =>
  getActiveWidgets(props.spec, props.activePhase, props.orientScope)
)

const widgetsByZone = computed<Record<PadZone, DesignerWidget[]>>(() => {
  const by: Record<PadZone, DesignerWidget[]> = { left: [], center: [], right: [] }
  for (const w of activeWidgets.value) {
    by[w.zone].push(w)
  }
  return by
})

const zoneLabels: Record<PadZone, string> = {
  left: 'Left',
  center: 'Center',
  right: 'Right',
}

function toggleAddMenu(zone: PadZone) {
  openAddZone.value = openAddZone.value === zone ? null : zone
}

function pickWidget(type: PadWidgetType, zone: PadZone) {
  openAddZone.value = null
  emit('add-widget', { type, zone })
}

function startAddPhase() {
  addingPhase.value = true
  newPhaseName.value = ''
  phaseNameError.value = null
  requestAnimationFrame(() => phaseInputRef.value?.focus())
}

function commitAddPhase() {
  const clean = newPhaseName.value.trim().replace(/[^a-zA-Z0-9_-]/g, '')
  if (!clean) {
    addingPhase.value = false
    phaseNameError.value = null
    return
  }
  if (!isValidPhaseName(clean)) {
    phaseNameError.value = `"${clean}" is a reserved name.`
    return
  }
  emit('add-phase', clean)
  addingPhase.value = false
  newPhaseName.value = ''
  phaseNameError.value = null
}

function onDocClick(ev: MouseEvent) {
  if (!openAddZone.value) return
  const target = ev.target as HTMLElement | null
  if (target && target.closest('.pd-zone-add-wrap')) return
  openAddZone.value = null
}

onMounted(() => document.addEventListener('click', onDocClick))
onBeforeUnmount(() => document.removeEventListener('click', onDocClick))
</script>

<template>
  <aside class="pd-rail pd-rail-left" aria-label="Layout structure">
    <!-- Scope & Phases -->
    <section class="pd-rail-section">
      <div class="pd-rail-head">
        <span class="pd-rail-title">Scope &amp; phases</span>
        <button
          v-if="!addingPhase"
          type="button"
          class="pd-btn pd-btn-sm"
          @click="startAddPhase"
        >
          + Phase
        </button>
      </div>

      <div v-if="addingPhase" class="pd-inline-row pd-mb-6">
        <input
          ref="phaseInputRef"
          v-model="newPhaseName"
          type="text"
          class="pd-ctrl-input pd-flex-1"
          placeholder="e.g. buzz, answer"
          @input="phaseNameError = null"
          @keydown.enter.prevent="commitAddPhase"
          @keydown.escape="addingPhase = false; phaseNameError = null"
        />
        <button type="button" class="pd-btn pd-btn-sm pd-btn-primary" @click="commitAddPhase">Add</button>
        <button type="button" class="pd-btn pd-btn-sm" @click="addingPhase = false; phaseNameError = null">Cancel</button>
      </div>
      <div v-if="phaseNameError" class="pd-phase-err">{{ phaseNameError }}</div>

      <div v-if="phaseNames.length > 0" class="pd-phase-chips">
        <button
          type="button"
          class="pd-chip"
          :aria-pressed="activePhase === null"
          @click="emit('select-phase', null)"
        >
          Base
        </button>
        <button
          v-for="name in phaseNames"
          :key="name"
          type="button"
          class="pd-chip"
          :aria-pressed="activePhase === name"
          @click="emit('select-phase', name)"
        >
          {{ name }}
          <span v-if="spec.initialPhase === name" class="pd-chip-tag">init</span>
        </button>
      </div>

      <div v-if="inPhase && activePhase" class="pd-phase-actions">
        <button
          type="button"
          class="pd-btn pd-btn-sm"
          @click="emit('set-initial-phase', spec.initialPhase === activePhase ? undefined : activePhase)"
        >
          {{ spec.initialPhase === activePhase ? 'Unset initial' : 'Set initial phase' }}
        </button>
        <button
          type="button"
          class="pd-btn pd-btn-sm pd-btn-danger"
          @click="emit('delete-phase', activePhase)"
        >
          Delete phase
        </button>
      </div>

      <!-- Orientation override scope -->
      <div class="pd-scope-row">
        <span class="pd-field-label-inline">Layout body</span>
        <div class="pd-seg" role="group" aria-label="Orientation layout scope">
          <button
            type="button"
            :aria-pressed="orientScope === 'shared'"
            @click="emit('select-orient-scope', 'shared')"
          >
            Shared
          </button>
          <button
            type="button"
            :aria-pressed="orientScope === 'landscape'"
            @click="emit('select-orient-scope', 'landscape')"
          >
            Land<span v-if="hasLandscapeOverride" class="pd-dot-on" aria-hidden="true">•</span>
          </button>
          <button
            type="button"
            :aria-pressed="orientScope === 'portrait'"
            @click="emit('select-orient-scope', 'portrait')"
          >
            Port<span v-if="hasPortraitOverride" class="pd-dot-on" aria-hidden="true">•</span>
          </button>
        </div>
      </div>

      <div
        v-if="orientScope !== 'shared'"
        class="pd-override-banner"
      >
        <template v-if="orientScope === 'landscape' ? hasLandscapeOverride : hasPortraitOverride">
          <span>Custom {{ orientScope }} override active.</span>
          <button
            type="button"
            class="pd-link-btn"
            @click="emit('toggle-orient-override', orientScope, false)"
          >
            Remove
          </button>
        </template>
        <template v-else>
          <span>Inherits Shared layout.</span>
          <button
            type="button"
            class="pd-link-btn"
            @click="emit('toggle-orient-override', orientScope, true)"
          >
            Fork {{ orientScope }}
          </button>
        </template>
      </div>
    </section>

    <!-- Layout Settings -->
    <section class="pd-rail-section">
      <div class="pd-rail-head">
        <span class="pd-rail-title">
          {{ inPhase ? `Phase "${activePhase}" settings` : 'Layout settings' }}
        </span>
        <span class="pd-rail-meta">{{ specByteSize }} B</span>
      </div>

      <div class="pd-field">
        <div class="pd-field-head">
          <label class="pd-field-label" for="pd-spec-title">Pad title</label>
          <span v-if="inPhase" class="pd-inherit-pill" :class="{ overridden: !titleMeta.inherited }">
            {{ titleMeta.inherited ? 'Inherited' : 'Overridden' }}
            <button
              v-if="!titleMeta.inherited"
              type="button"
              class="pd-inherit-reset"
              title="Reset to inherited base value"
              @click="emit('reset-phase-global', 'title')"
            >
              ×
            </button>
          </span>
        </div>
        <input
          id="pd-spec-title"
          type="text"
          class="pd-ctrl-input"
          :value="titleMeta.value ?? ''"
          placeholder="Top bar title"
          @input="emit('update-global', { key: 'title', value: ($event.target as HTMLInputElement).value })"
        />
      </div>

      <div class="pd-field">
        <div class="pd-field-head">
          <label class="pd-field-label" for="pd-spec-orient">Orientation mode</label>
          <span v-if="inPhase" class="pd-inherit-pill" :class="{ overridden: !orientMeta.inherited }">
            {{ orientMeta.inherited ? 'Inherited' : 'Overridden' }}
            <button
              v-if="!orientMeta.inherited"
              type="button"
              class="pd-inherit-reset"
              title="Reset to inherited base value"
              @click="emit('reset-phase-global', 'orientation')"
            >
              ×
            </button>
          </span>
        </div>
        <select
          id="pd-spec-orient"
          class="pd-ctrl-select"
          :value="orientMeta.value ?? 'auto'"
          @change="emit('update-global', { key: 'orientation', value: ($event.target as HTMLSelectElement).value as PadOrientation })"
        >
          <option value="auto">auto (reflow + grip chip)</option>
          <option value="landscape">landscape (lock + rotate prompt)</option>
          <option value="portrait">portrait (lock + rotate prompt)</option>
        </select>
      </div>

      <label class="pd-check-row">
        <span>
          Widget haptics
          <span v-if="inPhase && !hapticsMeta.inherited" class="pd-mini-tag">override</span>
        </span>
        <span class="pd-check-right">
          <button
            v-if="inPhase && !hapticsMeta.inherited"
            type="button"
            class="pd-link-btn"
            @click.prevent="emit('reset-phase-global', 'haptics')"
          >
            reset
          </button>
          <input
            type="checkbox"
            :checked="hapticsMeta.value !== false"
            @change="emit('update-global', { key: 'haptics', value: ($event.target as HTMLInputElement).checked })"
          />
        </span>
      </label>

      <label class="pd-check-row">
        <span>
          Show grip toggle chip
          <span v-if="inPhase && !gripMeta.inherited" class="pd-mini-tag">override</span>
        </span>
        <span class="pd-check-right">
          <button
            v-if="inPhase && !gripMeta.inherited"
            type="button"
            class="pd-link-btn"
            @click.prevent="emit('reset-phase-global', 'gripToggle')"
          >
            reset
          </button>
          <input
            type="checkbox"
            :checked="gripMeta.value !== false"
            @change="emit('update-global', { key: 'gripToggle', value: ($event.target as HTMLInputElement).checked })"
          />
        </span>
      </label>

      <button
        type="button"
        class="pd-more-toggle"
        @click="showAdvancedGlobals = !showAdvancedGlobals"
      >
        {{ showAdvancedGlobals ? 'Hide' : 'More' }} options (name, className)
      </button>

      <div v-if="showAdvancedGlobals" class="pd-advanced-box">
        <div class="pd-field">
          <div class="pd-field-head">
            <label class="pd-field-label" for="pd-spec-name">Fallback player name</label>
            <button
              v-if="inPhase && !nameMeta.inherited"
              type="button"
              class="pd-link-btn"
              @click="emit('reset-phase-global', 'name')"
            >
              reset
            </button>
          </div>
          <input
            id="pd-spec-name"
            type="text"
            class="pd-ctrl-input"
            maxlength="18"
            :value="nameMeta.value ?? ''"
            placeholder="Player"
            @input="emit('update-global', { key: 'name', value: ($event.target as HTMLInputElement).value })"
          />
        </div>
        <div class="pd-field">
          <div class="pd-field-head">
            <label class="pd-field-label" for="pd-spec-class">Root className</label>
            <button
              v-if="inPhase && !classMeta.inherited"
              type="button"
              class="pd-link-btn"
              @click="emit('reset-phase-global', 'className')"
            >
              reset
            </button>
          </div>
          <input
            id="pd-spec-class"
            type="text"
            class="pd-ctrl-input"
            :value="classMeta.value ?? ''"
            placeholder="optional CSS class"
            @input="emit('update-global', { key: 'className', value: ($event.target as HTMLInputElement).value })"
          />
        </div>
      </div>
    </section>

    <!-- Zones & Widgets Tree -->
    <section class="pd-rail-section pd-zones-section">
      <div class="pd-rail-head">
        <span class="pd-rail-title">Zones &amp; widgets</span>
        <span class="pd-rail-meta">
          {{ activeWidgets.length }} {{ activeWidgets.length === 1 ? 'widget' : 'widgets' }}
        </span>
      </div>

      <div v-for="zone in PAD_ZONES" :key="zone" class="pd-zone-block">
        <div class="pd-zone-header">
          <span class="pd-zone-name">
            {{ zoneLabels[zone] }}
            <span class="pd-zone-badge">{{ widgetsByZone[zone].length }}</span>
          </span>
          <div class="pd-zone-add-wrap">
            <button
              type="button"
              class="pd-btn pd-btn-sm"
              :disabled="isInheritedOrientView"
              :title="isInheritedOrientView ? `Fork ${orientScope} layout first to add widgets` : `Add widget to ${zone} zone`"
              :aria-expanded="openAddZone === zone"
              @click.stop="toggleAddMenu(zone)"
            >
              + Add
            </button>
            <div v-if="openAddZone === zone" class="pd-add-menu" role="menu">
              <template v-for="grp in WIDGET_GROUPS" :key="grp">
                <div class="pd-add-menu-group">{{ grp }}</div>
                <button
                  v-for="entry in WIDGET_CATALOG.filter((e) => e.group === grp)"
                  :key="entry.type"
                  type="button"
                  role="menuitem"
                  @click="pickWidget(entry.type, zone)"
                >
                  <span>{{ entry.label }}</span>
                  <span class="pd-add-hint">{{ entry.hint }}</span>
                </button>
              </template>
            </div>
          </div>
        </div>

        <div v-if="widgetsByZone[zone].length === 0" class="pd-zone-empty">
          Empty zone
        </div>

        <div v-else class="pd-zone-list">
          <div v-for="(w, wIdx) in widgetsByZone[zone]" :key="w._uid" class="pd-tree-group">
            <div class="pd-tree-row">
              <button
                type="button"
                class="pd-tree-item"
                :class="{ selected: selectedUid === w._uid && selectedSubIdx === null }"
                @click="emit('select-widget', { uid: w._uid, subIdx: null })"
              >
                <span class="pd-tree-icon" aria-hidden="true">{{ widgetIcon(w.type) }}</span>
                <span class="pd-tree-main">
                  <span class="pd-tree-name">
                    {{ widgetDisplayName(w) }}
                    <span v-if="w.id" class="pd-tree-id">#{{ w.id }}</span>
                  </span>
                  <span class="pd-tree-sub">{{ widgetSummary(w) }}</span>
                </span>
              </button>
              <div class="pd-tree-mini-btns">
                <button
                  type="button"
                  class="pd-icon-btn"
                  title="Move up"
                  :disabled="isInheritedOrientView || wIdx === 0"
                  aria-label="Move widget up"
                  @click.stop="emit('move-widget', { uid: w._uid, delta: -1 })"
                >
                  ↑
                </button>
                <button
                  type="button"
                  class="pd-icon-btn"
                  title="Move down"
                  :disabled="isInheritedOrientView || wIdx === widgetsByZone[zone].length - 1"
                  aria-label="Move widget down"
                  @click.stop="emit('move-widget', { uid: w._uid, delta: 1 })"
                >
                  ↓
                </button>
                <button
                  type="button"
                  class="pd-icon-btn pd-icon-danger"
                  title="Delete widget"
                  :disabled="isInheritedOrientView"
                  aria-label="Delete widget"
                  @click.stop="emit('delete-widget', w._uid)"
                >
                  ×
                </button>
              </div>
            </div>

            <!-- Nested items for buttons cluster -->
            <div v-if="w.type === 'buttons' && w.items.length > 0" class="pd-tree-sub-list">
              <button
                v-for="(item, idx) in w.items"
                :key="idx"
                type="button"
                class="pd-tree-sub-item"
                :class="{ selected: selectedUid === w._uid && selectedSubIdx === idx }"
                @click="emit('select-widget', { uid: w._uid, subIdx: idx })"
              >
                <span class="pd-sub-left">
                  <span class="pd-swatch-dot" :style="{ background: colorSwatchHex(item.color) }" />
                  <span class="pd-sub-label">{{ item.label || `Button ${idx + 1}` }}</span>
                </span>
                <span class="pd-sub-meta">
                  {{ item.bit !== undefined ? `bit ${item.bit} (${bitShortLabel(item.bit)})` : (item.action || 'none') }}
                </span>
              </button>
            </div>

            <!-- Nested actions for bettingBar -->
            <div v-if="w.type === 'bettingBar' && w.actions && w.actions.length > 0" class="pd-tree-sub-list">
              <button
                v-for="(act, idx) in w.actions"
                :key="idx"
                type="button"
                class="pd-tree-sub-item"
                :class="{ selected: selectedUid === w._uid && selectedSubIdx === idx }"
                @click="emit('select-widget', { uid: w._uid, subIdx: idx })"
              >
                <span class="pd-sub-left">
                  <span class="pd-swatch-dot" :style="{ background: colorSwatchHex(act.color) }" />
                  <span class="pd-sub-label">{{ act.label || `Action ${idx + 1}` }}</span>
                </span>
                <span class="pd-sub-meta">
                  {{ act.bit !== undefined ? `bit ${act.bit}` : (act.action || 'action') }}
                </span>
              </button>
            </div>

            <!-- Nested options for choices -->
            <div v-if="w.type === 'choices' && w.choices.length > 0" class="pd-tree-sub-list">
              <button
                v-for="(ch, idx) in w.choices"
                :key="idx"
                type="button"
                class="pd-tree-sub-item"
                :class="{ selected: selectedUid === w._uid && selectedSubIdx === idx }"
                @click="emit('select-widget', { uid: w._uid, subIdx: idx })"
              >
                <span class="pd-sub-left">
                  <span class="pd-swatch-dot" :style="{ background: colorSwatchHex(ch.color) }" />
                  <span class="pd-sub-label">{{ ch.label || `Choice ${idx + 1}` }}</span>
                </span>
                <span class="pd-sub-meta">{{ ch.value ?? `#${idx}` }}</span>
              </button>
            </div>
          </div>
        </div>
      </div>
    </section>
  </aside>
</template>

<style scoped>
.pd-rail-left {
  border-right: 1px solid var(--pd-border);
}

.pd-zones-section {
  border-bottom: 0;
  flex: 1 1 auto;
}

.pd-inline-row {
  display: flex;
  align-items: center;
  gap: 5px;
}

.pd-mb-6 {
  margin-bottom: 6px;
}

.pd-flex-1 {
  flex: 1 1 auto;
  min-width: 0;
}

.pd-phase-err {
  margin-bottom: 6px;
  font-size: 11px;
  color: var(--pd-danger);
}

.pd-phase-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
  margin-bottom: 8px;
}

.pd-chip {
  height: 24px;
  padding: 0 8px;
  border-radius: 6px;
  border: 1px solid var(--pd-border);
  background: var(--pd-bg-soft);
  color: var(--pd-text-2);
  font-size: 11.5px;
  font-weight: 600;
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  gap: 5px;
}

.pd-chip:hover {
  border-color: var(--pd-border-strong);
  color: var(--pd-text-1);
}

.pd-chip[aria-pressed='true'] {
  border-color: var(--pd-brand);
  background: var(--pd-brand-soft);
  color: var(--pd-brand);
}

.pd-chip-tag {
  font-size: 9.5px;
  font-family: var(--pd-mono);
  opacity: 0.85;
}

.pd-phase-actions {
  display: flex;
  gap: 6px;
  margin-bottom: 8px;
}

.pd-scope-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
}

.pd-field-label-inline {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--pd-text-2);
}

.pd-dot-on {
  color: var(--pd-brand);
  margin-left: 3px;
}

.pd-override-banner {
  margin-top: 7px;
  padding: 5px 8px;
  border-radius: 6px;
  background: var(--pd-bg-soft);
  border: 1px solid var(--pd-border);
  font-size: 11px;
  color: var(--pd-text-2);
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.pd-link-btn {
  border: 0;
  background: transparent;
  color: var(--pd-brand);
  font-size: 11px;
  font-weight: 700;
  cursor: pointer;
  padding: 0;
}

.pd-link-btn:hover {
  text-decoration: underline;
}

.pd-field-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  margin-bottom: 4px;
}

.pd-inherit-pill {
  font-size: 10px;
  padding: 1px 6px;
  border-radius: 999px;
  border: 1px solid var(--pd-border);
  background: var(--pd-bg-soft);
  color: var(--pd-text-3);
  display: inline-flex;
  align-items: center;
  gap: 4px;
}

.pd-inherit-pill.overridden {
  border-color: var(--pd-brand);
  background: var(--pd-brand-soft);
  color: var(--pd-brand);
}

.pd-inherit-reset {
  border: 0;
  background: transparent;
  color: inherit;
  cursor: pointer;
  padding: 0;
  font-weight: 800;
  line-height: 1;
}

.pd-check-right {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.pd-mini-tag {
  font-size: 10px;
  color: var(--pd-brand);
  font-weight: 700;
  margin-left: 4px;
}

.pd-more-toggle {
  margin-top: 4px;
  border: 0;
  background: transparent;
  color: var(--pd-text-2);
  font-size: 11.5px;
  font-weight: 600;
  padding: 3px 0;
  cursor: pointer;
}

.pd-more-toggle:hover {
  color: var(--pd-brand);
}

.pd-advanced-box {
  margin-top: 6px;
  padding-top: 6px;
  border-top: 1px dashed var(--pd-border);
}

.pd-zone-block {
  margin-bottom: 10px;
}

.pd-zone-block:last-child {
  margin-bottom: 0;
}

.pd-zone-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 4px 2px 5px;
}

.pd-zone-name {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  font-weight: 700;
  color: var(--pd-text-1);
}

.pd-zone-badge {
  font-family: var(--pd-mono);
  font-size: 10px;
  padding: 1px 5px;
  border-radius: 4px;
  background: var(--pd-bg-soft);
  border: 1px solid var(--pd-border);
  color: var(--pd-text-2);
}

.pd-zone-add-wrap {
  position: relative;
}

.pd-add-menu {
  position: absolute;
  right: 0;
  top: calc(100% + 4px);
  z-index: 40;
  width: 214px;
  max-height: 360px;
  overflow-y: auto;
  padding: 6px;
  border-radius: 9px;
  border: 1px solid var(--pd-border-strong);
  background: var(--pd-bg-elv);
  box-shadow: 0 12px 28px rgba(0, 0, 0, 0.34);
}

.pd-add-menu-group {
  font-size: 10px;
  font-weight: 700;
  color: var(--pd-text-3);
  padding: 5px 7px 2px;
}

.pd-add-menu button {
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 5px 7px;
  border: 0;
  border-radius: 6px;
  background: transparent;
  color: var(--pd-text-1);
  font-size: 12px;
  cursor: pointer;
  text-align: left;
}

.pd-add-menu button:hover {
  background: var(--pd-brand-soft);
  color: var(--pd-brand);
}

.pd-add-hint {
  font-size: 10.5px;
  font-family: var(--pd-mono);
  color: var(--pd-text-3);
}

.pd-zone-empty {
  padding: 7px 9px;
  border-radius: 7px;
  border: 1px dashed var(--pd-border);
  color: var(--pd-text-3);
  font-size: 11.5px;
  text-align: center;
}

.pd-zone-list {
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.pd-tree-row {
  display: flex;
  align-items: stretch;
  gap: 3px;
}

.pd-tree-item {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 6px 8px;
  border-radius: 7px;
  border: 1px solid transparent;
  background: var(--pd-bg-soft);
  cursor: pointer;
  text-align: left;
  flex: 1 1 auto;
  min-width: 0;
}

.pd-tree-item:hover {
  border-color: var(--pd-border-strong);
}

.pd-tree-item.selected {
  border-color: var(--pd-brand);
  background: var(--pd-brand-soft);
}

.pd-tree-icon {
  width: 20px;
  height: 20px;
  border-radius: 5px;
  background: var(--pd-bg-alt);
  border: 1px solid var(--pd-border);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  font-size: 11px;
  flex: 0 0 auto;
  color: var(--pd-text-2);
}

.pd-tree-item.selected .pd-tree-icon {
  border-color: var(--pd-brand);
  color: var(--pd-brand);
}

.pd-tree-main {
  min-width: 0;
  flex: 1 1 auto;
  display: flex;
  flex-direction: column;
}

.pd-tree-name {
  font-size: 12px;
  font-weight: 600;
  color: var(--pd-text-1);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.pd-tree-id {
  font-family: var(--pd-mono);
  font-size: 10.5px;
  font-weight: 500;
  color: var(--pd-text-3);
  margin-left: 4px;
}

.pd-tree-sub {
  font-size: 11px;
  color: var(--pd-text-2);
  font-family: var(--pd-mono);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.pd-tree-mini-btns {
  display: flex;
  flex-direction: column;
  justify-content: center;
  gap: 2px;
  flex: 0 0 auto;
}

.pd-icon-btn {
  width: 18px;
  height: 15px;
  padding: 0;
  border: 1px solid var(--pd-border);
  border-radius: 4px;
  background: var(--pd-bg-soft);
  color: var(--pd-text-2);
  font-size: 10px;
  line-height: 1;
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.pd-icon-btn:hover:not(:disabled) {
  border-color: var(--pd-border-strong);
  color: var(--pd-text-1);
}

.pd-icon-btn:disabled {
  opacity: 0.35;
  cursor: not-allowed;
}

.pd-icon-danger:hover:not(:disabled) {
  border-color: var(--pd-danger);
  color: var(--pd-danger);
}

.pd-tree-sub-list {
  margin: 3px 0 4px 14px;
  padding-left: 8px;
  border-left: 1px solid var(--pd-border);
  display: flex;
  flex-direction: column;
  gap: 3px;
}

.pd-tree-sub-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  padding: 4px 7px;
  border-radius: 6px;
  border: 1px solid transparent;
  background: transparent;
  cursor: pointer;
  font-size: 11.5px;
  text-align: left;
  width: 100%;
  color: var(--pd-text-1);
}

.pd-tree-sub-item:hover {
  background: var(--pd-bg-soft);
}

.pd-tree-sub-item.selected {
  border-color: var(--pd-brand);
  background: var(--pd-brand-soft);
}

.pd-sub-left {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
}

.pd-sub-label {
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.pd-sub-meta {
  font-family: var(--pd-mono);
  font-size: 10.5px;
  color: var(--pd-text-2);
  flex: 0 0 auto;
}

.pd-swatch-dot {
  width: 9px;
  height: 9px;
  border-radius: 50%;
  flex: 0 0 auto;
}
</style>
