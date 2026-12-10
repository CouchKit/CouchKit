<script setup lang="ts">
import { ref, computed, onMounted, onUnmounted } from 'vue'
import {
  CouchWebAudioEngine,
  FOLEY_PRESETS,
  renderFoleySamples,
  type FoleyPresetInfo,
  type SynthEngineState,
} from './couchkit-web-audio'

const props = withDefaults(
  defineProps<{
    compact?: boolean
  }>(),
  {
    compact: false,
  }
)

const state = ref<SynthEngineState>({
  muted: false,
  musicPlaying: false,
  musicVolume: 0.4,
  duckFactor: 1,
  effectiveMusicGain: 0.4,
})

const selectedPreset = ref<FoleyPresetInfo>(FOLEY_PRESETS[1]) // confirm
const activePad = ref<string>('')
const lastCall = ref<string>("CouchKit.playFoley('confirm')")
const statusAnnouncement = ref<string>('')
const waveCanvas = ref<HTMLCanvasElement | null>(null)

let engine: CouchWebAudioEngine | null = null
let padTimer: ReturnType<typeof setTimeout> | null = null

function drawWaveform(samples: Float32Array | null): void {
  const canvas = waveCanvas.value
  if (!canvas) return
  const ctx = canvas.getContext('2d')
  if (!ctx) return
  const w = canvas.width
  const h = canvas.height
  ctx.clearRect(0, 0, w, h)

  // Center baseline
  ctx.strokeStyle = 'rgba(124, 240, 200, 0.16)'
  ctx.lineWidth = 1
  ctx.beginPath()
  ctx.moveTo(0, h / 2)
  ctx.lineTo(w, h / 2)
  ctx.stroke()

  if (!samples || samples.length === 0) return

  const grad = ctx.createLinearGradient(0, 0, w, 0)
  grad.addColorStop(0, '#7cf0c8')
  grad.addColorStop(0.65, '#5cb8ff')
  grad.addColorStop(1, 'rgba(92, 184, 255, 0.35)')

  ctx.strokeStyle = grad
  ctx.lineWidth = 1.6
  ctx.beginPath()
  const step = Math.max(1, Math.floor(samples.length / w))
  for (let x = 0; x < w; x++) {
    const start = x * step
    let min = 0
    let max = 0
    for (let j = 0; j < step && start + j < samples.length; j++) {
      const v = samples[start + j]
      if (v < min) min = v
      if (v > max) max = v
    }
    const y1 = (1 - max * 0.88) * (h / 2)
    const y2 = (1 - min * 0.88) * (h / 2)
    ctx.moveTo(x + 0.5, y1)
    ctx.lineTo(x + 0.5, Math.max(y1 + 1.2, y2))
  }
  ctx.stroke()
}

function ensureEngine(): CouchWebAudioEngine {
  if (!engine) {
    engine = new CouchWebAudioEngine((next) => {
      state.value = next
    })
  }
  return engine
}

function triggerFoley(preset: FoleyPresetInfo): void {
  const eng = ensureEngine()
  selectedPreset.value = preset
  activePad.value = preset.name
  lastCall.value = `CouchKit.playFoley('${preset.name}')`
  const samples = state.value.muted
    ? renderFoleySamples(preset.name, 44100)
    : eng.playFoley(preset.name)
  if (state.value.muted && preset.duck) {
    eng.duckMusic(preset.duck.factor, preset.duck.durationMs)
  }
  drawWaveform(samples)
  statusAnnouncement.value = preset.duck
    ? `Triggered ${preset.name} and ducked music bus by ${preset.duck.factor}x`
    : `Triggered ${preset.name}: ${preset.character}`
  if (padTimer) clearTimeout(padTimer)
  padTimer = setTimeout(() => {
    if (activePad.value === preset.name) activePad.value = ''
  }, 260)
}

function toggleJazz(): void {
  const eng = ensureEngine()
  const playing = eng.toggleJazzLoop()
  lastCall.value = playing ? "CouchKit.playMusic('jazz', 0.4)" : 'CouchKit.stopMusic()'
  statusAnnouncement.value = playing ? 'Started 70 BPM lounge jazz loop' : 'Stopped lounge jazz loop'
}

function triggerDuck(): void {
  const eng = ensureEngine()
  if (!state.value.musicPlaying && !state.value.muted) {
    eng.playJazzLoop(0.4)
  }
  eng.duckMusic(0.28, 750)
  lastCall.value = 'CouchKit.duckMusic(0.28, 750)'
  statusAnnouncement.value = 'Ducked music bus by 0.28x over 750 milliseconds'
}

