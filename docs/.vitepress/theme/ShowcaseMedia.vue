<script lang="ts">
interface MediaSubscriber {
  onIntersection: (inView: boolean) => void
  onGlobalChange: () => void
}

const subscribers = new Map<Element, MediaSubscriber>()
let sharedObserver: IntersectionObserver | null = null
let reducedMotionQuery: MediaQueryList | null = null
let globalListenersBound = false

function isReducedMotionNow(): boolean {
  if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') return false
  if (!reducedMotionQuery) {
    reducedMotionQuery = window.matchMedia('(prefers-reduced-motion: reduce)')
  }
  return reducedMotionQuery.matches
}

function notifyAllGlobals(): void {
  subscribers.forEach((sub) => sub.onGlobalChange())
}

function ensureSharedRuntime(): void {
  if (typeof window === 'undefined') return
  if (!sharedObserver && typeof IntersectionObserver !== 'undefined') {
    sharedObserver = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          const sub = subscribers.get(entry.target)
          if (sub) {
            sub.onIntersection(entry.isIntersecting && entry.intersectionRatio >= 0.25)
          }
        }
      },
      { rootMargin: '120px', threshold: [0, 0.25] }
    )
  }
  if (!globalListenersBound) {
    globalListenersBound = true
    document.addEventListener('visibilitychange', notifyAllGlobals)
    if (!reducedMotionQuery && typeof window.matchMedia === 'function') {
      reducedMotionQuery = window.matchMedia('(prefers-reduced-motion: reduce)')
    }
    if (reducedMotionQuery) {
      if (typeof reducedMotionQuery.addEventListener === 'function') {
        reducedMotionQuery.addEventListener('change', notifyAllGlobals)
      } else if (typeof reducedMotionQuery.addListener === 'function') {
        reducedMotionQuery.addListener(notifyAllGlobals)
      }
    }
  }
}

function registerMedia(el: Element, sub: MediaSubscriber): void {
  ensureSharedRuntime()
  subscribers.set(el, sub)
  sharedObserver?.observe(el)
}

function unregisterMedia(el: Element): void {
  subscribers.delete(el)
  sharedObserver?.unobserve(el)
}
</script>

<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, onUnmounted, ref, watch } from 'vue'
import { withBase } from 'vitepress'
import { activePlaySession } from './browser-play-state'

const props = withDefaults(
  defineProps<{
    poster: string
    videoMp4?: string
    videoWebm?: string
    alt: string
    posterAlt?: string
    compact?: boolean
    eager?: boolean
    hero?: boolean
    paused?: boolean
  }>(),
  {
    videoMp4: '',
    videoWebm: '',
    posterAlt: '',
    compact: false,
    eager: false,
    hero: false,
    paused: false,
  }
)

const rootEl = ref<HTMLElement | null>(null)
const videoEl = ref<HTMLVideoElement | null>(null)
let observedEl: HTMLElement | null = null

const inView = ref(false)
const prefersReducedMotion = ref(false)
const autoplayBlocked = ref(false)
const isPlaying = ref(false)
const userIntent = ref<'auto' | 'play' | 'pause'>('auto')

const hasVideo = computed(() => Boolean(props.videoMp4 || props.videoWebm))
const resolvedPoster = computed(() => withBase(props.poster))
const resolvedMp4 = computed(() => (props.videoMp4 ? withBase(props.videoMp4) : ''))
const resolvedWebm = computed(() => (props.videoWebm ? withBase(props.videoWebm) : ''))
const fallbackAlt = computed(() => props.posterAlt || props.alt)

const needsProminentPlay = computed(
  () => !isPlaying.value && (prefersReducedMotion.value || autoplayBlocked.value || userIntent.value === 'pause')
)

function isAutoplayDenied(err: unknown): boolean {
  return Boolean(err && typeof err === 'object' && 'name' in err && (err as { name?: string }).name === 'NotAllowedError')
}

function shouldBePlaying(): boolean {
  if (!hasVideo.value) return false
  if (props.paused) return false
  if (typeof document !== 'undefined' && document.hidden) return false
  if (activePlaySession.value !== null) return false
  if (!inView.value) return false
  if (userIntent.value === 'pause') return false
  if (prefersReducedMotion.value || autoplayBlocked.value) {
    return userIntent.value === 'play'
  }
  return true
}

function syncPlayback(): void {
  const el = videoEl.value
  if (!el) return
  el.muted = true
  el.defaultMuted = true

  if (shouldBePlaying()) {
    if (el.paused) {
      const p = el.play()
      if (p && typeof p.then === 'function') {
        p.then(() => {
          autoplayBlocked.value = false
        }).catch((err: unknown) => {
          // Ignore AbortError caused by pause()/load() interrupting an in-flight play()
          if (isAutoplayDenied(err)) {
            autoplayBlocked.value = true
            isPlaying.value = false
            if (userIntent.value === 'play') {
              userIntent.value = 'auto'
            }
          }
        })
      }
    }
  } else if (!el.paused) {
    el.pause()
  }
}

function togglePlayback(ev: MouseEvent): void {
  ev.preventDefault()
  ev.stopPropagation()
  const el = videoEl.value
  if (!el) return
  if (isPlaying.value && !el.paused) {
    userIntent.value = 'pause'
    el.pause()
  } else {
    autoplayBlocked.value = false
    userIntent.value = 'play'
    inView.value = true
    el.muted = true
    const p = el.play()
    if (p && typeof p.catch === 'function') {
      p.catch((err: unknown) => {
        if (isAutoplayDenied(err)) {
          autoplayBlocked.value = true
          isPlaying.value = false
          userIntent.value = 'auto'
        }
      })
    }
  }
}

