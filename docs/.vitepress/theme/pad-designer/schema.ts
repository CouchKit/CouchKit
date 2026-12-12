export type PadOrientation = 'auto' | 'landscape' | 'portrait'
export type PadWidgetColor = 'green' | 'gold' | 'blue' | 'red' | 'purple' | 'dark'
export type PadZone = 'left' | 'center' | 'right'
export type OrientScope = 'shared' | 'landscape' | 'portrait'
export type DevicePresetId = 'se' | 'iphone' | 'ipad'

export type PadWidgetType =
  | 'joystick'
  | 'dpad'
  | 'button'
  | 'buttons'
  | 'tilt'
  | 'buzzer'
  | 'cardTray'
  | 'bettingBar'
  | 'choices'
  | 'prompt'
  | 'text'
  | 'lobby'

export interface DesignerWidgetBase {
  _uid: string
  type: PadWidgetType
  id?: string
  zone: PadZone
  flex?: number | string
}

export interface DesignerJoystickShoulder {
  label: string
  bit: number
}

export interface DesignerJoystickWidget extends DesignerWidgetBase {
  type: 'joystick'
  axis?: 'left' | 'right'
  mode?: 'dynamic' | 'static'
  deadzone?: number
  radius?: number
  label?: string
  edgeHaptic?: boolean
  shoulder?: DesignerJoystickShoulder
}

export interface DesignerDpadWidget extends DesignerWidgetBase {
  type: 'dpad'
  mode?: '4way' | '8way'
  deadzone?: number
}

export interface DesignerButtonItem {
  id?: string
  label: string
  sublabel?: string
  color?: PadWidgetColor
  size?: 'sm' | 'md' | 'lg'
  bit?: number
  action?: string
  payload?: Record<string, unknown>
  haptic?: string | number
  amt?: boolean
  disabled?: boolean
  holdMs?: number
}

export interface DesignerButtonWidget extends DesignerWidgetBase, DesignerButtonItem {
  type: 'button'
}

export interface DesignerButtonsWidget extends DesignerWidgetBase {
  type: 'buttons'
  layout?: 'grid-2x2' | 'stack' | 'row'
  items: DesignerButtonItem[]
  disabled?: boolean
}

export interface DesignerTiltWidget extends DesignerWidgetBase {
  type: 'tilt'
  axis?: 'left' | 'right'
  maxAngle?: number
  deadzone?: number
  invert?: boolean
  recenterButton?: boolean
  label?: string
  permissionLabel?: string
  httpFallbackLabel?: string
  noDataLabel?: string
  deniedLabel?: string
}

export interface DesignerBuzzerWidget extends DesignerWidgetBase {
  type: 'buzzer'
  label?: string
  color?: PadWidgetColor
  bit?: number
  action?: string
  lockoutMs?: number
}

export interface DesignerCardObject {
  rank: string
  suit?: string
  back?: boolean
}

export type DesignerCardEntry = string | DesignerCardObject

export interface DesignerCardTrayWidget extends DesignerWidgetBase {
  type: 'cardTray'
  cards?: DesignerCardEntry[]
  peek?: boolean
  peekMode?: 'hold' | 'toggle'
  label?: string
  badge?: string
  emptyLabel?: string
}

export type DesignerBettingPreset = string | { label: string; value: number }

export interface DesignerBettingBarWidget extends DesignerWidgetBase {
  type: 'bettingBar'
  value?: number
  step?: number
  min?: number
  max?: number | null
  pot?: number
  prefix?: string
  label?: string
  disabled?: boolean
  presets?: DesignerBettingPreset[]
  actions?: DesignerButtonItem[]
}

export interface DesignerChoiceItem {
  label: string
  value?: string | number | boolean
  color?: PadWidgetColor
  id?: string
  sublabel?: string
  disabled?: boolean
}

export interface DesignerChoicesWidget extends DesignerWidgetBase {
  type: 'choices'
  prompt?: string
  choices: DesignerChoiceItem[]
  action?: string
  lockOnAnswer?: boolean
}

export interface DesignerPromptWidget extends DesignerWidgetBase {
  type: 'prompt'
  label?: string
  placeholder?: string
  submitLabel?: string
  action?: string
  color?: PadWidgetColor
  maxLength?: number
  blurOnSubmit?: boolean
}

export interface DesignerTextWidget extends DesignerWidgetBase {
  type: 'text'
  text?: string
  size?: 'sm' | 'md' | 'lg'
}

export interface DesignerLobbyWidget extends DesignerWidgetBase {
  type: 'lobby'
  title?: string
  subtitle?: string
  namePlaceholder?: string
}

export type DesignerWidget =
  | DesignerJoystickWidget
  | DesignerDpadWidget
  | DesignerButtonWidget
  | DesignerButtonsWidget
  | DesignerTiltWidget
  | DesignerBuzzerWidget
  | DesignerCardTrayWidget
  | DesignerBettingBarWidget
  | DesignerChoicesWidget
  | DesignerPromptWidget
  | DesignerTextWidget
  | DesignerLobbyWidget

export interface DesignerLayoutBody {
  widgets: DesignerWidget[]
}

export interface DesignerPhaseSpec extends DesignerLayoutBody {
  title?: string
  name?: string
  orientation?: PadOrientation
  haptics?: boolean
  gripToggle?: boolean
  className?: string
  landscape?: DesignerLayoutBody
  portrait?: DesignerLayoutBody
}

export interface DesignerSpec extends DesignerLayoutBody {
  title?: string
  name?: string
  orientation?: PadOrientation
  haptics?: boolean
  gripToggle?: boolean
  className?: string
  landscape?: DesignerLayoutBody
  portrait?: DesignerLayoutBody
  phases?: Record<string, DesignerPhaseSpec>
  initialPhase?: string
}

export type GlobalSettingKey = 'title' | 'name' | 'orientation' | 'haptics' | 'gripToggle' | 'className'

export interface ValidationIssue {
  severity: 'error' | 'warning'
  path: string
  message: string
}

export interface ParseSpecResult {
  spec: DesignerSpec | null
  issues: ValidationIssue[]
}

export interface QuickTvPatch {
  label: string
  payload: Record<string, unknown>
}

export const PAD_ZONES: readonly PadZone[] = ['left', 'center', 'right']

export const FORBIDDEN_PHASE_NAMES = new Set([
  '__proto__',
  'constructor',
  'prototype',
  'toString',
  'valueOf',
  'hasOwnProperty',
])

export function isValidPhaseName(name: string): boolean {
  return name.length > 0 && /^[A-Za-z0-9_-]+$/.test(name) && !FORBIDDEN_PHASE_NAMES.has(name)
}

export const WIDGET_TYPES: readonly PadWidgetType[] = [
  'joystick',
  'dpad',
  'button',
  'buttons',
  'tilt',
  'buzzer',
  'cardTray',
  'bettingBar',
  'choices',
  'prompt',
  'text',
  'lobby',
]

export const WIDGET_COLOR_SWATCHES: readonly { id: PadWidgetColor; label: string; hex: string }[] = [
  { id: 'green', label: 'Green', hex: '#2bb867' },
  { id: 'gold', label: 'Gold', hex: '#f0b932' },
  { id: 'blue', label: 'Blue', hex: '#3e89f0' },
  { id: 'red', label: 'Red', hex: '#ea4659' },
  { id: 'purple', label: 'Purple', hex: '#9763f0' },
  { id: 'dark', label: 'Dark', hex: '#30384b' },
]

export const SEAT_COLORS: readonly string[] = ['#f5d365', '#5ce1ff', '#6ef57a', '#ff7396']

export interface W3cBitDef {
  bit: number
  short: string
  label: string
}

export const W3C_BITS: readonly W3cBitDef[] = [
  { bit: 0, short: 'A', label: 'Primary / Jump' },
  { bit: 1, short: 'B', label: 'Back / Dash' },
  { bit: 2, short: 'X', label: 'Action' },
  { bit: 3, short: 'Y', label: 'Secondary' },
  { bit: 4, short: 'LB', label: 'Left Shoulder' },
  { bit: 5, short: 'RB', label: 'Right Shoulder' },
  { bit: 6, short: 'LT', label: 'Left Trigger / Brake' },
  { bit: 7, short: 'RT', label: 'Right Trigger / Gas' },
  { bit: 8, short: 'SEL', label: 'Select / Back' },
  { bit: 9, short: 'ST', label: 'Start / Pause' },
  { bit: 10, short: 'L3', label: 'Left Stick Click' },
  { bit: 11, short: 'R3', label: 'Right Stick Click' },
  { bit: 12, short: '▲', label: 'D-Pad Up' },
  { bit: 13, short: '▼', label: 'D-Pad Down' },
  { bit: 14, short: '◀', label: 'D-Pad Left' },
  { bit: 15, short: '▶', label: 'D-Pad Right' },
  { bit: 16, short: 'HM', label: 'Home / System' },
]

export interface DevicePreset {
  id: DevicePresetId
  shortLabel: string
  name: string
  portrait: { w: number; h: number; safariH: number }
  landscape: { w: number; h: number; safariH: number }
  isTablet: boolean
}

