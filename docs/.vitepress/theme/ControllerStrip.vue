<script setup lang="ts">
defineProps<{
  variant: 'hero' | 'hardware' | 'phone'
}>()
</script>

<template>
  <!-- Compact above-the-fold compatibility row in the hero -->
  <ul
    v-if="variant === 'hero'"
    role="list"
    class="ck-compat-hero"
    aria-label="Compatible controllers: DualSense, Xbox, Switch and MFi, Siri Remote, and phones"
  >
    <li class="ck-compat-item">
      <svg class="ck-cico wide" viewBox="0 0 32 22" fill="none" aria-hidden="true">
        <path
          d="M6.8 5.2h18.4c1.9 0 3.3 1.3 3.7 3.2l1.4 6.7c.4 1.9-1 3.7-2.9 3.7-1.2 0-2.2-.7-2.8-1.7l-1.3-2.3a1.8 1.8 0 0 0-1.6-.9H10.3a1.8 1.8 0 0 0-1.6.9l-1.3 2.3c-.6 1-1.6 1.7-2.8 1.7-1.9 0-3.3-1.8-2.9-3.7l1.4-6.7c.4-1.9 1.8-3.2 3.7-3.2Z"
          fill="currentColor"
          fill-opacity="0.08"
          stroke="currentColor"
          stroke-width="1.4"
          stroke-linejoin="round"
        />
        <path d="M12.2 5.4h7.6l-.8 4.4h-6l-.8-4.4Z" stroke="currentColor" stroke-width="1.15" stroke-linejoin="round" />
        <circle cx="12.6" cy="12.1" r="1.4" stroke="currentColor" stroke-width="1.15" />
        <circle cx="19.4" cy="12.1" r="1.4" stroke="currentColor" stroke-width="1.15" />
        <path d="M7.6 8.3v3M6.1 9.8h3" stroke="currentColor" stroke-width="1.2" stroke-linecap="round" />
        <circle cx="24.4" cy="8.4" r="0.85" fill="currentColor" />
        <circle cx="26" cy="9.9" r="0.85" fill="currentColor" />
        <circle cx="24.4" cy="11.4" r="0.85" fill="currentColor" />
        <circle cx="22.8" cy="9.9" r="0.85" fill="currentColor" />
      </svg>
      <span>DualSense</span>
    </li>
    <li class="ck-compat-item">
      <svg class="ck-cico wide" viewBox="0 0 32 22" fill="none" aria-hidden="true">
        <path
          d="M9.2 4.6h13.6c2.2 0 4 1.5 4.6 3.7l1.9 6.6c.5 1.9-.9 3.9-2.9 3.9-1.1 0-2.1-.6-2.7-1.5l-1.7-2.5a2 2 0 0 0-1.6-.9h-8.8a2 2 0 0 0-1.6.9l-1.7 2.5c-.6.9-1.6 1.5-2.7 1.5-2 0-3.4-2-2.9-3.9l1.9-6.6c.6-2.2 2.4-3.7 4.6-3.7Z"
          fill="currentColor"
          fill-opacity="0.08"
          stroke="currentColor"
          stroke-width="1.4"
          stroke-linejoin="round"
        />
        <circle cx="16" cy="7.6" r="1.4" stroke="currentColor" stroke-width="1.15" />
        <circle cx="9.2" cy="9.3" r="1.7" stroke="currentColor" stroke-width="1.2" />
        <path d="M12.6 11.4v2.6M11.3 12.7h2.6" stroke="currentColor" stroke-width="1.15" stroke-linecap="round" />
        <circle cx="19.3" cy="12.6" r="1.5" stroke="currentColor" stroke-width="1.2" />
        <circle cx="23.4" cy="7.8" r="0.85" fill="currentColor" />
        <circle cx="25" cy="9.3" r="0.85" fill="currentColor" />
        <circle cx="23.4" cy="10.8" r="0.85" fill="currentColor" />
        <circle cx="21.8" cy="9.3" r="0.85" fill="currentColor" />
      </svg>
      <span>Xbox</span>
    </li>
    <li class="ck-compat-item">
      <svg class="ck-cico wide" viewBox="0 0 32 22" fill="none" aria-hidden="true">
        <path
          d="M7.5 4.6h17c2.3 0 4 1.6 4.4 3.9l1 5.4c.4 2.1-1.1 4.1-3.2 4.1-1.2 0-2.2-.7-2.8-1.7l-.9-1.5a1.6 1.6 0 0 0-1.4-.8H10.4a1.6 1.6 0 0 0-1.4.8l-.9 1.5c-.6 1-1.6 1.7-2.8 1.7-2.1 0-3.6-2-3.2-4.1l1-5.4c.4-2.3 2.1-3.9 4.4-3.9Z"
          fill="currentColor"
          fill-opacity="0.08"
          stroke="currentColor"
          stroke-width="1.4"
          stroke-linejoin="round"
        />
        <line x1="11.6" y1="5" x2="11.6" y2="13.8" stroke="currentColor" stroke-width="1" stroke-opacity="0.45" />
        <line x1="20.4" y1="5" x2="20.4" y2="13.8" stroke="currentColor" stroke-width="1" stroke-opacity="0.45" />
        <circle cx="7.4" cy="9.1" r="1.5" stroke="currentColor" stroke-width="1.15" />
        <circle cx="24.6" cy="11.6" r="1.35" stroke="currentColor" stroke-width="1.15" />
        <path d="M13.8 8.3h1.4M16.8 8.3h1.4M17.5 7.6v1.4" stroke="currentColor" stroke-width="1.1" stroke-linecap="round" />
        <circle cx="24.6" cy="7.4" r="0.75" fill="currentColor" />
        <circle cx="26.1" cy="8.7" r="0.75" fill="currentColor" />
        <circle cx="23.1" cy="8.7" r="0.75" fill="currentColor" />
      </svg>
      <span>Switch &amp; MFi</span>
    </li>
    <li class="ck-compat-item">
      <svg class="ck-cico tall" viewBox="0 0 14 22" fill="none" aria-hidden="true">
        <rect
          x="2.2"
          y="1.4"
          width="9.6"
          height="19.2"
          rx="2.6"
          fill="currentColor"
          fill-opacity="0.08"
          stroke="currentColor"
          stroke-width="1.4"
        />
        <circle cx="7" cy="6.6" r="2.7" stroke="currentColor" stroke-width="1.2" />
        <circle cx="7" cy="6.6" r="0.9" fill="currentColor" />
        <circle cx="5.2" cy="11.8" r="0.9" fill="currentColor" />
        <circle cx="8.8" cy="11.8" r="0.9" fill="currentColor" />
        <rect x="7.9" y="14.2" width="1.8" height="3.8" rx="0.9" fill="currentColor" />
        <circle cx="5.2" cy="15.1" r="0.8" fill="currentColor" />
      </svg>
      <span>Siri Remote</span>
    </li>
    <li class="ck-compat-item">
      <svg class="ck-cico phone" viewBox="0 0 26 18" fill="none" aria-hidden="true">
        <rect
          x="1.2"
          y="2.2"
          width="23.6"
          height="13.6"
          rx="3"
          fill="currentColor"
          fill-opacity="0.08"
          stroke="currentColor"
          stroke-width="1.4"
        />
        <line x1="3.7" y1="7.2" x2="3.7" y2="10.8" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" />
        <circle cx="8.8" cy="9" r="2.2" stroke="currentColor" stroke-width="1.2" />
        <circle cx="18.6" cy="7.2" r="0.9" fill="currentColor" />
        <circle cx="20.4" cy="9" r="0.9" fill="currentColor" />
        <circle cx="18.6" cy="10.8" r="0.9" fill="currentColor" />
        <circle cx="16.8" cy="9" r="0.9" fill="currentColor" />
      </svg>
      <span>Phones</span>
    </li>
  </ul>

  <!-- Detailed monochrome silhouettes for the Hardware controllers column -->
  <div v-else-if="variant === 'hardware'" class="ck-ctrl-silhouettes" aria-hidden="true">
    <div class="ck-sil">
      <svg viewBox="0 0 56 36" fill="none">
        <path
          d="M12.5 8h31c3.2 0 5.6 2.2 6.3 5.3l2.4 11.4c.7 3.2-1.7 6.3-5 6.3-2 0-3.8-1.1-4.8-2.9l-2.3-4a3 3 0 0 0-2.6-1.5H18.5a3 3 0 0 0-2.6 1.5l-2.3 4c-1 1.8-2.8 2.9-4.8 2.9-3.3 0-5.7-3.1-5-6.3l2.4-11.4C6.9 10.2 9.3 8 12.5 8Z"
          fill="currentColor"
          fill-opacity="0.07"
          stroke="currentColor"
          stroke-width="1.5"
          stroke-linejoin="round"
        />
        <path d="M21 8.2h14l-1.4 7.6H22.4L21 8.2Z" stroke="currentColor" stroke-width="1.25" stroke-linejoin="round" />
        <circle cx="21.8" cy="20.1" r="2.7" stroke="currentColor" stroke-width="1.35" />
        <circle cx="34.2" cy="20.1" r="2.7" stroke="currentColor" stroke-width="1.35" />
        <path d="M13 13.4v5.2M10.4 16h5.2" stroke="currentColor" stroke-width="1.45" stroke-linecap="round" />
        <circle cx="42.8" cy="13.2" r="1.25" fill="currentColor" />
        <circle cx="45.6" cy="16" r="1.25" fill="currentColor" />
        <circle cx="42.8" cy="18.8" r="1.25" fill="currentColor" />
        <circle cx="40" cy="16" r="1.25" fill="currentColor" />
      </svg>
      <span class="ck-sil-lbl">DualSense</span>
    </div>

    <div class="ck-sil">
      <svg viewBox="0 0 56 36" fill="none">
        <path
          d="M15.8 7h24.4c3.7 0 6.8 2.5 7.8 6.1l3.2 11.4c.9 3.3-1.6 6.5-5 6.5-1.9 0-3.7-1-4.7-2.6l-2.9-4.3a3.2 3.2 0 0 0-2.7-1.5H20.1a3.2 3.2 0 0 0-2.7 1.5l-2.9 4.3c-1 1.6-2.8 2.6-4.7 2.6-3.4 0-5.9-3.2-5-6.5L8 13.1C9 9.5 12.1 7 15.8 7Z"
          fill="currentColor"
          fill-opacity="0.07"
          stroke="currentColor"
          stroke-width="1.5"
          stroke-linejoin="round"
        />
        <circle cx="28" cy="12.2" r="2.2" stroke="currentColor" stroke-width="1.25" />
        <circle cx="15.4" cy="15.2" r="3" stroke="currentColor" stroke-width="1.4" />
        <path d="M21.8 19v4.6M19.5 21.3h4.6" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" />
        <circle cx="34" cy="21" r="2.8" stroke="currentColor" stroke-width="1.4" />
        <circle cx="41.4" cy="12.8" r="1.25" fill="currentColor" />
        <circle cx="44.2" cy="15.4" r="1.25" fill="currentColor" />
        <circle cx="41.4" cy="18" r="1.25" fill="currentColor" />
        <circle cx="38.6" cy="15.4" r="1.25" fill="currentColor" />
      </svg>
      <span class="ck-sil-lbl">Xbox</span>
    </div>

    <div class="ck-sil">
      <svg viewBox="0 0 56 36" fill="none">
        <path
          d="M12.5 7.2h31c3.8 0 6.8 2.6 7.4 6.4l1.7 9.4c.7 3.6-1.9 7-5.5 7-2 0-3.8-1.1-4.8-2.9l-1.5-2.6a2.8 2.8 0 0 0-2.5-1.5H17.7a2.8 2.8 0 0 0-2.5 1.5l-1.5 2.6c-1 1.8-2.8 2.9-4.8 2.9-3.6 0-6.2-3.4-5.5-7l1.7-9.4c.6-3.8 3.6-6.4 7.4-6.4Z"
          fill="currentColor"
          fill-opacity="0.07"
          stroke="currentColor"
          stroke-width="1.5"
          stroke-linejoin="round"
        />
        <!-- Subtle Joy-Con / Pro center grip seam lines -->
        <line x1="20.2" y1="7.5" x2="20.2" y2="22.8" stroke="currentColor" stroke-width="1.1" stroke-opacity="0.4" />
        <line x1="35.8" y1="7.5" x2="35.8" y2="22.8" stroke="currentColor" stroke-width="1.1" stroke-opacity="0.4" />
        <circle cx="12.8" cy="14.2" r="2.7" stroke="currentColor" stroke-width="1.4" />
        <path d="M12.8 19v3.4M11.1 20.7h3.4" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" />
        <path d="M23.5 13h2.6M29.9 13h2.6M31.2 11.7v2.6" stroke="currentColor" stroke-width="1.25" stroke-linecap="round" />
        <rect x="23.9" y="16.8" width="2.2" height="2.2" rx="0.4" stroke="currentColor" stroke-width="1.1" />
        <circle cx="31.2" cy="17.9" r="1.2" stroke="currentColor" stroke-width="1.1" />
        <circle cx="43.2" cy="12" r="1.15" fill="currentColor" />
        <circle cx="45.6" cy="14.3" r="1.15" fill="currentColor" />
        <circle cx="43.2" cy="16.6" r="1.15" fill="currentColor" />
        <circle cx="40.8" cy="14.3" r="1.15" fill="currentColor" />
        <circle cx="43.2" cy="20.6" r="2.5" stroke="currentColor" stroke-width="1.4" />
      </svg>
      <span class="ck-sil-lbl">Switch &amp; MFi</span>
    </div>

    <div class="ck-sil narrow">
      <svg viewBox="0 0 22 36" fill="none">
        <rect
          x="3.5"
          y="2.5"
          width="15"
          height="31"
          rx="4"
          fill="currentColor"
          fill-opacity="0.07"
          stroke="currentColor"
          stroke-width="1.5"
        />
        <circle cx="11" cy="10.8" r="4.5" stroke="currentColor" stroke-width="1.35" />
        <circle cx="11" cy="10.8" r="1.5" stroke="currentColor" stroke-width="1.15" />
        <circle cx="8" cy="19.2" r="1.4" stroke="currentColor" stroke-width="1.15" />
        <circle cx="14" cy="19.2" r="1.4" stroke="currentColor" stroke-width="1.15" />
        <circle cx="8" cy="24.2" r="1.3" stroke="currentColor" stroke-width="1.15" />
        <rect x="12.6" y="22.8" width="2.8" height="6.4" rx="1.4" stroke="currentColor" stroke-width="1.15" />
      </svg>
      <span class="ck-sil-lbl">Siri Remote</span>
    </div>
  </div>

  <!-- Detailed monochrome silhouettes for the Phone screens column -->
  <div v-else class="ck-ctrl-silhouettes" aria-hidden="true">
    <div class="ck-sil square">
      <svg viewBox="0 0 36 36" fill="none">
        <rect
          x="3"
          y="3"
          width="30"
          height="30"
          rx="5"
          fill="currentColor"
          fill-opacity="0.07"
          stroke="currentColor"
          stroke-width="1.5"
        />
        <rect x="7.5" y="7.5" width="8" height="8" rx="1.5" stroke="currentColor" stroke-width="1.4" />
        <rect x="10.2" y="10.2" width="2.6" height="2.6" rx="0.5" fill="currentColor" />
        <rect x="20.5" y="7.5" width="8" height="8" rx="1.5" stroke="currentColor" stroke-width="1.4" />
        <rect x="23.2" y="10.2" width="2.6" height="2.6" rx="0.5" fill="currentColor" />
        <rect x="7.5" y="20.5" width="8" height="8" rx="1.5" stroke="currentColor" stroke-width="1.4" />
        <rect x="10.2" y="23.2" width="2.6" height="2.6" rx="0.5" fill="currentColor" />
        <rect x="20.5" y="20.5" width="3" height="3" rx="0.6" fill="currentColor" />
        <rect x="25.5" y="20.5" width="3" height="3" rx="0.6" fill="currentColor" />
        <rect x="20.5" y="25.5" width="3" height="3" rx="0.6" fill="currentColor" />
        <rect x="25.5" y="25.5" width="3" height="3" rx="0.6" fill="currentColor" />
      </svg>
      <span class="ck-sil-lbl">QR join</span>
    </div>

    <div class="ck-sil">
      <svg viewBox="0 0 56 36" fill="none">
        <rect
          x="3"
          y="5"
          width="50"
          height="26"
          rx="5.5"
          fill="currentColor"
          fill-opacity="0.07"
          stroke="currentColor"
          stroke-width="1.5"
        />
        <line x1="7.4" y1="14.2" x2="7.4" y2="21.8" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" />
        <circle cx="18" cy="18" r="5.5" stroke="currentColor" stroke-width="1.35" />
        <circle cx="18" cy="18" r="2.2" fill="currentColor" fill-opacity="0.45" stroke="currentColor" stroke-width="1.2" />
        <circle cx="40.5" cy="13.6" r="1.8" stroke="currentColor" stroke-width="1.3" />
        <circle cx="44.9" cy="18" r="1.8" stroke="currentColor" stroke-width="1.3" />
        <circle cx="40.5" cy="22.4" r="1.8" stroke="currentColor" stroke-width="1.3" />
        <circle cx="36.1" cy="18" r="1.8" stroke="currentColor" stroke-width="1.3" />
      </svg>
      <span class="ck-sil-lbl">JSON pad</span>
    </div>

    <div class="ck-sil narrow">
      <svg viewBox="0 0 26 36" fill="none">
        <rect
          x="3"
          y="2.5"
          width="20"
          height="31"
          rx="4.5"
          fill="currentColor"
          fill-opacity="0.07"
          stroke="currentColor"
          stroke-width="1.5"
        />
        <line x1="10.2" y1="6" x2="15.8" y2="6" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" />
        <rect x="6.5" y="9.5" width="5.8" height="8.5" rx="1.2" stroke="currentColor" stroke-width="1.2" />
        <rect x="13.7" y="9.5" width="5.8" height="8.5" rx="1.2" stroke="currentColor" stroke-width="1.2" />
        <rect x="6.5" y="21" width="13" height="3.2" rx="1.2" stroke="currentColor" stroke-width="1.2" />
        <rect x="6.5" y="26.2" width="13" height="3.2" rx="1.2" fill="currentColor" fill-opacity="0.25" stroke="currentColor" stroke-width="1.2" />
      </svg>
      <span class="ck-sil-lbl">Custom UI</span>
    </div>
  </div>
