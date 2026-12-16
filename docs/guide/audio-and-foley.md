# Audio & Foley

`CouchAudioEngine` is an `AVAudioEngine` graph with separate **SFX** and **Music** channels — a serial player node for queued tones/noise/foley, a pre-allocated 12-voice polyphonic player pool for `playSound`, a looping **Music** player node, and a lock-free mixed-voice source node — all mixed into the main mixer (output volume 0.85). Everything runs on tvOS and macOS. Tones, noise, and foley are synthesized at call time, so a game can ship with no audio files.

| Bus | Default volume | Carries |
|---|---|---|
| SFX | `1.0` | `playTone`, `playNoise`, `playSound`, `playFoley`, mixed voices with `bus: 'sfx'` |
| Music | `0.4` | `playMusic` (looping) and mixed voices with `bus: 'music'`, both scaled by `duckMusic` |

The engine renders mono at 44.1 kHz by default (`CouchAudioEngine(sampleRate:)`). On tvOS, it sets the `AVAudioSession` category to `.ambient` with `.mixWithOthers` and starts lazily on the first sound.

## Setup

On tvOS, `CouchAudioEngine` conforms to `CouchAudioBridge`, so you pass it straight to the host:

```swift
CouchGameViewController(config: cfg, audioBridge: CouchAudioEngine())
```

The bridge installs the `__CK_AUDIO_*`, `__CK_PLAY_FOLEY`, and `__CK_DUCK_MUSIC` bindings that back the JS API. The host calls `pauseForBackground()` when the app resigns active and `resumeFromBackground()` when it returns. `couchkit-preview` uses the same engine on macOS.

To use your own engine, conform to `CouchAudioBridge` (`install(into:)`, `pauseForBackground()`, `resumeFromBackground()`) and bind the same globals. When no bridge is installed, every `CouchKit.play*` call is a silent no-op.

## Synthesized SFX

```js
CouchKit.playTone(880, 60, 2, 0.2);          // 880 Hz triangle blip, 60 ms
CouchKit.playTone(220, 400, 3, 0.25, 55);    // sawtooth sweep down to 55 Hz
CouchKit.playNoise(120, 0.3, 900);           // low-passed thud
CouchKit.playNoise(30, 0.15);                // unfiltered tick
```