export const DEVICE_PRESETS: Record<DevicePresetId, DevicePreset> = {
  se: {
    id: 'se',
    shortLabel: 'SE',
    name: 'iPhone SE',
    portrait: { w: 375, h: 667, safariH: 553 },
    landscape: { w: 667, h: 375, safariH: 325 },
    isTablet: false,
  },
  iphone: {
    id: 'iphone',
    shortLabel: 'iPhone',
    name: 'iPhone',
    portrait: { w: 390, h: 844, safariH: 664 },
    landscape: { w: 844, h: 390, safariH: 340 },
    isTablet: false,
  },
  ipad: {
    id: 'ipad',
    shortLabel: 'iPad',
    name: 'iPad',
    portrait: { w: 768, h: 1024, safariH: 954 },
    landscape: { w: 1024, h: 768, safariH: 698 },
    isTablet: true,
  },
}

export interface WidgetCatalogEntry {
  type: PadWidgetType
  label: string
  hint: string
  icon: string
  group: 'Movement' | 'Buttons' | 'Cards & Betting' | 'Trivia & Text' | 'Lobby'
}

export const WIDGET_CATALOG: readonly WidgetCatalogEntry[] = [
  { type: 'joystick', label: 'Joystick', hint: 'axes 0–3', icon: '◎', group: 'Movement' },
  { type: 'dpad', label: 'D-Pad', hint: 'bits 12–15', icon: '✚', group: 'Movement' },
  { type: 'tilt', label: 'Tilt Wheel', hint: 'mx / rx', icon: '◔', group: 'Movement' },
  { type: 'button', label: 'Button', hint: 'bit / action', icon: '●', group: 'Buttons' },
  { type: 'buttons', label: 'Buttons Cluster', hint: '2x2 / row / stack', icon: '∷', group: 'Buttons' },
  { type: 'buzzer', label: 'Buzzer', hint: 'full-bleed', icon: '◉', group: 'Buttons' },
  { type: 'cardTray', label: 'Card Tray', hint: 'private peek', icon: '♠', group: 'Cards & Betting' },
  { type: 'bettingBar', label: 'Betting Bar', hint: 'stepper + actions', icon: '$', group: 'Cards & Betting' },
  { type: 'choices', label: 'Choices', hint: '2–4 answers', icon: '▤', group: 'Trivia & Text' },
  { type: 'prompt', label: 'Prompt', hint: 'text input', icon: '✎', group: 'Trivia & Text' },
  { type: 'text', label: 'Text', hint: 'status copy', icon: 'T', group: 'Trivia & Text' },
  { type: 'lobby', label: 'Lobby', hint: 'name + ready', icon: '★', group: 'Lobby' },
]

export const WIDGET_GROUPS: readonly WidgetCatalogEntry['group'][] = [
  'Movement',
  'Buttons',
  'Cards & Betting',
  'Trivia & Text',
  'Lobby',
]

let uidSeq = 1
export function nextUid(): string {
  return `w_${uidSeq++}`
}

export function widgetIcon(type: PadWidgetType): string {
  return WIDGET_CATALOG.find((c) => c.type === type)?.icon ?? '■'
}

export function colorSwatchHex(color?: PadWidgetColor): string {
  return WIDGET_COLOR_SWATCHES.find((c) => c.id === color)?.hex ?? '#30384b'
}

export function bitShortLabel(bit: number | undefined): string {
  if (typeof bit !== 'number' || !Number.isInteger(bit) || bit < 0 || bit > 16) return '?'
  return W3C_BITS[bit].short
}

export function createDefaultWidget(type: PadWidgetType, zone: PadZone): DesignerWidget {
  const _uid = nextUid()
  switch (type) {
    case 'joystick':
      return {
        _uid,
        type: 'joystick',
        zone,
        axis: zone === 'right' ? 'right' : 'left',
        mode: 'dynamic',
        deadzone: 0.12,
        edgeHaptic: true,
      }
    case 'dpad':
      return {
        _uid,
        type: 'dpad',
        zone,
        mode: '8way',
        deadzone: 0.2,
      }
    case 'tilt':
      return {
        _uid,
        type: 'tilt',
        zone,
        axis: 'left',
        maxAngle: 35,
        deadzone: 4,
        invert: false,
        recenterButton: true,
        label: 'TILT TO STEER',
      }
    case 'button':
      return {
        _uid,
        type: 'button',
        zone,
        label: 'A',
        color: 'green',
        bit: 0,
      }
    case 'buttons':
      return {
        _uid,
        type: 'buttons',
        zone,
        layout: 'grid-2x2',
        items: [
          { label: 'Y', color: 'gold', bit: 3 },
          { label: 'B', color: 'red', bit: 1 },
          { label: 'X', color: 'blue', bit: 2 },
          { label: 'A', color: 'green', bit: 0 },
        ],
      }
    case 'buzzer':
      return {
        _uid,
        type: 'buzzer',
        zone,
        label: 'BUZZ',
        color: 'red',
        action: 'buzz',
        lockoutMs: 1500,
      }
    case 'cardTray':
      return {
        _uid,
        type: 'cardTray',
        zone,
        id: 'hand',
        cards: ['AS', '10H'],
        peek: true,
        peekMode: 'hold',
        badge: 'BB',
      }
    case 'bettingBar':
      return {
        _uid,
        type: 'bettingBar',
        zone,
        id: 'bet',
        value: 40,
        step: 10,
        min: 20,
        max: 500,
        pot: 80,
        prefix: '$',
        presets: ['MIN', '½ POT', 'POT', 'ALL-IN'],
        actions: [
          { label: 'FOLD', color: 'dark', action: 'fold' },
          { label: 'CALL', color: 'blue', action: 'call' },
          { label: 'RAISE', color: 'gold', action: 'raise', holdMs: 600 },
        ],
      }
    case 'choices':
      return {
        _uid,
        type: 'choices',
        zone,
        id: 'answers',
        prompt: 'Pick the correct answer',
        action: 'answer',
        lockOnAnswer: true,
        choices: [
          { label: 'Option A', color: 'blue', value: 'A' },
          { label: 'Option B', color: 'gold', value: 'B' },
          { label: 'Option C', color: 'green', value: 'C' },
          { label: 'Option D', color: 'red', value: 'D' },
        ],
      }
    case 'prompt':
      return {
        _uid,
        type: 'prompt',
        zone,
        id: 'guess',
        label: 'Your answer',
        placeholder: 'Type here…',
        submitLabel: 'SEND',
        action: 'prompt',
        color: 'green',
        maxLength: 80,
        blurOnSubmit: true,
      }
    case 'text':
      return {
        _uid,
        type: 'text',
        zone,
        id: 'status',
        text: 'Waiting for round to start',
        size: 'md',
      }
    case 'lobby':
      return {
        _uid,
        type: 'lobby',
        zone,
        title: 'LOBBY',
        subtitle: 'Pick a name and color',
        namePlaceholder: 'Your name',
      }
  }
}

export function createDefaultSpec(): DesignerSpec {
  return {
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
        label: 'MOVE',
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
  }
}

export function createBlankSpec(): DesignerSpec {
  return {
    title: 'Custom Pad',
    orientation: 'auto',
    haptics: true,
    gripToggle: true,
    widgets: [],
  }
}

export function cloneWidget(
  w: DesignerWidget,
  opts: { preserveId?: boolean } = {}
): DesignerWidget {
  const copy = JSON.parse(JSON.stringify(w)) as DesignerWidget
  copy._uid = nextUid()
  if (copy.id && !opts.preserveId) copy.id = `${copy.id}_copy`
  return copy
}

export function cloneSpec(spec: DesignerSpec): DesignerSpec {
  const copy = JSON.parse(JSON.stringify(spec)) as DesignerSpec
  const reUid = (body?: DesignerLayoutBody) => {
    if (!body) return
    for (const w of body.widgets) w._uid = nextUid()
  }
  reUid(copy)
  reUid(copy.landscape)
  reUid(copy.portrait)
  if (copy.phases) {
    for (const key of Object.keys(copy.phases)) {
      const ph = copy.phases[key]
      reUid(ph)
      reUid(ph.landscape)
      reUid(ph.portrait)
    }
  }
  return copy
}

export function getPhaseNames(spec: DesignerSpec): string[] {
  return spec.phases ? Object.keys(spec.phases) : []
}

export function getScopeTarget(spec: DesignerSpec, activePhase: string | null): DesignerSpec | DesignerPhaseSpec {
  if (activePhase && spec.phases && Object.prototype.hasOwnProperty.call(spec.phases, activePhase)) {
    return spec.phases[activePhase]
  }
  return spec
}

export function hasOrientationOverride(
  spec: DesignerSpec,
  activePhase: string | null,
  orient: 'landscape' | 'portrait'
): boolean {
  const target = getScopeTarget(spec, activePhase)
  return target[orient] !== undefined
}

export function getActiveWidgets(
  spec: DesignerSpec,
  activePhase: string | null,
  orientScope: OrientScope
): DesignerWidget[] {
  const target = getScopeTarget(spec, activePhase)
  if (orientScope === 'landscape' && target.landscape) return target.landscape.widgets
  if (orientScope === 'portrait' && target.portrait) return target.portrait.widgets
  return target.widgets
}