</template>

<style scoped>
.ck-compat-hero {
  list-style: none;
  margin: 4px 0 2px;
  padding: 0;
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px 14px;
  color: var(--vp-c-text-2);
}

.ck-compat-item {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 12px;
  font-weight: 500;
  line-height: 1;
  white-space: nowrap;
}

.ck-cico {
  display: block;
  height: 15px;
  width: auto;
  flex-shrink: 0;
  opacity: 0.92;
}

.ck-cico.wide {
  width: 22px;
}

.ck-cico.tall {
  width: 10px;
}

.ck-cico.phone {
  width: 22px;
}

@media (max-width: 959px) {
  .ck-compat-hero {
    justify-content: center;
  }
}

@media (max-width: 640px) {
  .ck-compat-hero {
    max-width: 310px;
    margin: 0 auto;
    gap: 5px 12px;
  }
  .ck-compat-item {
    font-size: 11px;
    gap: 4px;
  }
  .ck-cico {
    height: 13px;
  }
  .ck-cico.wide {
    width: 19px;
  }
  .ck-cico.tall {
    width: 9px;
  }
  .ck-cico.phone {
    width: 19px;
  }
}

.ck-ctrl-silhouettes {
  display: flex;
  flex-wrap: wrap;
  align-items: flex-end;
  gap: 14px 20px;
  margin: 0 0 14px;
  color: var(--vp-c-text-2);
}

.ck-sil {
  margin: 0;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 6px;
}

.ck-sil svg {
  display: block;
  height: 32px;
  width: auto;
  color: var(--vp-c-text-1);
  opacity: 0.72;
}

.ck-sil-lbl {
  font-size: 11.5px;
  font-weight: 500;
  line-height: 1.2;
  color: var(--vp-c-text-2);
  white-space: nowrap;
}

@media (max-width: 640px) {
  .ck-ctrl-silhouettes {
    gap: 12px 16px;
    margin-bottom: 12px;
  }
  .ck-sil svg {
    height: 28px;
  }
}
</style>
