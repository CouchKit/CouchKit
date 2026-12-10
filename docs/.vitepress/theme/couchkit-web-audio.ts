// Browser Web Audio port of Sources/CouchKit/CouchAudioEngine.swift.
// Synthesizes the 7 procedural foley presets, tones, filtered noise bursts,
// the 8-bar 70 BPM Rhodes lounge jazz loop, and smoothstep music ducking.

export type FoleyVoice =
  | {
      kind: 'tone'
      freq: number
      endFreq?: number
      wave?: number
      durationMs: number
      volume: number
      decay?: number
      delayMs?: number
    }
  | {
      kind: 'noise'
      durationMs: number
      volume: number
      lowpassHz?: number
      highpassHz?: number
      swell?: number
      delayMs?: number
    }

export interface FoleyPresetInfo {
  name: string
  character: string
  recipe: string
  voices: FoleyVoice[]
  duck?: { factor: number; durationMs: number }
  jitter?: number
}

export const FOLEY_PRESETS: FoleyPresetInfo[] = [
  {
    name: 'uiTick',
    character: 'Wood/glass focus tap',
    recipe: '980→460 Hz woody pitch drop (24 ms) + 2.24→1.72 kHz glass overtone + band-passed micro-click (±1.8% jitter)',
    jitter: 0.018,
    voices: [
      { kind: 'tone', freq: 980, endFreq: 460, wave: 0, durationMs: 24, volume: 0.16, decay: 115 },
      { kind: 'tone', freq: 2240, endFreq: 1720, wave: 0, durationMs: 14, volume: 0.055, decay: 185 },
      { kind: 'noise', durationMs: 9, volume: 0.045, lowpassHz: 6200, highpassHz: 1800 },
    ],
  },
  {
    name: 'confirm',
    character: 'Warm confirm chime',
    recipe: 'C5 + C6 triangle attack → E5 at +55 ms → G5/D6/G6 glowing major-9th bloom at +95 ms',
    voices: [
      { kind: 'tone', freq: 523.25, wave: 0, durationMs: 170, volume: 0.19, decay: 10 },
      { kind: 'tone', freq: 1046.5, wave: 2, durationMs: 120, volume: 0.06, decay: 16 },
      { kind: 'noise', durationMs: 8, volume: 0.03, lowpassHz: 3200, highpassHz: 900 },
      { kind: 'tone', freq: 659.26, wave: 0, durationMs: 240, volume: 0.14, decay: 8, delayMs: 55 },
      { kind: 'tone', freq: 783.99, wave: 0, durationMs: 360, volume: 0.21, decay: 5.5, delayMs: 95 },
      { kind: 'tone', freq: 1567.98, wave: 0, durationMs: 260, volume: 0.055, decay: 9, delayMs: 95 },
      { kind: 'tone', freq: 1174.66, wave: 0, durationMs: 280, volume: 0.04, decay: 7.5, delayMs: 95 },
    ],
  },
  {
    name: 'error',
    character: 'Wooden double-knock',
    recipe: '220→168 Hz + 440→310 Hz knock followed by 172→124 Hz low knock at +118 ms with band-passed wood transients',
    voices: [
      { kind: 'tone', freq: 220, endFreq: 168, wave: 2, durationMs: 105, volume: 0.26, decay: 22 },
      { kind: 'tone', freq: 440, endFreq: 310, wave: 0, durationMs: 55, volume: 0.08, decay: 38 },
      { kind: 'noise', durationMs: 24, volume: 0.07, lowpassHz: 1100, highpassHz: 240 },
      { kind: 'tone', freq: 172, endFreq: 124, wave: 2, durationMs: 145, volume: 0.28, decay: 16, delayMs: 118 },
      { kind: 'tone', freq: 344, endFreq: 230, wave: 0, durationMs: 70, volume: 0.075, decay: 30, delayMs: 118 },
      { kind: 'noise', durationMs: 30, volume: 0.06, lowpassHz: 850, highpassHz: 180, delayMs: 118 },
    ],
  },
  {
    name: 'cardSlide',
    character: 'Linen-on-felt glide',
    recipe: 'Whisper onset + 140 ms band-passed baize noise swell (42% rise) + warm low-passed settle (±2.5% jitter)',
    jitter: 0.025,
    voices: [
      { kind: 'noise', durationMs: 18, volume: 0.065, lowpassHz: 3400, highpassHz: 1200 },
      { kind: 'tone', freq: 1100, endFreq: 560, wave: 0, durationMs: 18, volume: 0.025, decay: 130 },
      { kind: 'noise', durationMs: 140, volume: 0.12, lowpassHz: 2600, highpassHz: 650, swell: 0.42, delayMs: 10 },
      { kind: 'noise', durationMs: 44, volume: 0.055, lowpassHz: 900, highpassHz: 180, delayMs: 110 },
    ],
  },
  {
    name: 'chipClink',
    character: 'Poker chips',
    recipe: '1.0 : 1.47 : 2.13 ceramic modal partials (2420 / 3560 / 5150 Hz) + second chip settle at +48 ms (±2.2% jitter)',
    jitter: 0.022,
    voices: [
      { kind: 'tone', freq: 2420, endFreq: 2380, wave: 0, durationMs: 58, volume: 0.13, decay: 68 },
      { kind: 'tone', freq: 3560, endFreq: 3510, wave: 0, durationMs: 44, volume: 0.095, decay: 92 },
      { kind: 'tone', freq: 5150, wave: 0, durationMs: 28, volume: 0.055, decay: 135 },
      { kind: 'noise', durationMs: 6, volume: 0.085, lowpassHz: 9000, highpassHz: 4200 },
      { kind: 'tone', freq: 2610, endFreq: 2570, wave: 0, durationMs: 64, volume: 0.11, decay: 62, delayMs: 48 },
      { kind: 'tone', freq: 3840, endFreq: 3790, wave: 0, durationMs: 46, volume: 0.08, decay: 86, delayMs: 48 },
      { kind: 'tone', freq: 5540, wave: 0, durationMs: 26, volume: 0.045, decay: 130, delayMs: 48 },
      { kind: 'noise', durationMs: 6, volume: 0.065, lowpassHz: 8800, highpassHz: 4000, delayMs: 48 },
    ],
  },
  {
    name: 'buzzer',
    character: 'Game-show double-honk',
    recipe: 'Two-beat descending tritone drop (G3/C♯4 → D3/G♯3 at +125 ms) with triangle/saw body and crisp reed transient',
    voices: [
      { kind: 'tone', freq: 196.0, endFreq: 190.0, wave: 2, durationMs: 110, volume: 0.24, decay: 12.0 },
      { kind: 'tone', freq: 277.18, endFreq: 268.0, wave: 2, durationMs: 105, volume: 0.13, decay: 14.0 },
      { kind: 'tone', freq: 392.0, endFreq: 380.0, wave: 0, durationMs: 90, volume: 0.07, decay: 16.0 },
      { kind: 'noise', durationMs: 14, volume: 0.06, lowpassHz: 2000, highpassHz: 400 },
      { kind: 'tone', freq: 146.83, endFreq: 132.0, wave: 2, durationMs: 250, volume: 0.27, decay: 5.2, delayMs: 125 },
      { kind: 'tone', freq: 207.65, endFreq: 186.0, wave: 2, durationMs: 240, volume: 0.15, decay: 5.8, delayMs: 125 },
      { kind: 'tone', freq: 293.66, endFreq: 264.0, wave: 3, durationMs: 210, volume: 0.065, decay: 6.5, delayMs: 125 },
      { kind: 'noise', durationMs: 18, volume: 0.06, lowpassHz: 1700, highpassHz: 320, delayMs: 125 },
    ],
  },
  {
    name: 'fanfare',
    character: 'Victory fanfare',
    recipe: 'G4–B4–D5 pickup into a rolled Cmaj9 chord bloom + brush shimmer — auto-ducks music to 0.40× for 650 ms',
    duck: { factor: 0.4, durationMs: 650 },
    voices: [
      { kind: 'tone', freq: 392.0, wave: 0, durationMs: 120, volume: 0.16, decay: 14, delayMs: 0 },
      { kind: 'tone', freq: 783.99, wave: 2, durationMs: 90, volume: 0.05, decay: 18, delayMs: 0 },
      { kind: 'tone', freq: 493.88, wave: 0, durationMs: 120, volume: 0.16, decay: 14, delayMs: 75 },
      { kind: 'tone', freq: 587.33, wave: 0, durationMs: 140, volume: 0.17, decay: 12, delayMs: 150 },
      { kind: 'tone', freq: 130.81, wave: 0, durationMs: 720, volume: 0.22, decay: 2.2, delayMs: 240 },
      { kind: 'tone', freq: 261.63, wave: 2, durationMs: 650, volume: 0.12, decay: 2.8, delayMs: 240 },
      { kind: 'tone', freq: 329.63, wave: 0, durationMs: 640, volume: 0.13, decay: 2.6, delayMs: 245 },
      { kind: 'tone', freq: 493.88, wave: 0, durationMs: 620, volume: 0.12, decay: 2.8, delayMs: 252 },
      { kind: 'tone', freq: 587.33, wave: 0, durationMs: 600, volume: 0.13, decay: 2.8, delayMs: 260 },
      { kind: 'tone', freq: 783.99, wave: 0, durationMs: 560, volume: 0.11, decay: 3.2, delayMs: 268 },
      { kind: 'tone', freq: 1174.66, wave: 0, durationMs: 420, volume: 0.055, decay: 4.6, delayMs: 278 },
      { kind: 'noise', durationMs: 35, volume: 0.04, lowpassHz: 6500, highpassHz: 2400, swell: 0.2, delayMs: 240 },
    ],
  },
]

