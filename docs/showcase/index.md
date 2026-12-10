<script setup>
import { withBase } from 'vitepress'
import { SHOWCASE_DEMOS } from '../.vitepress/theme/demos-data'
</script>

# Showcase

Five single-file TypeScript and JavaScript games built on CouchKit. Play the single-screen edition in a desktop browser, open each case study to see how it maps to `CouchKit.*`, or run the unmodified `game.ts` / `game.js` on your Mac with real phone controllers.

<div class="ck-sc-grid">
  <article v-for="d in SHOWCASE_DEMOS" :key="d.gameId" class="ck-sc-card">
    <a class="ck-sc-thumb" :href="withBase(d.link)">
      <img :src="withBase(d.src)" :alt="d.alt" width="1280" height="720" decoding="async" />
    </a>
    <div class="ck-sc-body">
      <h2><a :href="withBase(d.link)">{{ d.title }}</a></h2>
      <p>{{ d.desc }}</p>
      <div class="ck-sc-actions">
        <BrowserPlayLauncher :game="d.gameId" :title="d.title" :case-study-link="d.link" />
        <a class="ck-sc-more" :href="withBase(d.link)">Case study →</a>
      </div>
    </div>
  </article>
</div>

## Run any example locally with phone controllers

Clone the repository and launch `couchkit-preview` on any Mac with Xcode 15+. Scan the on-screen QR code from your phone on the same Wi-Fi to take a controller seat:

```bash
git clone https://github.com/CouchKit/CouchKit.git && cd CouchKit
swift run couchkit-preview Examples/CouchPoker/game.ts --watch
```

Swap `Examples/CouchPoker/game.ts` for `Examples/Tsumiki/game.js`, `CouchWords`, `CouchSudoku`, `CouchShowcase`, or `CouchDotsTS`. To install on physical Apple TV hardware with a free Personal Team (Apple Account), see [Quickstart → Ship to Apple TV](/guide/quickstart#_5-ship-to-apple-tv-release-only) and [Apple TV Setup](/guide/apple-tv-setup).

<style scoped>
.ck-sc-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 20px;
  margin: 20px 0 32px;
}
@media (max-width: 640px) {
  .ck-sc-grid {
    grid-template-columns: 1fr;
  }
}
.ck-sc-card {
  display: flex;
  flex-direction: column;
  border-radius: 14px;
  border: 1px solid var(--vp-c-divider);
  background: var(--vp-c-bg-soft);
  overflow: hidden;
}
.ck-sc-thumb {
  display: block;
  aspect-ratio: 16 / 9;
  background: var(--vp-c-bg);
  border-bottom: 1px solid var(--vp-c-divider);
}
.ck-sc-thumb img {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
  border-radius: 0;
  border: none;
  box-shadow: none;
}
.ck-sc-body {
  flex: 1;
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 16px 18px 18px;
}
.ck-sc-body h2 {
  margin: 0 !important;
  padding: 0 !important;
  border: none !important;
  font-size: 18px;
  font-weight: 700;
  line-height: 1.3;
}
.ck-sc-body h2 a {
  color: var(--vp-c-text-1);
  text-decoration: none;
}
.ck-sc-body h2 a:hover {
  color: var(--vp-c-brand-1);
}
.ck-sc-body p {
  margin: 0;
  flex: 1;
  font-size: 14px;
  line-height: 1.55;
  color: var(--vp-c-text-2);
}
.ck-sc-actions {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding-top: 6px;
}
.ck-sc-more {
  font-size: 13px;
  font-weight: 600;
  white-space: nowrap;
}
@media (hover: none) and (pointer: coarse) {
  .ck-sc-actions {
    display: block;
  }
  .ck-sc-more {
    display: none;
  }
}
</style>