export function getEffectiveGlobal<K extends GlobalSettingKey>(
  spec: DesignerSpec,
  activePhase: string | null,
  key: K
): { value: DesignerSpec[K]; inherited: boolean } {
  const baseDefaults: Record<GlobalSettingKey, unknown> = {
    title: '',
    name: '',
    orientation: 'auto',
    haptics: true,
    gripToggle: true,
    className: '',
  }
  const baseVal = spec[key] !== undefined ? spec[key] : (baseDefaults[key] as DesignerSpec[K])
  if (activePhase && spec.phases && Object.prototype.hasOwnProperty.call(spec.phases, activePhase)) {
    const ph = spec.phases[activePhase]
    if (ph[key] !== undefined) {
      return { value: ph[key] as DesignerSpec[K], inherited: false }
    }
    return { value: baseVal, inherited: true }
  }
  return { value: baseVal, inherited: false }
}

export function getEffectiveOrientationMode(spec: DesignerSpec, activePhase: string | null): PadOrientation {
  return (getEffectiveGlobal(spec, activePhase, 'orientation').value as PadOrientation) ?? 'auto'
}

export function resolveRuntimeWidgets(
  spec: DesignerSpec,
  activePhase: string | null,
  deviceOrientation: 'landscape' | 'portrait'
): DesignerWidget[] {
  const target = getScopeTarget(spec, activePhase)
  const orientMode = getEffectiveOrientationMode(spec, activePhase)
  const effectiveOrient = orientMode === 'auto' ? deviceOrientation : orientMode
  const over = target[effectiveOrient]
  return over ? over.widgets : target.widgets
}

// Computes effective runtime `data-cpu-id` per widget matching couchkit-phone.js createInstance
// ordering: an unnamed 'lobby' widget resolves to 'lobby' (its couchPatch target), not the zone fallback.
export function resolveRuntimeIdMap(widgets: readonly DesignerWidget[]): Record<string, string> {
  const map: Record<string, string> = {}
  const counts: Record<PadZone, number> = { left: 0, center: 0, right: 0 }
  for (const w of widgets) {
    const z: PadZone = w.zone === 'left' || w.zone === 'right' ? w.zone : 'center'
    const idx = counts[z]++
    const effId = w.id && w.id.trim() !== '' ? w.id.trim() : (w.type === 'lobby' ? 'lobby' : `${w.type}@${z}${idx}`)
    map[effId] = w._uid
  }
  return map
}

export function computeRuntimeId(widgets: readonly DesignerWidget[], targetUid: string): string {
  const counts: Record<PadZone, number> = { left: 0, center: 0, right: 0 }
  for (const w of widgets) {
    const z: PadZone = w.zone === 'left' || w.zone === 'right' ? w.zone : 'center'
    const idx = counts[z]++
    const effId = w.id && w.id.trim() !== '' ? w.id.trim() : (w.type === 'lobby' ? 'lobby' : `${w.type}@${z}${idx}`)
    if (w._uid === targetUid) return effId
  }
  return ''
}

export function widgetSummary(w: DesignerWidget): string {
  switch (w.type) {
    case 'joystick': {
      const parts: string[] = [w.axis ?? 'left', w.mode ?? 'dynamic']
      if (w.shoulder) parts.push(`+${w.shoulder.label}`)
      return parts.join(' · ')
    }
    case 'dpad':
      return `${w.mode ?? '4way'} · bits 12–15`
    case 'tilt':
      return `±${w.maxAngle ?? 35}° · ${w.axis ?? 'left'}`
    case 'button':
      return w.bit !== undefined
        ? `bit ${w.bit} (${bitShortLabel(w.bit)})`
        : w.action
          ? `action: ${w.action}`
          : 'unassigned'
    case 'buttons':
      return `${w.layout ?? 'grid-2x2'} · ${w.items.length} ${w.items.length === 1 ? 'item' : 'items'}`
    case 'buzzer':
      return w.bit !== undefined
        ? `bit ${w.bit} (${bitShortLabel(w.bit)})`
        : `${w.lockoutMs ? `${w.lockoutMs}ms · ` : ''}${w.action || 'buzz'}`
    case 'cardTray': {
      const n = w.cards?.length ?? 0
      return `${n} ${n === 1 ? 'card' : 'cards'}${w.peek ? ' · peek' : ''}`
    }
    case 'bettingBar': {
      const n = w.actions?.length ?? 0
      return `${w.prefix ?? ''}${w.value ?? w.min ?? 0} · ${n} ${n === 1 ? 'action' : 'actions'}`
    }
    case 'choices':
      return `${w.choices.length} ${w.choices.length === 1 ? 'choice' : 'choices'} · ${w.action || 'answer'}`
    case 'prompt':
      return `${w.submitLabel || 'SEND'} · ${w.action || 'prompt'}`
    case 'text':
      return w.text ? `"${w.text.slice(0, 22)}${w.text.length > 22 ? '…' : ''}"` : 'empty text'
    case 'lobby':
      return w.title || 'LOBBY'
  }
}

export function widgetDisplayName(w: DesignerWidget): string {
  if (w.type === 'button' && w.label) return w.label
  if (w.type === 'buzzer' && w.label) return w.label
  return w.type
}

// ---- Strict couchkit.d.ts-compliant Serialization ----

function cleanButtonItem(
  item: DesignerButtonItem,
  opts: { allowSize?: boolean; allowAmt?: boolean; defaultColor?: PadWidgetColor } = {}
): Record<string, unknown> {
  const out: Record<string, unknown> = {}
  if (item.id && item.id.trim() !== '') out.id = item.id.trim()
  out.label = typeof item.label === 'string' ? item.label : ''
  if (item.sublabel && item.sublabel !== '') out.sublabel = item.sublabel
  const defaultColor = opts.defaultColor ?? 'dark'
  if (item.color && item.color !== defaultColor) out.color = item.color
  if (opts.allowSize && item.size && item.size !== 'md') out.size = item.size
  if (typeof item.bit === 'number' && Number.isInteger(item.bit) && item.bit >= 0 && item.bit <= 16) {
    out.bit = item.bit
  } else if (item.action && item.action.trim() !== '') {
    out.action = item.action.trim()
    if (item.payload && typeof item.payload === 'object' && Object.keys(item.payload).length > 0) {
      out.payload = JSON.parse(JSON.stringify(item.payload))
    }
  }
  // Omit haptic: false due to couchkit-phone.js PM #297 bug (item.haptic || 'light')
  if (item.haptic !== undefined && item.haptic !== '' && item.haptic !== 'light') {
    out.haptic = item.haptic
  }
  if (opts.allowAmt && typeof item.amt === 'boolean') {
    out.amt = item.amt
  }
  if (item.disabled === true) out.disabled = true
  if (typeof item.holdMs === 'number' && item.holdMs > 0) out.holdMs = Math.round(item.holdMs)
  return out
}

