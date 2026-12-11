import DefaultTheme from 'vitepress/theme'
import { withBase, type Theme } from 'vitepress'
import { defineAsyncComponent, h } from 'vue'
import HeroStage from './HeroStage.vue'
import FoleySoundboard from './FoleySoundboard.vue'
import BrowserPlayLauncher from './BrowserPlayLauncher.vue'
import BrowserPlayModal from './BrowserPlayModal.vue'
import ControllerStrip from './ControllerStrip.vue'
import ShowcaseMedia from './ShowcaseMedia.vue'
import './custom.css'

const PadDesigner = defineAsyncComponent(() => import('./pad-designer/PadDesigner.vue'))

export default {
  extends: DefaultTheme,
  Layout() {
    return h(DefaultTheme.Layout, null, {
      'home-hero-image': () => h(HeroStage),
      'home-hero-actions-after': () =>
        h('div', { class: 'ck-hero-meta-block' }, [
          h(ControllerStrip, { variant: 'hero' }),
          h('div', { class: 'ck-hero-links' }, [
            h('a', { href: withBase('/reference/js-api') }, 'JS & TS API →'),
            h('span', { class: 'ck-hero-sep', 'aria-hidden': 'true' }, '·'),
            h('a', { href: withBase('/guide/ai-agents') }, 'Build with AI Agents →'),
          ]),
          h('p', { class: 'ck-hero-meta' }, [
            h('span', { class: 'ck-hero-meta-line' }, 'Free & open source (MIT) · macOS\u00A013+ · tvOS\u00A015+'),
            ' ',
            h('span', { class: 'ck-hero-meta-line' }, [
              'Needs Xcode\u00A015+. ',
              h('a', { href: withBase('/guide/apple-tv-setup') }, 'Apple\u00A0TV installs'),
              ' use a free Personal\u00A0Team.',
            ]),
          ]),
        ]),
      'doc-after': () =>
        h('div', { class: 'ck-doc-footer' }, [
          h('span', null, 'MIT License · tvOS 15+ · macOS 13+ (Xcode 15+)'),
          h('span', null, [
            h(
              'a',
              { href: 'https://github.com/CouchKit/CouchKit', target: '_blank', rel: 'noopener' },
              'GitHub'
            ),
            ' · ',
            h(
              'a',
              { href: 'https://github.com/CouchKit/CouchKit/issues', target: '_blank', rel: 'noopener' },
              'Report an issue'
            ),
          ]),
        ]),
      'not-found': () =>
        h('div', { class: 'ck-not-found' }, [
          h('img', {
            class: 'ck-nf-logo',
            src: withBase('/logo.svg'),
            alt: '',
            width: 56,
            height: 56,
          }),
          h('p', { class: 'ck-nf-code' }, '404'),
          h('h1', { class: 'ck-nf-title' }, 'Page not found'),
          h(
            'p',
            { class: 'ck-nf-lead' },
            'That URL does not match a guide, showcase game, or API reference page.'
          ),
          h('div', { class: 'ck-nf-actions' }, [
            h('a', { class: 'ck-nf-btn primary', href: withBase('/guide/quickstart') }, 'Read Quickstart'),
            h('a', { class: 'ck-nf-btn', href: withBase('/showcase/') }, 'Browse Showcase'),
            h('a', { class: 'ck-nf-btn', href: withBase('/') }, 'Back to Home'),
          ]),
        ]),
      'layout-bottom': () => h(BrowserPlayModal),
    })
  },
  enhanceApp({ app }) {
    app.component('FoleySoundboard', FoleySoundboard)
    app.component('BrowserPlayLauncher', BrowserPlayLauncher)
    app.component('ControllerStrip', ControllerStrip)
    app.component('PadDesigner', PadDesigner)
    app.component('ShowcaseMedia', ShowcaseMedia)
  },
} satisfies Theme
