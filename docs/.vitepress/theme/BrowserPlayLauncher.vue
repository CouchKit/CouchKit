<script setup lang="ts">
import { computed } from 'vue'
import { withBase } from 'vitepress'
import { openBrowserPlay } from './browser-play-state'

const props = withDefaults(
  defineProps<{
    game: string
    title: string
    controls?: string
    variant?: 'pill' | 'banner' | 'mini'
    caseStudyLink?: string
    restoreEl?: HTMLElement | null
  }>(),
  {
    controls: '',
    variant: 'pill',
    caseStudyLink: '',
    restoreEl: null,
  }
)

const emit = defineEmits<{
  (e: 'open'): void
}>()

const standaloneUrl = computed(() => withBase(`/play/index.html?game=${encodeURIComponent(props.game)}`))
const resolvedCaseLink = computed(() => (props.caseStudyLink ? withBase(props.caseStudyLink) : ''))
const quickstartUrl = computed(() => withBase('/guide/quickstart'))
const padDesignerUrl = computed(() => withBase('/pad-designer'))

function handleLaunch(ev: MouseEvent): void {
  const opener =
    props.restoreEl ??
    (ev.currentTarget as HTMLElement | null) ??
    (typeof document !== 'undefined' ? (document.activeElement as HTMLElement | null) : null)
  emit('open')
  openBrowserPlay({
    game: props.game,
    title: props.title,
    controls: props.controls,
    opener,
  })
}
</script>

<template>
  <div v-if="props.variant === 'banner'" class="ck-play-banner">
    <div class="ck-play-banner-copy ck-desktop-only">
      <span class="ck-play-edition-tag">BROWSER DEMO</span>
      <span>Try <strong>{{ props.title }}</strong> right in your browser.</span>
    </div>
    <div class="ck-play-banner-copy ck-coarse-only">
      <span class="ck-play-edition-tag">TV + PHONE</span>
      <span>Run <strong>{{ props.title }}</strong> on Mac or Apple TV and join from any phone on your Wi-Fi.</span>
    </div>
    <div class="ck-play-banner-btns ck-desktop-only">
      <button type="button" class="ck-play-btn primary" @click="handleLaunch">
        <span aria-hidden="true">▶</span>
        <span>Play in Browser</span>
      </button>
      <a class="ck-play-ext" :href="standaloneUrl" target="_blank" rel="noopener">Open full tab <span aria-hidden="true">↗</span></a>
    </div>
    <div class="ck-play-banner-btns ck-coarse-only">
      <a class="ck-play-btn primary ck-banner-link" :href="quickstartUrl">Quickstart <span aria-hidden="true">→</span></a>
      <a class="ck-play-ext" :href="padDesignerUrl">Try phone controls <span aria-hidden="true">→</span></a>
    </div>
  </div>

  <div v-else-if="props.variant === 'mini'" class="ck-play-mini-wrap">
    <button
      type="button"
      class="ck-play-btn mini ck-desktop-only"
      :aria-label="`Play ${props.title} in browser`"
      @click="handleLaunch"
    >
      <span aria-hidden="true">▶</span>
      <span>Play</span>
    </button>
    <a v-if="resolvedCaseLink" class="ck-coarse-only ck-mini-case-link" :href="resolvedCaseLink">Case study <span aria-hidden="true">→</span></a>
  </div>

  <div v-else class="ck-play-pill-wrap">
    <button
      type="button"
      class="ck-play-btn pill ck-desktop-only"
      :aria-label="`Play ${props.title} in browser`"
      @click="handleLaunch"
    >
      <span aria-hidden="true">▶</span>
      <span>Play in Browser</span>
    </button>
    <div class="ck-coarse-only ck-touch-actions">
      <a v-if="resolvedCaseLink" class="ck-touch-case-btn" :href="resolvedCaseLink">Case study <span aria-hidden="true">→</span></a>
    </div>
  </div>
</template>

<style scoped>
.ck-coarse-only {
  display: none;
}

.ck-play-pill-wrap {
  display: inline-flex;
  align-items: center;
}

.ck-play-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  border-radius: 999px;
  font-size: 14px;
  font-weight: 700;
  line-height: 1.2;
  cursor: pointer;
  touch-action: manipulation;
  text-decoration: none !important;
  transition: transform 0.1s ease, background 0.15s ease, border-color 0.15s ease, box-shadow 0.15s ease;
  white-space: nowrap;
}

.ck-play-btn.pill {
  min-height: 36px;
  padding: 0 16px;
  color: #ffffff;
  background: var(--vp-button-brand-bg);
  border: 1px solid transparent;
}