function cleanWidget(w: DesignerWidget): Record<string, unknown> {
  const out: Record<string, unknown> = {
    type: w.type,
    zone: w.zone,
  }
  if (w.id && w.id.trim() !== '') out.id = w.id.trim()
  if (w.flex !== undefined && w.flex !== '') out.flex = w.flex

  switch (w.type) {
    case 'joystick':
      if (w.axis && w.axis !== 'left') out.axis = w.axis
      if (w.mode && w.mode !== 'dynamic') out.mode = w.mode
      if (typeof w.deadzone === 'number' && Math.abs(w.deadzone - 0.12) > 1e-6) {
        out.deadzone = clampNum(w.deadzone, 0, 0.9)
      }
      if (typeof w.radius === 'number' && w.radius > 0) out.radius = Math.round(w.radius)
      if (w.label && w.label !== '') out.label = w.label
      if (w.edgeHaptic === false) out.edgeHaptic = false
      if (w.shoulder && w.shoulder.label.trim() !== '') {
        out.shoulder = {
          label: w.shoulder.label.trim(),
          bit: clampInt(w.shoulder.bit, 0, 16),
        }
      }
      break

    case 'dpad':
      if (w.mode && w.mode !== '4way') out.mode = w.mode
      if (typeof w.deadzone === 'number' && Math.abs(w.deadzone - 0.2) > 1e-6) {
        out.deadzone = clampNum(w.deadzone, 0, 0.9)
      }
      break

    case 'button': {
      const btn = cleanButtonItem(w, { allowSize: true })
      Object.assign(out, btn)
      break
    }

    case 'buttons':
      if (w.layout && w.layout !== 'grid-2x2') out.layout = w.layout
      out.items = (w.items || []).map((item) => cleanButtonItem(item, { allowSize: false }))
      if (w.disabled === true) out.disabled = true
      break

    case 'tilt':
      if (w.axis && w.axis !== 'left') out.axis = w.axis
      if (typeof w.maxAngle === 'number' && w.maxAngle !== 35) out.maxAngle = Math.max(1, w.maxAngle)
      if (typeof w.deadzone === 'number' && w.deadzone !== 4) {
        out.deadzone = clampNum(w.deadzone, 0, Math.max(0, (w.maxAngle ?? 35) - 0.5))
      }
      if (w.invert === true) out.invert = true
      if (w.recenterButton === true) out.recenterButton = true
      if (w.label && w.label !== 'TILT TO STEER') out.label = w.label
      if (w.permissionLabel && w.permissionLabel !== 'TAP TO ENABLE TILT') out.permissionLabel = w.permissionLabel
      if (w.httpFallbackLabel && w.httpFallbackLabel !== '') out.httpFallbackLabel = w.httpFallbackLabel
      if (w.noDataLabel && w.noDataLabel !== '') out.noDataLabel = w.noDataLabel
      if (w.deniedLabel && w.deniedLabel !== '') out.deniedLabel = w.deniedLabel
      break

    case 'buzzer':
      // Strictly CouchPadBuzzerWidget fields per couchkit.d.ts:315-323 until PM #297 lands.
      if (w.label !== undefined && w.label !== 'BUZZ') out.label = w.label
      if (w.color && w.color !== 'red') out.color = w.color
      if (typeof w.bit === 'number' && Number.isInteger(w.bit) && w.bit >= 0 && w.bit <= 16) {
        out.bit = w.bit
      } else if (w.action && w.action.trim() !== '' && w.action.trim() !== 'buzz') {
        out.action = w.action.trim()
      }
      if (typeof w.lockoutMs === 'number' && w.lockoutMs > 0) out.lockoutMs = Math.round(w.lockoutMs)
      break

    case 'cardTray':
      if (w.cards && w.cards.length > 0) out.cards = w.cards.map((c) => (typeof c === 'string' ? c : { ...c }))
      if (w.peek === true) out.peek = true
      if (w.peekMode && w.peekMode !== 'hold') out.peekMode = w.peekMode
      if (w.label && w.label !== '') out.label = w.label
      if (w.badge && w.badge !== '') out.badge = w.badge
      if (w.emptyLabel && w.emptyLabel !== 'NO CARDS') out.emptyLabel = w.emptyLabel
      break

    case 'bettingBar':
      if (typeof w.value === 'number' && Number.isFinite(w.value)) out.value = w.value
      if (typeof w.step === 'number' && w.step > 0 && w.step !== 1) out.step = w.step
      if (typeof w.min === 'number' && w.min !== 0) out.min = w.min
      if (w.max === null) out.max = null
      else if (typeof w.max === 'number' && Number.isFinite(w.max)) out.max = w.max
      if (typeof w.pot === 'number' && Number.isFinite(w.pot)) out.pot = w.pot
      if (w.prefix && w.prefix !== '') out.prefix = w.prefix
      if (w.label && w.label !== '') out.label = w.label
      if (w.disabled === true) out.disabled = true
      if (w.presets && w.presets.length > 0) {
        out.presets = w.presets.map((p) => (typeof p === 'string' ? p : { label: p.label, value: p.value }))
      }
      if (w.actions && w.actions.length > 0) {
        out.actions = w.actions.map((act) => cleanButtonItem(act, { allowAmt: true }))
      }
      break

    case 'choices':
      if (w.prompt && w.prompt !== '') out.prompt = w.prompt
      out.choices = (w.choices || []).map((c) => {
        const hasExtra = Boolean(c.color || (c.value !== undefined && c.value !== '') || c.id || c.sublabel || c.disabled)
        if (!hasExtra) return c.label
        const item: Record<string, unknown> = { label: c.label }
        if (c.id && c.id.trim() !== '') item.id = c.id.trim()
        if (c.sublabel && c.sublabel !== '') item.sublabel = c.sublabel
        if (c.color) item.color = c.color
        if (c.value !== undefined && c.value !== '') item.value = c.value
        if (c.disabled === true) item.disabled = true
        return item
      })
      if (w.action && w.action.trim() !== '' && w.action.trim() !== 'answer') out.action = w.action.trim()
      if (w.lockOnAnswer === false) out.lockOnAnswer = false
      break

    case 'prompt':
      if (w.label && w.label !== '') out.label = w.label
      if (w.placeholder && w.placeholder !== 'Type here…') out.placeholder = w.placeholder
      if (w.submitLabel && w.submitLabel !== 'SEND') out.submitLabel = w.submitLabel
      if (w.action && w.action.trim() !== '' && w.action.trim() !== 'prompt') out.action = w.action.trim()
      if (w.color && w.color !== 'green') out.color = w.color
      if (typeof w.maxLength === 'number' && w.maxLength > 0 && w.maxLength !== 80) {
        out.maxLength = Math.round(w.maxLength)
      }
      if (w.blurOnSubmit === false) out.blurOnSubmit = false
      break

    case 'text':
      if (w.text !== undefined && w.text !== '') out.text = w.text
      if (w.size && w.size !== 'md') out.size = w.size
      break

    case 'lobby':
      if (w.title && w.title !== 'LOBBY') out.title = w.title
      if (w.subtitle && w.subtitle !== 'Pick a name and color') out.subtitle = w.subtitle
      if (w.namePlaceholder && w.namePlaceholder !== 'Your name') out.namePlaceholder = w.namePlaceholder
      break
  }

  return out
}

export function cleanSpec(spec: DesignerSpec): Record<string, unknown> {
  const out: Record<string, unknown> = {}

  const baseTitle = spec.title ?? ''
  const baseName = spec.name ?? ''
  const baseOrientation: PadOrientation = spec.orientation ?? 'auto'
  const baseHaptics = spec.haptics !== false
  const baseGripToggle = spec.gripToggle !== false
  const baseClassName = spec.className ?? ''

  if (baseTitle !== '') out.title = baseTitle
  if (baseName !== '') out.name = baseName
  if (baseOrientation !== 'auto') out.orientation = baseOrientation
  if (!baseHaptics) out.haptics = false
  if (!baseGripToggle) out.gripToggle = false
  if (baseClassName !== '') out.className = baseClassName

  const phaseNames = getPhaseNames(spec)
  const hasRootLayout = spec.widgets.length > 0 || spec.landscape !== undefined || spec.portrait !== undefined
  if (hasRootLayout || phaseNames.length === 0) {
    out.widgets = spec.widgets.map(cleanWidget)
  }
  if (spec.landscape !== undefined) {
    out.landscape = { widgets: spec.landscape.widgets.map(cleanWidget) }
  }
  if (spec.portrait !== undefined) {
    out.portrait = { widgets: spec.portrait.widgets.map(cleanWidget) }
  }

  if (phaseNames.length > 0 && spec.phases) {
    const phasesOut: Record<string, Record<string, unknown>> = Object.create(null)
    for (const key of phaseNames) {
      if (FORBIDDEN_PHASE_NAMES.has(key)) continue
      const ph = spec.phases[key]
      const phOut: Record<string, unknown> = {}
      // Inheritance-aware comparison: compare against base spec effective value, NOT runtime default.
      if (ph.title !== undefined && ph.title !== baseTitle) phOut.title = ph.title
      if (ph.name !== undefined && ph.name !== baseName) phOut.name = ph.name
      if (ph.orientation !== undefined && ph.orientation !== baseOrientation) phOut.orientation = ph.orientation
      if (ph.haptics !== undefined && ph.haptics !== baseHaptics) phOut.haptics = ph.haptics
      if (ph.gripToggle !== undefined && ph.gripToggle !== baseGripToggle) phOut.gripToggle = ph.gripToggle
      if (ph.className !== undefined && ph.className !== baseClassName) phOut.className = ph.className
      phOut.widgets = ph.widgets.map(cleanWidget)
      if (ph.landscape !== undefined) {
        phOut.landscape = { widgets: ph.landscape.widgets.map(cleanWidget) }
      }
      if (ph.portrait !== undefined) {
        phOut.portrait = { widgets: ph.portrait.widgets.map(cleanWidget) }
      }
      phasesOut[key] = phOut
    }
    if (spec.initialPhase && Object.prototype.hasOwnProperty.call(phasesOut, spec.initialPhase)) {
      out.initialPhase = spec.initialPhase
    }
    out.phases = phasesOut
  }

  return out
}

export function toJson(spec: DesignerSpec): string {
  return JSON.stringify(cleanSpec(spec), null, 2)
}

function escapeSingleQuoted(str: string): string {
  return `'${str
    .replace(/\\/g, '\\\\')
    .replace(/'/g, "\\'")
    .replace(/\r/g, '\\r')
    .replace(/\n/g, '\\n')
    .replace(/\t/g, '\\t')
    .replace(/\u2028/g, '\\u2028')
    .replace(/\u2029/g, '\\u2029')}'`
}

const VALID_IDENT = /^[A-Za-z_$][A-Za-z0-9_$]*$/

function isSimplePrimitive(v: unknown): boolean {
  return v === null || typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean'
}

function formatJsValue(value: unknown, level = 0): string {
  if (value === null) return 'null'
  if (typeof value === 'string') return escapeSingleQuoted(value)
  if (typeof value === 'number' || typeof value === 'boolean') return String(value)

  const pad = '  '.repeat(level)
  const innerPad = '  '.repeat(level + 1)

  if (Array.isArray(value)) {
    if (value.length === 0) return '[]'
    if (value.every(isSimplePrimitive)) {
      const inline = `[${value.map((v) => formatJsValue(v, level + 1)).join(', ')}]`
      if (inline.length <= 72) return inline
    }
    return `[\n${value.map((v) => `${innerPad}${formatJsValue(v, level + 1)}`).join(',\n')},\n${pad}]`
  }

  if (typeof value === 'object') {
    const entries = Object.entries(value as Record<string, unknown>).filter(([, v]) => v !== undefined)
    if (entries.length === 0) return '{}'
    // Compact single-line objects for small leaf records (e.g. shoulder, button item with <= 4 simple props)
    if (entries.length <= 4 && entries.every(([, v]) => isSimplePrimitive(v))) {
      const inline = `{ ${entries
        .map(([k, v]) => `${VALID_IDENT.test(k) ? k : escapeSingleQuoted(k)}: ${formatJsValue(v, level + 1)}`)
        .join(', ')} }`
      if (inline.length <= 78) return inline
    }
    return `{\n${entries
      .map(([k, v]) => `${innerPad}${VALID_IDENT.test(k) ? k : escapeSingleQuoted(k)}: ${formatJsValue(v, level + 1)}`)
      .join(',\n')},\n${pad}}`
  }

  return 'undefined'
}