const PRESET_MAP: Record<string, FoleyPresetInfo> = Object.fromEntries(
  FOLEY_PRESETS.map((p) => [p.name, p])
)

function nextLcg(seed: number): number {
  return (Math.imul(seed, 1664525) + 1013904223) >>> 0
}

function lcgSignedUnit(seed: number): number {
  return (seed | 0) / 2147483647.0
}

export function renderToneInto(
  ch: Float32Array,
  offset: number,
  sampleRate: number,
  f0: number,
  f1: number,
  wave: number,
  frames: number,
  volume: number,
  decay: number
): void {
  if (frames <= 0) return
  const capacity = ch.length
  const attack = Math.max(1, Math.min(Math.floor(frames / 6), Math.floor(sampleRate * 0.006)))
  const release = Math.max(1, Math.min(Math.floor(frames / 2), Math.floor(sampleRate * 0.035)))
  let phase = 0
  const twoPi = Math.PI * 2
  const denom = Math.max(1, frames - 1)
  for (let i = 0; i < frames; i++) {
    const idx = offset + i
    if (idx >= capacity) break
    const t = i / denom
    const f = f0 + (f1 - f0) * t
    phase += (twoPi * f) / sampleRate
    if (phase > twoPi) phase -= twoPi

    let sample: number
    if (wave === 1) {
      sample = phase < Math.PI ? 0.8 : -0.8
    } else if (wave === 2) {
      const u = phase / twoPi
      sample = u < 0.5 ? 4 * u - 1 : 3 - 4 * u
    } else if (wave === 3) {
      sample = phase / Math.PI - 1
    } else {
      sample = Math.sin(phase)
    }

    let env = 1
    if (i < attack) {
      env = i / attack
    } else if (i > frames - release) {
      env = (frames - i) / release
    }
    if (decay > 0) {
      env *= Math.exp((-i / sampleRate) * decay)
    }
    ch[idx] += sample * env * volume
  }
}