function onPlay(): void {
  isPlaying.value = true
}

function onPause(): void {
  isPlaying.value = false
}

function detachObserver(): void {
  if (observedEl) {
    unregisterMedia(observedEl)
    observedEl = null
  }
}

watch(activePlaySession, () => {
  syncPlayback()
})

watch(
  () => props.paused,
  () => {
    syncPlayback()
  }
)

watch(
  () => [props.videoMp4, props.videoWebm, props.poster],
  () => {
    const el = videoEl.value
    if (!el) return
    autoplayBlocked.value = false
    if (userIntent.value === 'pause') userIntent.value = 'auto'
    el.load()
    syncPlayback()
  }
)

onMounted(() => {
  prefersReducedMotion.value = isReducedMotionNow()
  if (videoEl.value) {
    videoEl.value.muted = true
    videoEl.value.defaultMuted = true
  }
  if (rootEl.value) {
    observedEl = rootEl.value
    registerMedia(observedEl, {
      onIntersection(visible) {
        inView.value = visible
        syncPlayback()
      },
      onGlobalChange() {
        const nextReduced = isReducedMotionNow()
        if (nextReduced !== prefersReducedMotion.value) {
          prefersReducedMotion.value = nextReduced
          if (nextReduced && userIntent.value === 'auto') {
            videoEl.value?.pause()
          }
        }
        syncPlayback()
      },
    })
  }
  if (props.eager) {
    inView.value = true
    syncPlayback()
  }
})

onBeforeUnmount(() => {
  detachObserver()
})

onUnmounted(() => {
  detachObserver()
})
</script>

<template>
  <div
    ref="rootEl"
    :class="[
      'ck-media',
      {
        'is-compact': props.compact,
        'is-hero': props.hero,
        'is-playing': isPlaying,
        'is-paused-ui': needsProminentPlay,
      },
    ]"
  >
    <video
      v-if="hasVideo"
      ref="videoEl"
      class="ck-media-el"
      loop
      muted
      playsinline
      disablepictureinpicture
      preload="none"
      :poster="resolvedPoster"
      :aria-label="props.alt"
      width="1280"
      height="720"
      @play="onPlay"
      @pause="onPause"
    >
      <source v-if="resolvedWebm" :src="resolvedWebm" type="video/webm" />
      <source v-if="resolvedMp4" :src="resolvedMp4" type="video/mp4" />
    </video>
    <img
      v-else
      class="ck-media-el"
      :src="resolvedPoster"
      :alt="fallbackAlt"
      width="1280"
      height="720"
      decoding="async"
    />

    <button
      v-if="hasVideo"
      type="button"
      :class="['ck-media-toggle', { prominent: needsProminentPlay, compact: props.compact }]"
      :aria-pressed="isPlaying"
      aria-label="Play preview"
      :title="isPlaying ? 'Pause preview' : 'Play preview'"
      @click="togglePlayback"
    >
      <svg v-if="isPlaying" class="ck-media-ico" width="10" height="10" viewBox="0 0 10 10" fill="currentColor" aria-hidden="true">
        <rect x="1.5" y="1.2" width="2.4" height="7.6" rx="0.8" />
        <rect x="6.1" y="1.2" width="2.4" height="7.6" rx="0.8" />
      </svg>
      <svg v-else class="ck-media-ico" width="10" height="10" viewBox="0 0 10 10" fill="currentColor" aria-hidden="true">
        <path d="M2.2 1.3L8.8 5L2.2 8.7Z" />
      </svg>
      <span v-if="!props.compact && needsProminentPlay" class="ck-media-lbl">Play preview</span>
    </button>
  </div>
</template>

<style scoped>
.ck-media {
  position: relative;
  display: block;
  width: 100%;
  aspect-ratio: 16 / 9;
  overflow: hidden;
  background: #070b14;
}

.ck-media.is-hero {
  border-radius: 12px;
  border: 1px solid var(--vp-c-divider);
  box-shadow: 0 8px 24px rgba(0, 0, 0, 0.22);
  margin: 12px 0 18px;
}

.ck-media-el {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
  border: none;
  border-radius: 0;
  box-shadow: none;
  background: #070b14;
}

.ck-media-toggle {
  position: absolute;
  left: 8px;
  bottom: 8px;
  z-index: 3;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  min-width: 28px;
  height: 28px;
  padding: 0 7px;
  border-radius: 999px;
  border: 1px solid rgba(255, 255, 255, 0.22);
  background: rgba(9, 14, 26, 0.78);
  color: #f1f5f9;
  font-size: 11.5px;
  font-weight: 700;
  line-height: 1;
  cursor: pointer;
  touch-action: manipulation;
  backdrop-filter: blur(6px);
  opacity: 0.78;
  transition: opacity 0.15s ease, background 0.15s ease, border-color 0.15s ease;
}

.ck-media-toggle:hover,
.ck-media-toggle:focus-visible,
.ck-media-toggle.prominent {
  opacity: 1;
  background: rgba(9, 14, 26, 0.92);
  border-color: rgba(124, 240, 200, 0.58);
}

.ck-media-toggle.prominent {
  padding: 0 11px;
  height: 30px;
}

.ck-media-toggle.compact {
  left: 6px;
  bottom: 6px;
  min-width: 24px;
  height: 24px;
  padding: 0;
}

.ck-media-toggle:focus-visible {
  outline: 2px solid var(--vp-c-brand-1);
  outline-offset: 2px;
}

.ck-media-ico {
  display: block;
  flex-shrink: 0;
}

.ck-media-lbl {
  white-space: nowrap;
}

@media (prefers-reduced-motion: reduce) {
  .ck-media-toggle {
    transition: none !important;
  }
}
</style>