interface CollectedBindings {
  leftStick: boolean
  rightStick: boolean
  bits: Map<number, string[]>
  actions: Set<string>
  hasCardTray: boolean
  hasLobby: boolean
}

function collectBindings(spec: DesignerSpec): CollectedBindings {
  const result: CollectedBindings = {
    leftStick: false,
    rightStick: false,
    bits: new Map<number, string[]>(),
    actions: new Set<string>(),
    hasCardTray: false,
    hasLobby: false,
  }

  const addBit = (bit: number, label: string) => {
    if (!Number.isInteger(bit) || bit < 0 || bit > 16) return
    const list = result.bits.get(bit) ?? []
    if (!list.includes(label)) list.push(label)
    result.bits.set(bit, list)
  }

  const scanWidgets = (widgets?: DesignerWidget[]) => {
    if (!widgets) return
    for (const w of widgets) {
      switch (w.type) {
        case 'joystick':
          if (w.axis === 'right') result.rightStick = true
          else result.leftStick = true
          if (w.shoulder) addBit(w.shoulder.bit, w.shoulder.label || 'Shoulder')
          break
        case 'tilt':
          if (w.axis === 'right') result.rightStick = true
          else result.leftStick = true
          break
        case 'dpad':
          addBit(12, 'D-Pad Up')
          addBit(13, 'D-Pad Down')
          addBit(14, 'D-Pad Left')
          addBit(15, 'D-Pad Right')
          break
        case 'button':
          if (typeof w.bit === 'number') addBit(w.bit, w.label || `Bit ${w.bit}`)
          else if (w.action) result.actions.add(w.action)
          break
        case 'buttons':
          for (const item of w.items || []) {
            if (typeof item.bit === 'number') addBit(item.bit, item.label || `Bit ${item.bit}`)
            else if (item.action) result.actions.add(item.action)
          }
          break
        case 'buzzer':
          if (typeof w.bit === 'number') addBit(w.bit, w.label || 'BUZZ')
          else result.actions.add(w.action || 'buzz')
          break
        case 'cardTray':
          result.hasCardTray = true
          if (w.peek) result.actions.add('peek')
          break
        case 'bettingBar':
          for (const act of w.actions || []) {
            if (typeof act.bit === 'number') addBit(act.bit, act.label || `Bit ${act.bit}`)
            else if (act.action) result.actions.add(act.action)
          }
          break
        case 'choices':
          result.actions.add(w.action || 'answer')
          break
        case 'prompt':
          result.actions.add(w.action || 'prompt')
          break
        case 'lobby':
          result.hasLobby = true
          break
      }
    }
  }

  scanWidgets(spec.widgets)
  scanWidgets(spec.landscape?.widgets)
  scanWidgets(spec.portrait?.widgets)
  if (spec.phases) {
    for (const ph of Object.values(spec.phases)) {
      scanWidgets(ph.widgets)
      scanWidgets(ph.landscape?.widgets)
      scanWidgets(ph.portrait?.widgets)
    }
  }

  return result
}

export function getMappedBits(spec: DesignerSpec, activePhase: string | null): Set<number> {
  const mapped = new Set<number>()
  const target = getScopeTarget(spec, activePhase)
  const addFrom = (widgets?: DesignerWidget[]) => {
    if (!widgets) return
    for (const w of widgets) {
      if (w.type === 'dpad') {
        mapped.add(12)
        mapped.add(13)
        mapped.add(14)
        mapped.add(15)
      } else if (w.type === 'joystick' && w.shoulder) {
        mapped.add(w.shoulder.bit)
      } else if (w.type === 'button' && typeof w.bit === 'number') {
        mapped.add(w.bit)
      } else if (w.type === 'buzzer' && typeof w.bit === 'number') {
        mapped.add(w.bit)
      } else if (w.type === 'buttons') {
        for (const item of w.items || []) {
          if (typeof item.bit === 'number') mapped.add(item.bit)
        }
      } else if (w.type === 'bettingBar') {
        for (const act of w.actions || []) {
          if (typeof act.bit === 'number') mapped.add(act.bit)
        }
      }
    }
  }
  addFrom(target.widgets)
  addFrom(target.landscape?.widgets)
  addFrom(target.portrait?.widgets)
  return mapped
}

export function toJsSnippet(spec: DesignerSpec, includeReader = false): string {
  const cleaned = cleanSpec(spec)
  const layoutCall = `CouchKit.setPadLayout(${formatJsValue(cleaned, 0)});`
  if (!includeReader) return layoutCall

  const bindings = collectBindings(spec)
  const lines: string[] = [layoutCall]

  const sortedBits = Array.from(bindings.bits.entries()).sort((a, b) => a[0] - b[0])
  if (bindings.leftStick || bindings.rightStick || sortedBits.length > 0) {
    lines.push('')
    lines.push('// Read sticks and buttons each frame inside requestAnimationFrame')
    lines.push('function readPads(): void {')
    lines.push('  for (const gp of navigator.getGamepads()) {')
    lines.push('    if (!gp) continue;')
    if (bindings.leftStick) {
      lines.push('    const moveX = gp.axes[0] ?? 0;')
      lines.push('    const moveY = gp.axes[1] ?? 0;')
    }
    if (bindings.rightStick) {
      lines.push('    const aimX = gp.axes[2] ?? 0;')
      lines.push('    const aimY = gp.axes[3] ?? 0;')
    }
    for (const [bit, labels] of sortedBits) {
      const safeVar = `btn${bit}`
      const comment = `${W3C_BITS[bit]?.short ?? bit}: ${labels.join(' / ')}`
      lines.push(`    const ${safeVar} = gp.buttons[${bit}]?.pressed ?? false; // ${comment}`)
    }
    lines.push('  }')
    lines.push('}')
  }

  if (bindings.actions.size > 0) {
    const actionsList = Array.from(bindings.actions)
    lines.push('')
    lines.push('// Handle phone action messages on the TV')
    lines.push('CouchKit.onPadMessage((slot, msg, _raw, occupant) => {')
    lines.push('  const data = msg as Record<string, unknown>;')
    lines.push('  switch (data.a) {')
    for (const act of actionsList) {
      lines.push(`    case ${escapeSingleQuoted(act)}:`)
      lines.push('      // Handle action for player slot (reply privately with { occupant })')
      lines.push('      break;')
    }
    lines.push('  }')
    lines.push('});')
  }

  if (bindings.hasCardTray) {
    lines.push('')
    lines.push('// Private hands: always guard sendToPad with { occupant }')
    lines.push('// const occ = CouchKit.padOccupant(slot);')
    lines.push("// if (occ) CouchKit.sendToPad(slot, { couchPatch: { hand: { cards: ['AS', 'KH'] } } }, { occupant: occ });")
  }

  if (bindings.hasLobby) {
    lines.push('')
    lines.push('// Companion lobby API: wire with CouchKit.createLobby({ ... })')
  }

  return lines.join('\n')
}

// ---- Bidirectional JSON Import & Schema Validation ----

const VALID_COLORS = new Set<string>(WIDGET_COLOR_SWATCHES.map((c) => c.id))
const VALID_ZONES = new Set<string>(PAD_ZONES)
const VALID_WIDGET_TYPES = new Set<string>(WIDGET_TYPES)

function asRecord(v: unknown): Record<string, unknown> | null {
  return v && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, unknown>) : null
}

function asArray(v: unknown): unknown[] {
  if (v === undefined || v === null) return []
  return Array.isArray(v) ? v : [v]
}

function clampNum(n: number, min: number, max: number): number {
  if (!Number.isFinite(n)) return min
  return Math.min(max, Math.max(min, n))
}

function clampInt(n: number, min: number, max: number): number {
  return Math.round(clampNum(n, min, max))
}

function parseButtonItem(
  raw: unknown,
  path: string,
  issues: ValidationIssue[]
): DesignerButtonItem {
  const rec = asRecord(raw) ?? {}
  const item: DesignerButtonItem = {
    label: rec.label != null ? String(rec.label) : '',
  }
  if (rec.id != null && String(rec.id).trim() !== '') item.id = String(rec.id).trim()
  if (rec.sublabel != null && String(rec.sublabel) !== '') item.sublabel = String(rec.sublabel)
  if (typeof rec.color === 'string' && VALID_COLORS.has(rec.color)) {
    item.color = rec.color as PadWidgetColor
  }
  if (rec.size === 'sm' || rec.size === 'md' || rec.size === 'lg') item.size = rec.size
  if (rec.bit !== undefined) {
    const b = Number(rec.bit)
    if (!Number.isInteger(b) || b < 0 || b > 16) {
      issues.push({ severity: 'error', path: `${path}.bit`, message: `Button bit ${String(rec.bit)} must be an integer 0–16.` })
    } else {
      item.bit = b
    }
  }
  if (typeof rec.action === 'string' && rec.action.trim() !== '') {
    item.action = rec.action.trim()
  }
  if (item.bit !== undefined && item.action) {
    issues.push({
      severity: 'warning',
      path,
      message: 'Both bit and action are set; CouchKit runtime prioritizes bit and ignores action.',
    })
  }
  if (asRecord(rec.payload)) {
    item.payload = asRecord(rec.payload) as Record<string, unknown>
  }
  if (rec.haptic === false) {
    issues.push({
      severity: 'warning',
      path: `${path}.haptic`,
      message: 'Per-button haptic: false is currently ignored by couchkit-phone.js; use spec-level haptics: false instead.',
    })
  } else if (typeof rec.haptic === 'string' || typeof rec.haptic === 'number') {
    item.haptic = rec.haptic
  }
  if (typeof rec.amt === 'boolean') item.amt = rec.amt
  if (typeof rec.disabled === 'boolean') item.disabled = rec.disabled
  if (typeof rec.holdMs === 'number' && Number.isFinite(rec.holdMs) && rec.holdMs >= 0) {
    item.holdMs = Math.round(rec.holdMs)
  }
  return item
}