export function renderNoiseInto(
  ch: Float32Array,
  offset: number,
  sampleRate: number,
  frames: number,
  volume: number,
  lowpassHz: number,
  highpassHz: number,
  swell: number,
  initialSeed: number
): void {
  if (frames <= 0) return
  const capacity = ch.length
  const dt = 1 / sampleRate
  let lpAlpha = 1
  if (lowpassHz > 20 && lowpassHz < sampleRate * 0.45) {
    const rc = 1 / (2 * Math.PI * lowpassHz)
    lpAlpha = dt / (rc + dt)
  }
  let hpAlpha: number | null = null
  if (highpassHz > 20 && highpassHz < sampleRate * 0.45) {
    const rc = 1 / (2 * Math.PI * highpassHz)
    hpAlpha = rc / (rc + dt)
  }
  const rise = Math.max(0, Math.min(0.95, swell))
  let seed = initialSeed >>> 0
  let lp = 0
  let hp = 0
  let prevLp = 0
  const nMax = Math.max(1, frames)
  for (let i = 0; i < frames; i++) {
    const idx = offset + i
    if (idx >= capacity) break
    seed = nextLcg(seed)
    const rnd = lcgSignedUnit(seed)
    lp += lpAlpha * (rnd - lp)
    let x = lp
    if (hpAlpha !== null) {
      hp = hpAlpha * (hp + lp - prevLp)
      prevLp = lp
      x = hp
    }
    const u = i / nMax
    let env: number
    if (rise > 0 && u < rise) {
      const s = Math.sin((u / rise) * Math.PI * 0.5)
      env = s * s
    } else {
      env = Math.pow(1 - (u - rise) / (1 - rise), 1.8)
    }
    ch[idx] += x * env * volume
  }
}