.dark .ck-play-btn.pill {
  color: #05131f;
  background: linear-gradient(135deg, #7cf0c8 0%, #5cb8ff 100%);
}

.ck-play-btn.pill:hover {
  background: var(--vp-button-brand-hover-bg);
  transform: translateY(-1px);
}

.dark .ck-play-btn.pill:hover {
  background: linear-gradient(135deg, #95f5d4 0%, #76c4ff 100%);
}

.ck-play-btn.mini {
  min-height: 28px;
  padding: 0 11px;
  font-size: 12px;
  font-weight: 700;
  color: #ffffff;
  background: var(--vp-button-brand-bg);
  border: 1px solid transparent;
}

.dark .ck-play-btn.mini {
  color: #05131f;
  background: linear-gradient(135deg, #7cf0c8 0%, #5cb8ff 100%);
}

.ck-play-btn.mini:hover {
  transform: translateY(-1px);
}

.ck-mini-case-link {
  font-size: 12px;
  font-weight: 600;
  color: var(--vp-c-brand-1);
  text-decoration: none;
  white-space: nowrap;
}

.ck-play-btn.primary {
  min-height: 36px;
  padding: 0 16px;
  font-size: 14px;
  color: #ffffff !important;
  background: var(--vp-button-brand-bg);
  border: 1px solid transparent;
}

.dark .ck-play-btn.primary {
  color: #05131f !important;
  background: linear-gradient(135deg, #7cf0c8 0%, #5cb8ff 100%);
}

.ck-play-btn.primary:hover {
  transform: translateY(-1px);
}

.ck-play-btn:focus-visible,
.ck-play-ext:focus-visible,
.ck-touch-case-btn:focus-visible {
  outline: 2px solid var(--vp-c-brand-1);
  outline-offset: 3px;
}

.ck-play-banner {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 12px 16px;
  margin: 14px 0 22px;
  padding: 13px 16px;
  border-radius: 12px;
  border: 1px solid var(--vp-c-divider);
  background: var(--vp-c-bg-soft);
}

.dark .ck-play-banner {
  border-color: rgba(124, 240, 200, 0.22);
  background: linear-gradient(90deg, rgba(16, 185, 129, 0.08), rgba(59, 130, 246, 0.07));
}

.ck-play-banner-copy {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px 10px;
  font-size: 13.5px;
  line-height: 1.45;
  color: var(--vp-c-text-2);
}

.ck-play-banner-copy.ck-coarse-only {
  display: none;
}

.ck-play-banner-copy strong {
  color: var(--vp-c-text-1);
}

.ck-play-edition-tag {
  font-size: 10px;
  font-weight: 800;
  letter-spacing: 0.08em;
  padding: 3px 8px;
  border-radius: 999px;
  color: #047857;
  background: rgba(16, 185, 129, 0.15);
}

.dark .ck-play-edition-tag {
  color: #7cf0c8;
  background: rgba(124, 240, 200, 0.14);
}

.ck-play-banner-btns {
  display: flex;
  align-items: center;
  gap: 12px;
}

.ck-play-banner-btns.ck-coarse-only {
  display: none;
}

.ck-play-ext {
  font-size: 12.5px;
  font-weight: 650;
  text-decoration: none;
  color: var(--vp-c-brand-1);
  white-space: nowrap;
}

@media (hover: none) and (pointer: coarse) and (max-width: 959px) {
  .ck-desktop-only {
    display: none !important;
  }
  .ck-coarse-only {
    display: flex;
  }
  .ck-play-banner-copy.ck-coarse-only,
  .ck-play-banner-btns.ck-coarse-only {
    display: flex;
  }
  .ck-play-pill-wrap {
    width: 100%;
  }
  .ck-touch-actions {
    display: flex;
    align-items: center;
    gap: 8px;
    width: 100%;
  }
  .ck-touch-case-btn {
    flex: 1 1 auto;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    gap: 5px;
    min-height: 44px;
    padding: 8px 14px;
    border-radius: 10px;
    border: 1px solid transparent;
    background: var(--vp-button-brand-bg);
    color: var(--vp-button-brand-text) !important;
    font-size: 14px;
    font-weight: 700;
    text-decoration: none !important;
    white-space: nowrap;
  }
  .dark .ck-touch-case-btn {
    color: #05131f !important;
    background: linear-gradient(135deg, #7cf0c8 0%, #5cb8ff 100%);
  }
}

@media (prefers-reduced-motion: reduce) {
  .ck-play-btn {
    transition: none !important;
  }
  .ck-play-btn.pill:hover,
  .ck-play-btn.mini:hover,
  .ck-play-btn.primary:hover {
    transform: none !important;
  }
}
</style>