function parseWidget(
  raw: unknown,
  fallbackZone: PadZone,
  path: string,
  issues: ValidationIssue[]
): DesignerWidget | null {
  const rec = asRecord(raw)
  if (!rec) {
    issues.push({ severity: 'error', path, message: 'Widget entry must be an object.' })
    return null
  }
  const typeStr = typeof rec.type === 'string' ? rec.type : ''
  if (!VALID_WIDGET_TYPES.has(typeStr)) {
    issues.push({
      severity: 'error',
      path: `${path}.type`,
      message: `Unknown widget type "${typeStr || '(missing)'}".`,
    })
    return null
  }

  const type = typeStr as PadWidgetType
  const zone: PadZone = typeof rec.zone === 'string' && VALID_ZONES.has(rec.zone)
    ? (rec.zone as PadZone)
    : fallbackZone
  const base: DesignerWidgetBase = {
    _uid: nextUid(),
    type,
    zone,
  }
  if (rec.id != null && String(rec.id).trim() !== '') base.id = String(rec.id).trim()
  if (typeof rec.flex === 'number' || typeof rec.flex === 'string') base.flex = rec.flex

  switch (type) {
    case 'joystick': {
      const w: DesignerJoystickWidget = {
        ...base,
        type: 'joystick',
        axis: rec.axis === 'right' ? 'right' : 'left',
        mode: rec.mode === 'static' ? 'static' : 'dynamic',
        deadzone: typeof rec.deadzone === 'number' ? rec.deadzone : 0.12,
        edgeHaptic: rec.edgeHaptic !== false,
      }
      if (typeof rec.radius === 'number' && Number.isFinite(rec.radius)) w.radius = rec.radius
      if (typeof rec.label === 'string') w.label = rec.label
      const sh = asRecord(rec.shoulder)
      if (sh) {
        const bit = Number(sh.bit)
        if (!Number.isInteger(bit) || bit < 0 || bit > 16) {
          issues.push({ severity: 'error', path: `${path}.shoulder.bit`, message: `Shoulder bit ${String(sh.bit)} must be 0–16.` })
        }
        const extraShoulderKeys = Object.keys(sh).filter((k) => k !== 'label' && k !== 'bit')
        if (extraShoulderKeys.length > 0) {
          issues.push({
            severity: 'warning',
            path: `${path}.shoulder`,
            message: `Dropped unsupported shoulder keys (${extraShoulderKeys.join(', ')}) to match couchkit.d.ts.`,
          })
        }
        w.shoulder = {
          label: sh.label != null ? String(sh.label) : 'LB',
          bit: Number.isInteger(bit) ? clampInt(bit, 0, 16) : 4,
        }
      }
      return w
    }

    case 'dpad': {
      const is8 = rec.mode === '8way' || rec.ways === 8 || rec.diagonals === true
      return {
        ...base,
        type: 'dpad',
        mode: is8 ? '8way' : '4way',
        deadzone: typeof rec.deadzone === 'number' ? rec.deadzone : 0.2,
      }
    }

    case 'button': {
      const item = parseButtonItem(rec, path, issues)
      return {
        ...base,
        ...item,
        type: 'button',
      }
    }

    case 'buttons': {
      const rawItems = Array.isArray(rec.items)
        ? rec.items
        : Array.isArray(rec.buttons)
          ? rec.buttons
          : []
      const layout = rec.layout === 'stack' || rec.layout === 'row' ? rec.layout : 'grid-2x2'
      return {
        ...base,
        type: 'buttons',
        layout,
        items: rawItems.map((it, idx) => parseButtonItem(it, `${path}.items[${idx}]`, issues)),
        disabled: rec.disabled === true ? true : undefined,
      }
    }

    case 'tilt': {
      const w: DesignerTiltWidget = {
        ...base,
        type: 'tilt',
        axis: rec.axis === 'right' ? 'right' : 'left',
        maxAngle: typeof rec.maxAngle === 'number' ? rec.maxAngle : 35,
        deadzone: typeof rec.deadzone === 'number' ? rec.deadzone : 4,
        invert: rec.invert === true,
        recenterButton: rec.recenterButton === true,
      }
      if (typeof rec.label === 'string') w.label = rec.label
      if (typeof rec.permissionLabel === 'string') w.permissionLabel = rec.permissionLabel
      if (typeof rec.httpFallbackLabel === 'string') w.httpFallbackLabel = rec.httpFallbackLabel
      if (typeof rec.noDataLabel === 'string') w.noDataLabel = rec.noDataLabel
      if (typeof rec.deniedLabel === 'string') w.deniedLabel = rec.deniedLabel
      return w
    }

    case 'buzzer': {
      const w: DesignerBuzzerWidget = {
        ...base,
        type: 'buzzer',
        label: rec.label != null ? String(rec.label) : 'BUZZ',
        color: typeof rec.color === 'string' && VALID_COLORS.has(rec.color) ? (rec.color as PadWidgetColor) : 'red',
      }
      if (rec.bit !== undefined) {
        const b = Number(rec.bit)
        if (!Number.isInteger(b) || b < 0 || b > 16) {
          issues.push({ severity: 'error', path: `${path}.bit`, message: `Buzzer bit ${String(rec.bit)} must be 0–16.` })
        } else {
          w.bit = b
        }
      }
      if (typeof rec.action === 'string' && rec.action.trim() !== '') {
        w.action = rec.action.trim()
      }
      if (w.bit !== undefined && w.action) {
        issues.push({
          severity: 'warning',
          path,
          message: 'Both bit and action are set on buzzer; runtime prioritizes bit.',
        })
      }
      if (typeof rec.lockoutMs === 'number' && Number.isFinite(rec.lockoutMs) && rec.lockoutMs >= 0) {
        w.lockoutMs = Math.round(rec.lockoutMs)
      }
      const allowedBuzzer = new Set(['type', 'id', 'zone', 'flex', 'label', 'color', 'bit', 'action', 'lockoutMs'])
      const droppedBuzzer = Object.keys(rec).filter((k) => !allowedBuzzer.has(k))
      if (droppedBuzzer.length > 0) {
        issues.push({
          severity: 'warning',
          path,
          message: `Dropped buzzer keys (${droppedBuzzer.join(', ')}) not declared in couchkit.d.ts.`,
        })
      }
      return w
    }

    case 'cardTray': {
      const cards: DesignerCardEntry[] = []
      if (Array.isArray(rec.cards)) {
        for (const c of rec.cards) {
          if (typeof c === 'string') cards.push(c)
          else if (asRecord(c) && typeof (c as Record<string, unknown>).rank === 'string') {
            const cr = c as Record<string, unknown>
            const entry: DesignerCardObject = { rank: String(cr.rank) }
            if (typeof cr.suit === 'string') entry.suit = cr.suit
            if (typeof cr.back === 'boolean') entry.back = cr.back
            cards.push(entry)
          }
        }
      }
      const w: DesignerCardTrayWidget = {
        ...base,
        type: 'cardTray',
        cards,
        peek: rec.peek === true,
        peekMode: rec.peekMode === 'toggle' ? 'toggle' : 'hold',
      }
      if (typeof rec.label === 'string') w.label = rec.label
      if (typeof rec.badge === 'string') w.badge = rec.badge
      if (typeof rec.emptyLabel === 'string') w.emptyLabel = rec.emptyLabel
      return w
    }

    case 'bettingBar': {
      const presets: DesignerBettingPreset[] = []
      if (Array.isArray(rec.presets)) {
        for (const p of rec.presets) {
          if (typeof p === 'string') presets.push(p)
          else if (asRecord(p) && typeof p.label === 'string' && typeof p.value === 'number') {
            presets.push({ label: p.label, value: p.value })
          }
        }
      }
      const actions = Array.isArray(rec.actions)
        ? rec.actions.map((a, idx) => parseButtonItem(a, `${path}.actions[${idx}]`, issues))
        : []
      const w: DesignerBettingBarWidget = {
        ...base,
        type: 'bettingBar',
        presets,
        actions,
      }
      if (typeof rec.value === 'number') w.value = rec.value
      if (typeof rec.step === 'number') w.step = rec.step
      if (typeof rec.min === 'number') w.min = rec.min
      if (rec.max === null || typeof rec.max === 'number') w.max = rec.max as number | null
      if (typeof rec.pot === 'number') w.pot = rec.pot
      if (typeof rec.prefix === 'string') w.prefix = rec.prefix
      if (typeof rec.label === 'string') w.label = rec.label
      if (typeof rec.disabled === 'boolean') w.disabled = rec.disabled
      return w
    }

    case 'choices': {
      const choices: DesignerChoiceItem[] = []
      if (Array.isArray(rec.choices)) {
        for (const c of rec.choices) {
          if (typeof c === 'string') {
            choices.push({ label: c })
          } else if (asRecord(c)) {
            const item: DesignerChoiceItem = {
              label: c.label != null ? String(c.label) : '',
            }
            if (typeof c.color === 'string' && VALID_COLORS.has(c.color)) item.color = c.color as PadWidgetColor
            if (typeof c.value === 'string' || typeof c.value === 'number' || typeof c.value === 'boolean') {
              item.value = c.value
            } else if (c.value !== undefined && c.value !== null) {
              item.value = String(c.value)
            }
            if (typeof c.id === 'string' && c.id.trim() !== '') item.id = c.id.trim()
            if (typeof c.sublabel === 'string' && c.sublabel !== '') item.sublabel = c.sublabel
            if (c.disabled === true) item.disabled = true
            choices.push(item)
          }
        }
      }
      const w: DesignerChoicesWidget = {
        ...base,
        type: 'choices',
        choices,
        action: typeof rec.action === 'string' && rec.action.trim() !== '' ? rec.action.trim() : 'answer',
        lockOnAnswer: rec.lockOnAnswer !== false,
      }
      if (typeof rec.prompt === 'string') w.prompt = rec.prompt
      return w
    }

    case 'prompt': {
      const w: DesignerPromptWidget = {
        ...base,
        type: 'prompt',
        action: typeof rec.action === 'string' && rec.action.trim() !== '' ? rec.action.trim() : 'prompt',
        color: typeof rec.color === 'string' && VALID_COLORS.has(rec.color) ? (rec.color as PadWidgetColor) : 'green',
        blurOnSubmit: rec.blurOnSubmit !== false,
      }
      if (typeof rec.label === 'string') w.label = rec.label
      if (typeof rec.placeholder === 'string') w.placeholder = rec.placeholder
      if (typeof rec.submitLabel === 'string') w.submitLabel = rec.submitLabel
      if (typeof rec.maxLength === 'number') w.maxLength = Math.round(rec.maxLength)
      return w
    }

    case 'text': {
      return {
        ...base,
        type: 'text',
        text: typeof rec.text === 'string' ? rec.text : '',
        size: rec.size === 'sm' || rec.size === 'lg' ? rec.size : 'md',
      }
    }

    case 'lobby': {
      return {
        ...base,
        type: 'lobby',
        title: typeof rec.title === 'string' ? rec.title : 'LOBBY',
        subtitle: typeof rec.subtitle === 'string' ? rec.subtitle : 'Pick a name and color',
        namePlaceholder: typeof rec.namePlaceholder === 'string' ? rec.namePlaceholder : 'Your name',
      }
    }
  }
}