export function renderFoleySamples(name: string, sampleRate: number, seedBase?: number): Float32Array | null {
  const preset = PRESET_MAP[name.trim()]
  if (!preset) return null
  const frames = (ms: number) => Math.max(0, Math.floor((ms / 1000) * sampleRate))
  let total = 0
  for (const v of preset.voices) {
    const delay = frames(v.delayMs ?? 0)
    const clampMax = v.kind === 'tone' ? 2000 : 1000
    const dur = frames(Math.max(10, Math.min(clampMax, v.durationMs)))
    total = Math.max(total, delay + dur)
  }
  if (total <= 0) return null
  const ch = new Float32Array(total)
  let seed = ((seedBase ?? Math.floor(performance.now() * 1000)) ^ 0x12345678) >>> 0
  let pitchScale = 1
  if (preset.jitter && preset.jitter > 0) {
    seed = nextLcg(seed)
    const u = (seed & 0xffff) / 32767.5 - 1
    pitchScale = 1 + u * preset.jitter
  }
  for (const v of preset.voices) {
    if (v.kind === 'tone') {
      const f0 = Math.max(40, Math.min(8000, v.freq * pitchScale))
      const f1 = v.endFreq && v.endFreq > 0 ? Math.max(40, Math.min(8000, v.endFreq * pitchScale)) : f0
      renderToneInto(
        ch,
        frames(v.delayMs ?? 0),
        sampleRate,
        f0,
        f1,
        v.wave ?? 0,
        frames(Math.max(10, Math.min(2000, v.durationMs))),
        Math.max(0, Math.min(1, v.volume)),
        v.decay ?? 0
      )
    } else {
      seed = nextLcg(seed)
      renderNoiseInto(
        ch,
        frames(v.delayMs ?? 0),
        sampleRate,
        frames(Math.max(10, Math.min(1000, v.durationMs))),
        Math.max(0, Math.min(1, v.volume)),
        v.lowpassHz ?? 0,
        v.highpassHz ?? 0,
        v.swell ?? 0,
        seed
      )
    }
  }
  const denom = 1.12
  let peak = 0
  for (let i = 0; i < total; i++) {
    const s = Math.tanh(ch[i] * denom) / denom
    ch[i] = s
    const a = Math.abs(s)
    if (a > peak) peak = a
  }
  if (peak > 0.95) {
    const g = 0.95 / peak
    for (let i = 0; i < total; i++) ch[i] *= g
  }
  return ch
}