function toggleMute(): void {
  const eng = ensureEngine()
  const muted = eng.toggleMuted()
  statusAnnouncement.value = muted ? 'Audio muted' : 'Audio unmuted'
}

const effectiveGainPercent = computed(() =>
  state.value.musicPlaying && !state.value.muted ? Math.round(state.value.effectiveMusicGain * 100) : 0
)
const meterFillPercent = computed(() =>
  state.value.musicPlaying && !state.value.muted
    ? Math.round((state.value.effectiveMusicGain / Math.max(0.01, state.value.musicVolume)) * 100)
    : 0
)
const meterStatusLabel = computed(() => {
  if (state.value.muted) return 'MUTED (0%)'
  if (!state.value.musicPlaying) return 'STOPPED (0%)'
  return `${effectiveGainPercent.value}%`
})
const duckMultiplierLabel = computed(() => `${state.value.duckFactor.toFixed(2)}×`)
const isDucking = computed(() => state.value.musicPlaying && state.value.duckFactor < 0.98)

onMounted(() => {
  const preview = renderFoleySamples(selectedPreset.value.name, 44100, 42)
  drawWaveform(preview)
})

onUnmounted(() => {
  if (padTimer) clearTimeout(padTimer)
  engine?.dispose()
  engine = null
})
</script>

<template>
  <section class="ck-sb" :class="{ compact: props.compact }" aria-label="Interactive procedural audio and foley soundboard">
    <div class="ck-sb-top">
      <div class="ck-sb-title-row">
        <span class="ck-sb-badge">
          <span class="ck-sb-dot" :class="{ live: state.musicPlaying && !state.muted }" aria-hidden="true"></span>
          {{ props.compact ? 'SOUNDBOARD' : 'SYNTH & FOLEY AUDITION' }}
        </span>
        <span v-if="props.compact" class="ck-sb-prov">Every sound is generated on the fly — no audio files</span>
        <span v-else class="ck-sb-prov">Web Audio port of <code>CouchAudioEngine</code> DSP · zero audio files</span>
      </div>

      <div class="ck-sb-actions">
        <button
          type="button"
          class="ck-sb-ctrl jazz"
          :class="{ on: state.musicPlaying && !state.muted }"
          :aria-pressed="state.musicPlaying && !state.muted"
          @click="toggleJazz"
        >
          <span aria-hidden="true">{{ state.musicPlaying ? '⏸' : '▶' }}</span>
          <span>{{ props.compact ? 'Lounge music' : '70 BPM Jazz Loop' }}</span>
        </button>

        <button
          type="button"
          class="ck-sb-ctrl duck"
          :class="{ active: isDucking }"
          @click="triggerDuck"
          title="Starts lounge music if stopped and smoothly dips the volume"
        >
          <span aria-hidden="true">↘</span>
          <span>{{ props.compact ? 'Dip the music' : 'Duck Music' }}</span>
        </button>

        <button
          type="button"
          class="ck-sb-ctrl mute"
          :class="{ muted: state.muted }"
          :aria-pressed="state.muted"
          :aria-label="state.muted ? 'Unmute soundboard' : 'Mute soundboard'"
          @click="toggleMute"
        >
          <span aria-hidden="true">{{ state.muted ? '🔇' : '🔊' }}</span> {{ state.muted ? 'Muted' : 'Sound' }}
        </button>
      </div>
    </div>

    <div class="ck-sb-pads" role="group" aria-label="CouchKit.playFoley presets">
      <button
        v-for="p in FOLEY_PRESETS"
        :key="p.name"
        type="button"
        class="ck-sb-pad"
        :class="{
          selected: selectedPreset.name === p.name,
          hit: activePad === p.name,
          stinger: !!p.duck,
        }"
        @click="triggerFoley(p)"
      >
        <div class="ck-sb-pad-head">
          <code>'{{ p.name }}'</code>
          <span v-if="p.duck" class="ck-sb-duck-tag">{{ props.compact ? 'DIPS MUSIC' : `AUTO-DUCK ${p.duck.factor}×` }}</span>
        </div>
        <div class="ck-sb-pad-desc">{{ p.character }}</div>
      </button>
    </div>

    <div class="ck-sb-telemetry">
      <div class="ck-sb-scope">
        <canvas ref="waveCanvas" width="240" height="36" aria-hidden="true"></canvas>
        <code class="ck-sb-call">{{ lastCall }}</code>
      </div>

      <div class="ck-sb-meter" :class="{ ducking: isDucking, idle: !state.musicPlaying && !state.muted }">
        <div class="ck-sb-meter-labels">
          <span v-if="props.compact">Music volume</span>
          <span v-else>Effective Music Gain (0.40 base · {{ duckMultiplierLabel }} duck)</span>
          <strong>{{ meterStatusLabel }}</strong>
        </div>
        <div class="ck-sb-meter-track" aria-hidden="true">
          <div
            class="ck-sb-meter-fill"
            :style="{ width: `${meterFillPercent}%` }"
          ></div>
        </div>
      </div>
    </div>

    <div v-if="!props.compact" class="ck-sb-recipe">
      <strong><code>{{ selectedPreset.name }}</code> recipe:</strong>
      <span>{{ selectedPreset.recipe }}</span>
    </div>

    <span class="ck-sr-only" aria-live="polite">{{ statusAnnouncement }}</span>
  </section>