| Call | Parameters (JS defaults) | Native clamps |
|---|---|---|
| `playTone(freq, durationMs, wave, volume, endFreq)` | `440`, `100`, `0`, `0.25`, `0` | freq/endFreq 40–8000 Hz · 10–2000 ms · volume 0–1 · `endFreq ≤ 0` holds pitch |
| `playNoise(durationMs, volume, cutoffHz)` | `80`, `0.2`, `0` | 10–1000 ms · volume 0–1 · `cutoffHz ≤ 0` disables the 1-pole low-pass |
| `playTone(…, opts)` / `playNoise(…, opts)` | see [Mixed voices](#mixed-voices-and-the-audio-clock) | same clamps; `at` ≤ now + 2 s |

`wave` selects the oscillator: `0` sine, `1` square, `2` triangle, `3` sawtooth.

Without options, tones and noise **queue**: each one starts when the previous one ends, so a loop of `playTone` calls plays an arpeggio, and a silent tone (`volume` 0) inserts a gap. Existing games rely on this.

## Mixed voices and the audio clock

Pass an options object as the last argument and the sound becomes a **mixed voice**. Mixed voices overlap each other and anything else that is playing, and can start on an exact sample frame:

```js
const t = CouchKit.audioTime();                       // seconds the voice bus has rendered, or -1
for (const [i, f] of [262, 330, 392].entries()) {
  CouchKit.playTone(f, 1500, 0, 0.06, 0, { at: t + 0.1 + i * 0.03, decay: 2.6 }); // a strummed chord
}
CouchKit.playTone(98, 2000, 2, 0.03, 0, { bus: 'music', attack: 600, release: 900 }); // pad swell
CouchKit.playNoise(900, 0.02, 9500, { at: t + 0.2, attack: 260 });                   // shimmer swell
```

| Option | Default | Meaning |
|---|---|---|
| `at` | `0` | Absolute start on the `audioTime()` clock, in seconds. `0` or a time already past plays on the next render. Capped at 2 s ahead. |
| `attack` | `6` | Linear attack, ms (minimum 0.5). For noise, the attack becomes a swell. |
| `release` | `35` | Linear fade at the end of the voice, ms (minimum 1, tones only). |
| `decay` | `0` | Exponential decay per second, 0–200 (tones only). About `9` falls 80 dB over one second, which suits a plucked string. |
| `bus` | `'sfx'` | `'music'` follows `setMusicVolume` and `duckMusic`, so procedural music respects the user's music level. |

Every option is sanitized: NaN, infinities and negatives fall back to the default, and finite values are clamped (`attack` and `release` to 2000 ms) before any conversion. A voice with `volume ≤ 0` is skipped before any synthesis. When `attack + release` is longer than the voice, both scale down together, so the envelope never steps and always ends at exactly zero.

### Clock, epoch and cancelling

| Call | Returns / does |
|---|---|
| `CouchKit.audioTime()` | Seconds of audio the voice mixer has rendered, or `-1` on hosts without audio (such as `couchkit-harness`). Advances only while the engine runs, in steps of one hardware buffer (about 10–25 ms), and never goes back. |
| `CouchKit.audioEpoch()` | A counter that increases on background pause, on resume, and on every engine (re)start, including route-change recovery. In the browser it also increases when audio first becomes usable after the unlock gesture. It is `0` without audio. |
| `CouchKit.cancelVoices(bus?)` | Fades out over about 30 ms and drops every pending and sounding mixed voice, or only those on `'music'` or `'sfx'`. Voices whose start time has not arrived are dropped silently. Legacy queued tones, samples, foley and `playMusic` are unaffected. |

When the app goes to the background, both hosts drop every pending and sounding mixed voice and bump the epoch. When it comes back, they bump it again. Natively, any engine restart after the first start also drops every voice admitted before it, including voices still on their way to the audio thread. Nothing scheduled against the old clock plays late. The one exception is the voice whose call itself triggered the restart: it still plays, provided it reserved a slot. A sequencer should keep the last epoch it saw, and when `audioEpoch()` changes it should drop its schedule and re-anchor its next step to `audioTime()` plus a small lead.

A music sequencer schedules about 100 ms ahead: each frame it plays every step due before `audioTime() + lookahead`, with `at` set to the step's time. Smooth the clock before using it for visuals.

### Limits and overload

A mixed voice must reserve one of 64 slots, and the slots are shared by voices still on their way to the audio thread, waiting to start, and already playing. Separately, at most 128 calls can be crossing from the JS thread to the audio queue. When either limit is reached, the **newest** voice is dropped, so notes that are already playing are never cut. If every slot is held while the engine is stopped, the dropped voice still restarts the engine. The restart flushes the stale voices, and the audio thread returns their slots on its next callback, so later voices play. Once a voice reaches the audio thread, only the audio thread returns its slot; a reservation that never gets that far (for example, because its bus went silent first) is returned by the caller. The browser player applies the same 64-voice limit. It admits mixed voices only while the page is visible, a gesture has unlocked audio, the `AudioContext` is running, and its latest `resume()` or `suspend()` request has settled. Pointer down, pointer up, touch end and key down all count as gestures. Every gesture retries `resume()`, even if an earlier one is still pending, and every request's completion re-checks that state. If `playMusic` was called before audio could start, the music begins as soon as audio is ready. Raising the music volume from 0 restarts the loop immediately, unless `stopMusic` was called.

For mixed voices, `wave` accepts only the exact integers 0–3; anything else, including 2.5, plays a sine. Mixed noise ramps in over about 1.5 ms, so even a default burst never clicks on its first sample. Legacy percussion is unchanged.

### How it works natively

`CouchAudioEngine` synthesizes mixed voices on the render thread, inside one `AVAudioSourceNode`, from small value-type parameter sets. The render thread takes **no locks** and allocates nothing:

- Producers push parameters into a preallocated single-producer/single-consumer ring with atomic head and tail. Several producer threads are serialized among themselves by an ordinary lock that the render thread never touches.
- The clock, the bus gains, a cancel generation per bus, a flush generation and the released-slot counters are C11 `_Atomic(int64_t)` fields of an opaque struct. It is created, accessed and freed in the small C target `CouchAtomics`. Producers and the render thread each have their own released-slot counter: render publishes its counter with a plain store, and the admission check adds the two.
- The node's render block is built in Objective-C and calls a C function pointer with the mixer as a raw pointer. The block owns one reference to the mixer and gives it up when the block itself is freed, so an `AVAudioEngine` that outlives `CouchAudioEngine` never renders into freed memory. A render call itself makes no Swift runtime calls and touches no reference counts. In the arm64 Release build, the callback only calls the atomics (single `ldapr`/`stlr` instructions), `bzero`, `tanhf`, `sin` and `pow`.
- A voice is stamped with the cancel and flush generations when it is admitted on the JS thread. `cancelVoices` and the background flush only advance a generation, and render discards voices whose generation is stale. Voices already playing that were cancelled fade out over 30 ms instead.
- **Cancelling boundary.** At the start of each callback, render first reads the ring head and then the generations. A voice pushed before a cancel's increment is either visible to that callback with an older generation, which drops it, or is first seen later, after the new generation. A pending voice is checked again before its first sample, so a cancel that lands before a voice starts keeps it silent. A voice admitted after the cancel returns always plays. So nothing admitted before a cancel or a pause sounds afterwards, even if it was still in flight.

A soft knee above 0.8 keeps the mixed bus within full scale. The browser player (`web-play.html`) uses WebAudio's `currentTime`, with one buffer source and gain node per voice. Only mixed voices pass through its soft clip: a `WaveShaper` with the same knee, bounded to ±1, with no oversampling and no look-ahead. Even 64 aligned full-volume voices stay within full scale.

## Foley presets

`CouchKit.playFoley(name)` renders a layered preset into one buffer, applies `tanh(x * 1.12) / 1.12` soft saturation, and peak-limits above `0.95`. Unknown names are ignored. The list is also exposed natively as `CouchAudioEngine.foleyPresets`.

Try all seven presets — plus the built-in 70 BPM jazz loop and live smoothstep music ducking — right in your browser:

<FoleySoundboard />

| Preset | Character | Built from |
|---|---|---|
| `uiTick` | Wood/glass focus tap | 980→460 Hz woody pitch drop (24 ms) + 2240→1720 Hz overtone + band-passed micro-click (±1.8% pitch jitter) |
| `confirm` | Rhodes major-9th chime | C5 + C6 triangle attack → E5 at +55 ms → G5/D6/G6 major-9th bloom at +95 ms |
| `error` | Wooden double-knock | 220→168 Hz + 440→310 Hz knock and 172→124 Hz knock at +118 ms with band-passed wood transients |
| `cardSlide` | Linen-on-felt glide | Whisper onset + 140 ms band-passed baize noise swell (42% rise) + warm settle (±2.5% pitch jitter) |
| `chipClink` | Inharmonic clay chips | 1.0 : 1.47 : 2.13 ceramic modal partials (2420 / 3560 / 5150 Hz) + second chip settle at +48 ms (±2.2% pitch jitter) |
| `buzzer` | Game-show double-honk | Two-beat descending tritone drop (G3/C♯4 → D3/G♯3 at +125 ms) with triangle/saw body and reed transient |
| `fanfare` | Jazz Cmaj9 victory stinger | G4–B4–D5 pickup into a rolled Cmaj9 chord bloom + brush shimmer. **Ducks music to 0.4 for 650 ms.** |

```js
// Focus moves
CouchKit.playFoley('uiTick');
// Win
CouchKit.playFoley('fanfare');   // music dips automatically
```

## Music

```js
CouchKit.playMusic();                 // 'jazz': built-in lounge loop
CouchKit.playMusic('theme', 0.5);     // theme.m4a | .caf | .wav | .mp3 from the main bundle
CouchKit.setMusicVolume(0.2);
CouchKit.stopMusic();
```

- **`playMusic(name = 'jazz', volume?)`** loops the named file from `Bundle.main`. Without an extension, it tries `m4a`, `caf`, `wav`, then `mp3`. If no file matches, it plays the **built-in jazz loop**. If `volume` is omitted, the current music level is kept. Calling it again with the track that is already loaded resumes it instead of restarting.
- **`setMusicVolume(v)`** clamps to 0–1. At `≤ 0.001` the music player pauses. Raising the volume resumes the loaded track.
- **`stopMusic()`** stops and unloads the track.

### Built-in jazz loop

An 8-bar loop at about 70 BPM, synthesized once and cached:

- Rhodes-style voicings over a ii–V–I–VI progression (Dm9 → G13 → Cmaj9 → A7♭9 → Dm9 → Fm9 color → Cmaj9 → A7alt)
- Walking upright bass
- Swung brush ride
- Crossfaded ends for seamless looping

`Examples/CouchPoker` plays it with `CouchKit.playMusic('jazz', level)`.

### Ducking

```js
CouchKit.duckMusic();            // factor 0.35, 450 ms
CouchKit.duckMusic(0.15, 1200);  // deep dip under a voice line
```

`duckMusic(factor = 0.35, durationMs = 450)` smoothly lowers music gain to `musicVolume × factor`, holds, and then restores. Factor clamps to `0.05–1` and duration to `50–5000` ms.

- Attack is `20% × duration`, clamped to 20–150 ms.
- Release is `35% × duration`, clamped to 30–400 ms.
- Hold fills the rest of the duration.
- Both ramps use smoothstep curves, updated every 10 ms.
- A new duck that arrives before the previous one starts releasing extends it and keeps the **deepest** target.
- Ducking never changes the user's music volume. Natively, `musicVolumeLevel` is the user level and `effectiveMusicGain` is the gain actually applied.

## Bundled samples

```js
CouchKit.playSound('dice');                              // dice.m4a / .caf / .wav / .mp3 from the main bundle
CouchKit.playSound('door.wav', 0.6);                     // per-play gain (zero buffer copy)
CouchKit.playSound('explosion', 0.9, { priority: 10 });  // higher priority resists voice stealing
CouchKit.stopSound('dice');                              // stop active 'dice' voices only
CouchKit.stopSound();                                    // stop all active sample SFX voices
CouchKit.setSfxVolume(0.8);
```

Bundled sample playback requires tvOS or macOS. The browser preview (`web-play.html`) accepts `playSound` and `stopSound` as no-ops.

`playSound(name, volume = 1, options?)` decodes the file once, converts it to the engine format (mono, engine sample rate), caches it by name, and schedules it onto a pre-allocated **12-voice polyphonic SFX pool** (`CouchAudioEngine.sfxVoicePoolSize = 12`). Files come from `Bundle.main`, so add them to your app target. For the `couchkit-preview` command-line tool, `Bundle.main` is the directory that contains the executable.

- **Polyphony & live gain:** Up to 12 `playSound` samples overlap simultaneously, while un-optioned `playTone`, `playNoise`, and `playFoley` stay on their separate serial player node so legacy tone queuing keeps working. Per-play `volume` (`0–1`) combines with `setSfxVolume` (`sfxVolume × gain`) directly on each voice's `AVAudioPlayerNode` with no per-play buffer copy, and `setSfxVolume` updates already-playing voices live. Calls with `volume ≤ 0.001` (or while `sfxVolume ≤ 0.001`) are skipped without consuming a voice slot.
- **Voice stealing:** When all 12 voices are active, the engine steals the voice with the lowest `options.priority` (default `0`, truncated toward zero and clamped to `-2147483648` through `2147483647`, with non-finite values treated as `0`), breaking ties by the oldest playing voice. If the incoming sound has a strictly lower `priority` than every active voice, it is dropped so a low-priority ambient tick never cuts a higher-priority stinger.
- **`stopSound(name?)`:** Stops all active pool voices playing `name` (unknown or empty names are ignored), or stops every active sample voice when `name` is omitted or `null`.

## Route-change and interruption recovery

Apple TV audio routes change often: HDMI renegotiates, AirPlay or Bluetooth headphones connect, Siri takes the session. The engine handles this without game code:

| Event | Response |
|---|---|
| `AVAudioEngineConfigurationChange` | Stops the engine, stops and resets active SFX pool voices, reconnects all player and source nodes, re-prepares, **re-schedules the looping music buffer**, and restarts |
| `AVAudioSession.interruptionNotification` `.began` (tvOS/iOS) | Pauses the serial SFX and music players, stops and resets active SFX pool voices, and marks the engine stopped |
| Interruption `.ended` | Runs the same rebuild as a configuration change |
| App resign / become active | `pauseForBackground()` mutes, stops active SFX pool voices, and pauses the engine. `resumeFromBackground()` restarts and resumes music. |

Recovery never restarts audio while the app is backgrounded. Music resumes from the start of its loop buffer.