export function synthesizeChillJazzSamples(sampleRate: number): Float32Array {
  const bpm = 70
  const beatSec = 60 / bpm
  const bars = 8
  const totalSec = bars * 4 * beatSec
  const totalFrames = Math.round(totalSec * sampleRate)
  const ch = new Float32Array(totalFrames)
  const midiToHz = (m: number) => 440 * Math.pow(2, (m - 69) / 12)

  const chords = [
    [62, 65, 69, 72, 76], // Dm9
    [62, 65, 69, 71, 76], // G13
    [60, 64, 67, 71, 74], // Cmaj9
    [61, 64, 67, 70, 74], // A7b9
    [62, 65, 69, 72, 76], // Dm9
    [60, 63, 68, 70, 74], // Fm9/Bb13
    [60, 64, 67, 71, 74], // Cmaj9
    [59, 64, 67, 70, 73], // A7alt
  ]
  const bassWalk = [
    [38, 41, 45, 44],
    [43, 47, 50, 49],
    [48, 43, 45, 47],
    [45, 43, 41, 40],
    [38, 45, 43, 41],
    [43, 41, 39, 43],
    [48, 47, 45, 43],
    [45, 40, 43, 39],
  ]

  const twoPi = Math.PI * 2
  for (let bar = 0; bar < bars; bar++) {
    const voicing = chords[bar]
    const hits: [number, number, number][] = [
      [bar * 4, 3.3 * beatSec, 0.052],
      [bar * 4 + 2.66, 1.3 * beatSec, 0.028],
    ]
    for (const [beatPos, dur, amp] of hits) {
      const startSample = Math.round(beatPos * beatSec * sampleRate)
      const len = Math.round(dur * sampleRate)
      for (let nIdx = 0; nIdx < voicing.length; nIdx++) {
        const f = midiToHz(voicing[nIdx])
        const s0 = startSample + Math.floor(nIdx * 0.014 * sampleRate)
        for (let i = 0; i < len; i++) {
          const idx = (s0 + i) % totalFrames
          const t = i / sampleRate
          const attack = Math.min(1, t / 0.025)
          const decay = Math.exp(-t * 1.15)
          const trem = 0.9 + 0.1 * Math.sin(twoPi * 3.4 * t)
          const tine = 0.24 * Math.sin(twoPi * f * 2 * t) * Math.exp(-t * 5.5)
          const body = Math.sin(twoPi * f * t) + 0.14 * Math.sin(twoPi * f * 3 * t) * Math.exp(-t * 2.8)
          ch[idx] += (body + tine) * attack * decay * trem * amp
        }
      }
    }
  }

  for (let bar = 0; bar < bars; bar++) {
    for (let b = 0; b < 4; b++) {
      const f = midiToHz(bassWalk[bar][b])
      const startSample = Math.round((bar * 4 + b) * beatSec * sampleRate)
      const len = Math.round(beatSec * 0.96 * sampleRate)
      for (let i = 0; i < len; i++) {
        const idx = (startSample + i) % totalFrames
        const t = i / sampleRate
        const attack = Math.min(1, t / 0.012)
        const decay = Math.exp(-t * 2.8)
        const s = Math.sin(twoPi * f * t) + 0.32 * Math.sin(twoPi * f * 2 * t) * Math.exp(-t * 6)
        ch[idx] += s * attack * decay * 0.14
      }
    }
  }

  let seed = 0x5a179c3d >>> 0
  const swingHits: [number, number][] = [
    [0, 0.022],
    [1.0, 0.018],
    [1.67, 0.014],
    [2.0, 0.02],
    [3.0, 0.018],
    [3.67, 0.014],
  ]
  for (let bar = 0; bar < bars; bar++) {
    for (const [offset, amp] of swingHits) {
      const s0 = Math.round((bar * 4 + offset) * beatSec * sampleRate)
      const len = Math.round(0.065 * sampleRate)
      let prev = 0
      let lp = 0
      for (let i = 0; i < len; i++) {
        const idx = (s0 + i) % totalFrames
        seed = nextLcg(seed)
        const rnd = lcgSignedUnit(seed)
        const hp = rnd - prev * 0.82
        prev = rnd
        lp += 0.35 * (hp - lp)
        const env = Math.pow(1 - i / len, 2.4)
        ch[idx] += lp * env * amp
      }
    }
  }

  let warmLp = 0
  for (let i = 0; i < totalFrames; i++) {
    warmLp += 0.42 * (ch[i] - warmLp)
    ch[i] = Math.tanh(warmLp * 1.15) * 0.72
  }
  return ch
}

interface ActiveDuck {
  startFactor: number
  target: number
  attack: number
  hold: number
  release: number
  startedAtSec: number
}

export interface SynthEngineState {
  muted: boolean
  musicPlaying: boolean
  musicVolume: number
  duckFactor: number
  effectiveMusicGain: number
}