function normalizeBody(
  rec: Record<string, unknown>,
  baseRec: Record<string, unknown> | null,
  path: string,
  issues: ValidationIssue[]
): DesignerLayoutBody {
  // Mirror couchkit-phone.js resolveZones ordering: left/center/right shorthands first, then widgets[].
  const widgets: DesignerWidget[] = []

  for (const z of PAD_ZONES) {
    const src = Object.prototype.hasOwnProperty.call(rec, z)
      ? rec[z]
      : baseRec && Object.prototype.hasOwnProperty.call(baseRec, z)
        ? baseRec[z]
        : undefined
    const arr = asArray(src)
    arr.forEach((raw, idx) => {
      const parsed = parseWidget(raw, z, `${path}.${z}[${idx}]`, issues)
      if (parsed) {
        parsed.zone = z
        widgets.push(parsed)
      }
    })
  }

  const looseSrc = Object.prototype.hasOwnProperty.call(rec, 'widgets')
    ? rec.widgets
    : baseRec && Object.prototype.hasOwnProperty.call(baseRec, 'widgets')
      ? baseRec.widgets
      : undefined
  const looseArr = asArray(looseSrc)
  looseArr.forEach((raw, idx) => {
    const parsed = parseWidget(raw, 'center', `${path}.widgets[${idx}]`, issues)
    if (parsed) widgets.push(parsed)
  })

  return { widgets }
}