</template>

<style scoped>
.ck-sb {
  margin: 18px 0 24px;
  padding: 16px 18px;
  border-radius: 14px;
  border: 1px solid var(--vp-c-divider);
  background: linear-gradient(180deg, var(--vp-c-bg-soft) 0%, var(--vp-c-bg-elv) 100%);
  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.08);
}

.dark .ck-sb {
  background: linear-gradient(180deg, #111827 0%, #0b111d 100%);
  border-color: rgba(124, 240, 200, 0.2);
  box-shadow: 0 16px 36px rgba(0, 0, 0, 0.32);
}

.ck-sb-top {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 10px 14px;
  margin-bottom: 14px;
}

.ck-sb-title-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px 12px;
}

.ck-sb-badge {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 11px;
  font-weight: 800;
  letter-spacing: 0.08em;
  padding: 4px 10px;
  border-radius: 999px;
  color: #047857;
  background: rgba(16, 185, 129, 0.14);
  border: 1px solid rgba(16, 185, 129, 0.3);
}

.dark .ck-sb-badge {
  color: #7cf0c8;
  background: rgba(124, 240, 200, 0.1);
  border-color: rgba(124, 240, 200, 0.28);
}

.ck-sb-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: currentColor;
  opacity: 0.55;
}

.ck-sb-dot.live {
  opacity: 1;
  box-shadow: 0 0 8px currentColor;
}

.ck-sb-prov {
  font-size: 12px;
  color: var(--vp-c-text-2);
}

.ck-sb-prov code {
  font-size: 11.5px;
}

.ck-sb-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 7px;
}

.ck-sb-ctrl {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 6px 11px;
  border-radius: 8px;
  border: 1px solid var(--vp-c-divider);
  background: var(--vp-c-bg);
  color: var(--vp-c-text-1);
  font-size: 12px;
  font-weight: 650;
  cursor: pointer;
  transition: border-color 0.15s, background 0.15s, transform 0.08s;
}

.ck-sb-ctrl:hover {
  border-color: var(--vp-c-brand-1);
}

.ck-sb-ctrl:active {
  transform: translateY(1px);
}

.ck-sb-ctrl:focus-visible,
.ck-sb-pad:focus-visible {
  outline: 2px solid var(--vp-c-brand-1);
  outline-offset: 2px;
}

.ck-sb-ctrl.jazz.on {
  border-color: #10b981;
  background: rgba(16, 185, 129, 0.14);
  color: #047857;
}

.dark .ck-sb-ctrl.jazz.on {
  border-color: #7cf0c8;
  background: rgba(124, 240, 200, 0.15);
  color: #7cf0c8;
}

.ck-sb-ctrl.duck.active {
  border-color: #d97706;
  background: rgba(245, 158, 11, 0.16);
  color: #92400e;
}

.dark .ck-sb-ctrl.duck.active {
  color: #fbbf24;
}

.ck-sb-ctrl.mute.muted {
  opacity: 0.72;
}

.ck-sb-pads {
  display: grid;
  grid-template-columns: repeat(7, minmax(0, 1fr));
  gap: 8px;
}

@media (max-width: 960px) {
  .ck-sb-pads {
    grid-template-columns: repeat(4, minmax(0, 1fr));
  }
}