export class CouchWebAudioEngine {
  private ctx: AudioContext | null = null
  private masterGain: GainNode | null = null
  private sfxGain: GainNode | null = null
  private musicGain: GainNode | null = null
  private jazzBuffer: AudioBuffer | null = null
  private musicSource: AudioBufferSourceNode | null = null

  private muted = false
  private sfxVolume = 1.0
  private musicVolume = 0.4
  private musicPlaying = false
  private duckFactor = 1.0
  private activeDuck: ActiveDuck | null = null
  private duckTimer: ReturnType<typeof setInterval> | null = null
  private onChange?: (state: SynthEngineState) => void

  constructor(onChange?: (state: SynthEngineState) => void) {
    this.onChange = onChange
  }

  getState(): SynthEngineState {
    return {
      muted: this.muted,
      musicPlaying: this.musicPlaying,
      musicVolume: this.musicVolume,
      duckFactor: this.duckFactor,
      effectiveMusicGain: this.muted ? 0 : this.musicVolume * this.duckFactor,
    }
  }

  private emit(): void {
    this.onChange?.(this.getState())
  }

  private ensureContext(): AudioContext | null {
    if (typeof window === 'undefined') return null
    if (!this.ctx) {
      const AC = window.AudioContext || (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext
      if (!AC) return null
      this.ctx = new AC()
      this.masterGain = this.ctx.createGain()
      this.masterGain.gain.value = 0.85
      this.masterGain.connect(this.ctx.destination)

      this.sfxGain = this.ctx.createGain()
      this.sfxGain.connect(this.masterGain)

      this.musicGain = this.ctx.createGain()
      this.musicGain.connect(this.masterGain)
      this.applyGains()
    }
    if (this.ctx.state === 'suspended') {
      void this.ctx.resume()
    }
    return this.ctx
  }

  private applyGains(): void {
    if (this.sfxGain) {
      this.sfxGain.gain.value = this.muted ? 0 : this.sfxVolume
    }
    if (this.musicGain) {
      this.musicGain.gain.value = this.muted ? 0 : this.musicVolume * this.duckFactor
    }
    this.emit()
  }

  private playMonoSamples(samples: Float32Array): void {
    if (this.muted || this.sfxVolume <= 0.001) return
    const ctx = this.ensureContext()
    if (!ctx || !this.sfxGain) return
    const buf = ctx.createBuffer(1, samples.length, ctx.sampleRate)
    buf.getChannelData(0).set(samples)
    const src = ctx.createBufferSource()
    src.buffer = buf
    src.connect(this.sfxGain)
    src.start()
  }

  playFoley(name: string): Float32Array | null {
    const key = name.trim()
    const preset = PRESET_MAP[key]
    if (!preset) return null
    const ctx = this.ensureContext()
    const sr = ctx ? ctx.sampleRate : 44100
    if (preset.duck) {
      this.duckMusic(preset.duck.factor, preset.duck.durationMs)
    }
    const samples = renderFoleySamples(key, sr)
    if (samples) this.playMonoSamples(samples)
    return samples
  }

  playTone(freq = 440, durationMs = 100, wave = 0, volume = 0.25, endFreq = 0): Float32Array | null {
    const ctx = this.ensureContext()
    const sr = ctx ? ctx.sampleRate : 44100
    const f0 = Math.max(40, Math.min(8000, freq))
    const f1 = endFreq > 0 ? Math.max(40, Math.min(8000, endFreq)) : f0
    const durSec = Math.max(0.01, Math.min(2.0, durationMs / 1000))
    const n = Math.max(1, Math.floor(sr * durSec))
    const ch = new Float32Array(n)
    renderToneInto(ch, 0, sr, f0, f1, wave | 0, n, Math.max(0, Math.min(1, volume)), 0)
    this.playMonoSamples(ch)
    return ch
  }

  playNoise(durationMs = 80, volume = 0.2, cutoffHz = 0): Float32Array | null {
    const ctx = this.ensureContext()
    const sr = ctx ? ctx.sampleRate : 44100
    const durSec = Math.max(0.01, Math.min(1.0, durationMs / 1000))
    const n = Math.max(1, Math.floor(sr * durSec))
    const ch = new Float32Array(n)
    const seed = (Math.floor(performance.now() * 1000) ^ 0x12345678) >>> 0
    renderNoiseInto(ch, 0, sr, n, Math.max(0, Math.min(1, volume)), cutoffHz, 0, 0, seed)
    this.playMonoSamples(ch)
    return ch
  }

  playJazzLoop(volume?: number): void {
    const ctx = this.ensureContext()
    if (!ctx || !this.musicGain) return
    if (typeof volume === 'number' && Number.isFinite(volume)) {
      this.musicVolume = Math.max(0, Math.min(1, volume))
    }
    if (this.musicPlaying && this.musicSource) {
      this.applyGains()
      return
    }
    if (!this.jazzBuffer) {
      const samples = synthesizeChillJazzSamples(ctx.sampleRate)
      const buf = ctx.createBuffer(1, samples.length, ctx.sampleRate)
      buf.getChannelData(0).set(samples)
      this.jazzBuffer = buf
    }
    const src = ctx.createBufferSource()
    src.buffer = this.jazzBuffer
    src.loop = true
    src.connect(this.musicGain)
    src.start()
    this.musicSource = src
    this.musicPlaying = true
    this.applyGains()
  }

  stopMusic(): void {
    if (this.musicSource) {
      try {
        this.musicSource.stop()
        this.musicSource.disconnect()
      } catch (_) {}
      this.musicSource = null
    }
    this.musicPlaying = false
    this.emit()
  }

  toggleJazzLoop(): boolean {
    if (this.musicPlaying) {
      this.stopMusic()
    } else {
      this.playJazzLoop()
    }
    this.applyGains()
    return this.musicPlaying
  }

  duckMusic(factor = 0.35, durationMs = 450): void {
    const f = Number.isFinite(factor) ? Math.max(0.05, Math.min(1.0, factor)) : 0.35
    const dMs = Number.isFinite(durationMs) ? Math.max(50, Math.min(5000, durationMs)) : 450
    const d = dMs / 1000
    const nowSec = performance.now() / 1000
    let target = f
    if (this.activeDuck) {
      const elapsed = nowSec - this.activeDuck.startedAtSec
      const isReleasing = elapsed >= this.activeDuck.attack + this.activeDuck.hold
      if (!isReleasing) target = Math.min(target, this.activeDuck.target)
    }
    const attack = Math.max(0.02, Math.min(0.15, d * 0.2))
    const release = Math.max(0.03, Math.min(0.4, d * 0.35))
    const hold = Math.max(0, d - attack - release)
    this.activeDuck = {
      startFactor: this.duckFactor,
      target,
      attack,
      hold,
      release,
      startedAtSec: nowSec,
    }
    if (!this.duckTimer) {
      this.duckTimer = setInterval(() => this.tickDuck(), 10)
    }
    this.tickDuck()
  }

  private tickDuck(): void {
    const env = this.activeDuck
    if (!env) return
    const t = performance.now() / 1000 - env.startedAtSec
    const smooth = (x: number) => {
      const c = Math.max(0, Math.min(1, x))
      return c * c * (3 - 2 * c)
    }
    if (t < env.attack) {
      this.duckFactor = env.startFactor + (env.target - env.startFactor) * smooth(t / env.attack)
    } else if (t < env.attack + env.hold) {
      this.duckFactor = env.target
    } else {
      const r = t - env.attack - env.hold
      if (r < env.release) {
        this.duckFactor = env.target + (1 - env.target) * smooth(r / env.release)
      } else {
        this.duckFactor = 1
        this.activeDuck = null
        if (this.duckTimer) {
          clearInterval(this.duckTimer)
          this.duckTimer = null
        }
      }
    }
    this.applyGains()
  }

  setMuted(muted: boolean): void {
    this.muted = muted
    this.applyGains()
  }

  toggleMuted(): boolean {
    this.muted = !this.muted
    this.applyGains()
    return this.muted
  }

  stopAll(): void {
    this.stopMusic()
    this.duckFactor = 1
    this.activeDuck = null
    if (this.duckTimer) {
      clearInterval(this.duckTimer)
      this.duckTimer = null
    }
    this.applyGains()
  }

  dispose(): void {
    this.stopAll()
    if (this.ctx) {
      void this.ctx.close()
      this.ctx = null
    }
  }
}