function validateBody(widgets: readonly DesignerWidget[], path: string, issues: ValidationIssue[]): void {
  const seenIds = new Set<string>()
  const seenBits = new Map<number, string>()

  const checkBit = (bit: number | undefined, where: string, ownerLabel: string) => {
    if (bit === undefined) return
    if (!Number.isInteger(bit) || bit < 0 || bit > 16) {
      issues.push({ severity: 'error', path: where, message: `Bit ${bit} is out of W3C range 0–16.` })
      return
    }
    const prev = seenBits.get(bit)
    if (prev) {
      issues.push({
        severity: 'warning',
        path: where,
        message: `Bit ${bit} (${bitShortLabel(bit)}) is already assigned to ${prev}; runtime ORs duplicate bits.`,
      })
    } else {
      seenBits.set(bit, ownerLabel)
    }
  }

  widgets.forEach((w, idx) => {
    const wPath = `${path}.widgets[${idx}]`
    if (w.id && w.id.trim() !== '') {
      const id = w.id.trim()
      if (seenIds.has(id)) {
        issues.push({ severity: 'warning', path: `${wPath}.id`, message: `Duplicate widget id "${id}".` })
      } else {
        seenIds.add(id)
      }
    }

    switch (w.type) {
      case 'joystick':
        if (typeof w.deadzone === 'number' && (w.deadzone < 0 || w.deadzone > 0.9)) {
          issues.push({ severity: 'warning', path: `${wPath}.deadzone`, message: 'Joystick deadzone is clamped to 0–0.9 at runtime.' })
        }
        if (w.shoulder) checkBit(w.shoulder.bit, `${wPath}.shoulder.bit`, `joystick shoulder "${w.shoulder.label}"`)
        break
      case 'dpad':
        if (typeof w.deadzone === 'number' && (w.deadzone < 0 || w.deadzone > 0.9)) {
          issues.push({ severity: 'warning', path: `${wPath}.deadzone`, message: 'D-pad deadzone is clamped to 0–0.9 at runtime.' })
        }
        for (const b of [12, 13, 14, 15]) checkBit(b, wPath, 'dpad')
        break
      case 'tilt': {
        const maxAngle = w.maxAngle ?? 35
        const dz = w.deadzone ?? 4
        if (maxAngle < 1) {
          issues.push({ severity: 'error', path: `${wPath}.maxAngle`, message: 'Tilt maxAngle must be at least 1 degree.' })
        }
        if (dz >= maxAngle - 0.5) {
          issues.push({ severity: 'warning', path: `${wPath}.deadzone`, message: 'Tilt deadzone must stay below maxAngle - 0.5°.' })
        }
        break
      }
      case 'button':
        if (w.bit !== undefined && w.action) {
          issues.push({ severity: 'warning', path: wPath, message: 'Button has both bit and action; runtime prioritizes bit.' })
        }
        checkBit(w.bit, `${wPath}.bit`, `button "${w.label || 'unnamed'}"`)
        break
      case 'buttons':
        if (!w.items || w.items.length === 0) {
          issues.push({ severity: 'warning', path: `${wPath}.items`, message: 'Buttons cluster has no items.' })
        }
        for (let i = 0; i < (w.items || []).length; i++) {
          const it = w.items[i]
          if (it.bit !== undefined && it.action) {
            issues.push({ severity: 'warning', path: `${wPath}.items[${i}]`, message: `"${it.label}" sets both bit and action; bit wins.` })
          }
          checkBit(it.bit, `${wPath}.items[${i}].bit`, `button "${it.label || `#${i + 1}`}"`)
        }
        break
      case 'buzzer':
        if (w.bit !== undefined && w.action) {
          issues.push({ severity: 'warning', path: wPath, message: 'Buzzer has both bit and action; runtime prioritizes bit.' })
        }
        checkBit(w.bit, `${wPath}.bit`, `buzzer "${w.label || 'BUZZ'}"`)
        break
      case 'choices':
        if (!w.choices || w.choices.length === 0) {
          issues.push({ severity: 'warning', path: `${wPath}.choices`, message: 'Choices widget has no options.' })
        } else if (w.choices.length > 4) {
          issues.push({ severity: 'warning', path: `${wPath}.choices`, message: 'CouchKit renders at most 4 choices; extras are sliced off.' })
        }
        break
      case 'bettingBar':
        if (typeof w.step === 'number' && w.step <= 0) {
          issues.push({ severity: 'error', path: `${wPath}.step`, message: 'Betting step must be greater than 0.' })
        }
        if (typeof w.min === 'number' && typeof w.max === 'number' && w.min > w.max) {
          issues.push({ severity: 'warning', path: `${wPath}.min`, message: 'Betting min exceeds max.' })
        }
        for (let i = 0; i < (w.actions || []).length; i++) {
          const act = w.actions![i]
          checkBit(act.bit, `${wPath}.actions[${i}].bit`, `betting action "${act.label || `#${i + 1}`}"`)
        }
        break
    }
  })
}

export function validateSpec(spec: DesignerSpec): ValidationIssue[] {
  const issues: ValidationIssue[] = []
  validateBody(spec.widgets, 'base', issues)
  if (spec.landscape) validateBody(spec.landscape.widgets, 'base.landscape', issues)
  if (spec.portrait) validateBody(spec.portrait.widgets, 'base.portrait', issues)

  const phaseNames = getPhaseNames(spec)
  if (spec.initialPhase && (!spec.phases || !Object.prototype.hasOwnProperty.call(spec.phases, spec.initialPhase))) {
    issues.push({
      severity: 'error',
      path: 'initialPhase',
      message: `initialPhase "${spec.initialPhase}" does not match any key in phases.`,
    })
  }
  if (spec.phases) {
    for (const key of phaseNames) {
      const ph = spec.phases[key]
      validateBody(ph.widgets, `phases.${key}`, issues)
      if (ph.landscape) validateBody(ph.landscape.widgets, `phases.${key}.landscape`, issues)
      if (ph.portrait) validateBody(ph.portrait.widgets, `phases.${key}.portrait`, issues)
    }
  }
  return issues
}

export function parseSpecJson(raw: string): ParseSpecResult {
  const issues: ValidationIssue[] = []
  let parsed: unknown
  try {
    parsed = JSON.parse(raw)
  } catch (err) {
    return {
      spec: null,
      issues: [{ severity: 'error', path: 'json', message: err instanceof Error ? err.message : 'Invalid JSON.' }],
    }
  }

  const root = asRecord(parsed)
  if (!root) {
    return {
      spec: null,
      issues: [{ severity: 'error', path: 'root', message: 'Pad layout spec must be a JSON object.' }],
    }
  }

  const body = normalizeBody(root, null, 'root', issues)
  const spec: DesignerSpec = {
    widgets: body.widgets,
  }

  if (typeof root.title === 'string') spec.title = root.title
  if (typeof root.name === 'string') spec.name = root.name
  if (root.orientation === 'auto' || root.orientation === 'landscape' || root.orientation === 'portrait') {
    spec.orientation = root.orientation
  } else {
    spec.orientation = 'auto'
  }
  spec.haptics = root.haptics !== false
  spec.gripToggle = root.gripToggle !== false
  if (typeof root.className === 'string' && root.className !== '') spec.className = root.className

  const landRec = asRecord(root.landscape)
  if (landRec) spec.landscape = normalizeBody(landRec, root, 'landscape', issues)
  const portRec = asRecord(root.portrait)
  if (portRec) spec.portrait = normalizeBody(portRec, root, 'portrait', issues)

  const phasesRec = asRecord(root.phases)
  if (phasesRec) {
    const phases: Record<string, DesignerPhaseSpec> = Object.create(null)
    for (const [key, val] of Object.entries(phasesRec)) {
      if (FORBIDDEN_PHASE_NAMES.has(key)) {
        issues.push({ severity: 'error', path: `phases.${key}`, message: `Phase name "${key}" is reserved and cannot be used.` })
        continue
      }
      const phRec = asRecord(val)
      if (!phRec) {
        issues.push({ severity: 'error', path: `phases.${key}`, message: 'Phase value must be an object.' })
        continue
      }
      const phBody = normalizeBody(phRec, null, `phases.${key}`, issues)
      const ph: DesignerPhaseSpec = { widgets: phBody.widgets }
      if (typeof phRec.title === 'string') ph.title = phRec.title
      if (typeof phRec.name === 'string') ph.name = phRec.name
      if (phRec.orientation === 'auto' || phRec.orientation === 'landscape' || phRec.orientation === 'portrait') {
        ph.orientation = phRec.orientation
      }
      if (typeof phRec.haptics === 'boolean') ph.haptics = phRec.haptics
      if (typeof phRec.gripToggle === 'boolean') ph.gripToggle = phRec.gripToggle
      if (typeof phRec.className === 'string') ph.className = phRec.className
      const phLand = asRecord(phRec.landscape)
      if (phLand) ph.landscape = normalizeBody(phLand, phRec, `phases.${key}.landscape`, issues)
      const phPort = asRecord(phRec.portrait)
      if (phPort) ph.portrait = normalizeBody(phPort, phRec, `phases.${key}.portrait`, issues)
      phases[key] = ph
    }
    if (Object.keys(phases).length > 0) {
      spec.phases = phases
    }
  }

  if (typeof root.initialPhase === 'string' && root.initialPhase !== '') {
    spec.initialPhase = root.initialPhase
  }

  issues.push(...validateSpec(spec))
  const hasError = issues.some((i) => i.severity === 'error')
  return { spec: hasError ? null : spec, issues }
}

// ---- URL Hash Share State ----

export const SHARE_HASH_PREFIX = 'pad='

const BASE64URL_RE = /^[A-Za-z0-9_-]+$/

function bytesToBase64Url(bytes: Uint8Array): string {
  let binary = ''
  for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i])
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

function base64UrlToBytes(encoded: string): Uint8Array {
  const normalized = encoded.replace(/-/g, '+').replace(/_/g, '/')
  const padded = normalized + '='.repeat((4 - (normalized.length % 4)) % 4)
  const binary = atob(padded)
  const bytes = new Uint8Array(binary.length)
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i)
  return bytes
}

// Encodes the canonical (cleaned) spec into a URL-safe `#pad=...` hash so a layout
// can be shared as a link. Uses the same cleanSpec serialization as JSON export, so a
// decoded hash round-trips to a byte-identical export.
export function encodeSpecToHash(spec: DesignerSpec): string {
  const json = JSON.stringify(cleanSpec(spec))
  const bytes = new TextEncoder().encode(json)
  return SHARE_HASH_PREFIX + bytesToBase64Url(bytes)
}

// Decodes a `#pad=...` hash (with or without the leading `#`) back into a spec via the
// same parser used for JSON import. Returns validation issues instead of throwing.
export function decodeSpecFromHash(rawHash: string): ParseSpecResult {
  const hash = rawHash.startsWith('#') ? rawHash.slice(1) : rawHash
  if (!hash.startsWith(SHARE_HASH_PREFIX)) {
    return {
      spec: null,
      issues: [{ severity: 'error', path: 'hash', message: 'Hash is not a CouchKit pad share link.' }],
    }
  }
  const encoded = hash.slice(SHARE_HASH_PREFIX.length)
  if (encoded === '' || !BASE64URL_RE.test(encoded)) {
    return {
      spec: null,
      issues: [{ severity: 'error', path: 'hash', message: 'Share link is corrupted and could not be decoded.' }],
    }
  }
  let json: string
  try {
    json = new TextDecoder().decode(base64UrlToBytes(encoded))
  } catch {
    return {
      spec: null,
      issues: [{ severity: 'error', path: 'hash', message: 'Share link is corrupted and could not be decoded.' }],
    }
  }
  return parseSpecJson(json)
}

// ---- Context-Aware Simulate TV Quick Patches ----

export function buildQuickTvPatches(
  spec: DesignerSpec,
  activePhase: string | null,
  deviceOrientation: 'landscape' | 'portrait'
): QuickTvPatch[] {
  const patches: QuickTvPatch[] = []
  const phaseNames = getPhaseNames(spec)
  for (const ph of phaseNames) {
    patches.push({
      label: `Phase → ${ph}`,
      payload: { couchLayout: ph },
    })
  }

  const widgets = resolveRuntimeWidgets(spec, activePhase, deviceOrientation)
  const counts: Record<PadZone, number> = { left: 0, center: 0, right: 0 }

  for (const w of widgets) {
    const z: PadZone = w.zone === 'left' || w.zone === 'right' ? w.zone : 'center'
    const idx = counts[z]++
    const effId = w.id && w.id.trim() !== '' ? w.id.trim() : `${w.type}@${z}${idx}`

    if (w.type === 'buzzer') {
      patches.push({ label: 'Lock Buzzer 2s', payload: { couchPatch: { [effId]: { lockout: 2000 } } } })
      patches.push({ label: 'Unlock Buzzer', payload: { couchPatch: { [effId]: { unlock: true } } } })
    } else if (w.type === 'cardTray') {
      patches.push({
        label: 'Deal K♠ Q♦',
        payload: { couchPatch: { [effId]: { cards: ['KS', 'QD'], badge: 'DEALER' } } },
      })
      patches.push({
        label: 'Reveal Cards',
        payload: { couchPatch: { [effId]: { peek: false } } },
      })
    } else if (w.type === 'bettingBar') {
      patches.push({
        label: 'Pot → 240',
        payload: { couchPatch: { [effId]: { pot: 240, value: 120 } } },
      })
    } else if (w.type === 'choices') {
      patches.push({ label: 'Reset Choices', payload: { couchPatch: { [effId]: { reset: true } } } })
    } else if (w.type === 'text') {
      patches.push({
        label: 'Update Text',
        payload: { couchPatch: { [effId]: { text: 'Round 2: get ready!' } } },
      })
    } else if (w.type === 'lobby') {
      patches.push({
        label: 'Host Ready (2/2)',
        payload: { couchPatch: { [effId]: { isHost: true, canStart: true, humanCount: 2, readyCount: 2 } } },
      })
    }
  }

  patches.push({
    label: 'Title → ROUND 2',
    payload: { couchPatch: { title: 'ROUND 2' } },
  })

  return patches.slice(0, 6)
}