@media (max-width: 560px) {
  .ck-sb-pads {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

.ck-sb-pad {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  justify-content: space-between;
  gap: 6px;
  padding: 10px 10px 9px;
  border-radius: 10px;
  border: 1px solid var(--vp-c-divider);
  background: var(--vp-c-bg);
  color: var(--vp-c-text-1);
  text-align: left;
  cursor: pointer;
  transition: border-color 0.14s, transform 0.08s, box-shadow 0.14s, background 0.14s;
}

.dark .ck-sb-pad {
  background: rgba(17, 24, 39, 0.85);
}

.ck-sb-pad:hover {
  border-color: var(--vp-c-brand-1);
}

.ck-sb-pad.selected {
  border-color: rgba(16, 185, 129, 0.55);
}

.dark .ck-sb-pad.selected {
  border-color: rgba(124, 240, 200, 0.55);
}

.ck-sb-pad.hit {
  transform: scale(0.97);
  border-color: #10b981;
  box-shadow: 0 0 0 3px rgba(124, 240, 200, 0.22);
}

.ck-sb-pad-head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 4px;
  width: 100%;
}

.ck-sb-pad-head code {
  font-size: 12px;
  font-weight: 700;
  color: var(--vp-c-brand-1);
  background: transparent;
  padding: 0;
}

.ck-sb-duck-tag {
  font-size: 11px;
  font-weight: 800;
  letter-spacing: 0.04em;
  padding: 1px 5px;
  border-radius: 4px;
  color: #92400e;
  background: rgba(245, 158, 11, 0.18);
}

.dark .ck-sb-duck-tag {
  color: #fbbf24;
  background: rgba(251, 191, 36, 0.15);
}

.ck-sb-pad-desc {
  font-size: 12px;
  line-height: 1.35;
  color: var(--vp-c-text-2);
}

.ck-sb-telemetry {
  display: grid;
  grid-template-columns: 1.35fr 1fr;
  gap: 12px;
  align-items: center;
  margin-top: 12px;
  padding-top: 11px;
  border-top: 1px solid var(--vp-c-divider);
}

@media (max-width: 680px) {
  .ck-sb-telemetry {
    grid-template-columns: 1fr;
  }
}

.ck-sb-scope {
  display: flex;
  align-items: center;
  gap: 10px;
  min-width: 0;
}

.ck-sb-scope canvas {
  width: 132px;
  height: 30px;
  flex-shrink: 0;
  border-radius: 6px;
  background: rgba(6, 10, 20, 0.88);
  border: 1px solid rgba(124, 240, 200, 0.18);
}

.ck-sb-call {
  font-size: 12px;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

@media (max-width: 680px) {
  .ck-sb-call {
    white-space: normal;
    overflow-wrap: anywhere;
  }
}

.ck-sb-meter {
  display: flex;
  flex-direction: column;
  gap: 5px;
}

.ck-sb-meter-labels {
  display: flex;
  justify-content: space-between;
  font-size: 12px;
  color: var(--vp-c-text-2);
}

.ck-sb-meter-labels strong {
  font-variant-numeric: tabular-nums;
  color: var(--vp-c-text-1);
}

.ck-sb-meter.ducking .ck-sb-meter-labels strong {
  color: #92400e;
}

.dark .ck-sb-meter.ducking .ck-sb-meter-labels strong {
  color: #fbbf24;
}

.ck-sb-meter-track {
  height: 7px;
  border-radius: 999px;
  background: rgba(148, 163, 184, 0.22);
  overflow: hidden;
}

.ck-sb-meter-fill {
  height: 100%;
  border-radius: 999px;
  background: linear-gradient(90deg, #10b981, #38bdf8);
  transition: width 0.05s linear, background 0.15s;
}

.dark .ck-sb-meter-fill {
  background: linear-gradient(90deg, #7cf0c8, #5cb8ff);
}

.ck-sb-meter.ducking .ck-sb-meter-fill {
  background: linear-gradient(90deg, #f59e0b, #fbbf24);
}

.ck-sb-recipe {
  margin-top: 10px;
  font-size: 12px;
  line-height: 1.45;
  color: var(--vp-c-text-2);
}

.ck-sb-recipe strong {
  color: var(--vp-c-text-1);
  margin-right: 6px;
}

.ck-sr-only {
  position: absolute;
  width: 1px;
  height: 1px;
  padding: 0;
  margin: -1px;
  overflow: hidden;
  clip: rect(0, 0, 0, 0);
  white-space: nowrap;
  border: 0;
}

@media (prefers-reduced-motion: reduce) {
  .ck-sb-ctrl,
  .ck-sb-pad,
  .ck-sb-meter-fill {
    transition: none !important;
  }
  .ck-sb-ctrl:active,
  .ck-sb-pad.hit {
    transform: none !important;
  }
}
</style>
