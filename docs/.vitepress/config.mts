import { defineConfig } from 'vitepress'
import { taskListsPlugin } from './markdownTaskLists'

const rawBase = process.env.DOCS_BASE ?? '/'
const BASE = rawBase.endsWith('/') ? rawBase : `${rawBase}/`
const SITE_ORIGIN = 'https://couchkit.github.io'
const SITE_URL = `${SITE_ORIGIN}${BASE}`

const PAGE_DESCRIPTIONS: Record<string, string> = {
  'guide/index.md':
    'What CouchKit is, which Apple TV games and apps it fits best, and what runs on the TV versus connected phones.',
  'guide/quickstart.md':
    'Clone CouchKit, preview an example on your Mac with phone QR join, write your first game.ts, and deploy to Apple TV.',
  'guide/ai-agents.md':
    'Use llms.txt, CouchKit agent skills, one-command game scaffolding, and couchkit-harness --json visual verification with AI coding agents.',
  'guide/live-reload.md':
    'Hot-reload game.ts or game.js on save in couchkit-preview --watch while connected phone controllers keep their seats.',
  'guide/apple-tv-setup.md':
    'Pair Xcode 15+ wirelessly with Apple TV, sign with a free Personal Team, and troubleshoot Wi-Fi controller discovery.',
  'guide/controllers.md':
    'Read Bluetooth gamepads, the Siri Remote, and Wi-Fi phones through navigator.getGamepads(), and build custom phone UIs with setPadLayout() or setPadHTML().',
  'guide/secure-transports.md':
    'Stay LAN-only by default, opt into relay or localTls transports with CouchKit.configure(), and enforce widget secureContext requirements loudly.',
  'guide/audio-and-foley.md':
    'Synthesize tactile foley presets, tones, noise, and procedural background music in CouchAudioEngine with zero audio asset files.',
  'guide/rendering-and-perf.md':
    'Hit 60 fps at 1280x720 on Apple TV with CouchCanvasEngine, sprite caching, dirty regions, and CI frame-budget gates.',
  'guide/saves-and-game-center.md':
    'Persist saves and player profiles with localStorage, optional iCloud key-value sync, pre-game lobbies, and Game Center.',
  'guide/3d.md':
    'Experimental opt-in WebGL 1.0 / 2.0 3D rendering via CouchKit3D (CanvasNative) underneath a 2D Canvas HUD.',
  'guide/testing-on-apple-tv.md':
    'Run the Apple TV device test kit: golden frames against a browser reference, perf A/B against main, memory soaks and sanitizers, with one command; and collect a scrubbed diagnostic bundle for an Apple TV issue.',
  'guide/security-and-fit.md':
    'LAN trust model for CouchPadServer, seat tokens, payload caps, and the tvOS App Store review checklist.',
  'showcase/index.md':
    'TV and phone motion previews, browser demos, and architectural case studies of five games built with CouchKit.',
  'showcase/card-night.md':
    'Texas Hold’em, Blackjack, and Gin Rummy on one Apple TV table with private hold-to-peek phone cards, procedural audio, and lobby seating.',
  'showcase/tsumiki.md':
    'Modern and classic block-stacking for 1–2 players with Focus Mode, reactive pentatonic music, and frame-exact 60 Hz classic rules.',
  'showcase/couch-words.md':
    '1–4 player crossword board game with private phone tile racks, asynchronous rack planning, and dictionary validation.',
  'showcase/couch-sudoku.md':
    'Couch co-op Sudoku puzzle with simultaneous multi-cursor editing, note pencil marks, and procedural chimes.',
  'showcase/couch-showcase.md':
    'Interactive four-page CouchKit tour and real-hardware stress lab: Canvas2D & filter gallery, live phone pad switcher, foley soundboard, and Sprite BunnyMark.',
  'reference/js-api.md':
    'Complete API reference for the CouchKit Apple TV JavaScript runtime, CouchKit.* namespace, JSON pad layouts, and CouchPhone SDK.',
  'reference/configuration.md':
    'Swift configuration reference for CouchCanvasConfig, CouchMetalCanvasConfig, CouchPadConfig, CouchPadTransport, CouchMicroNavTuning, Couch3DSurfaceConfig, and diagnostic environment variables.',
  'reference/wire-protocol.md':
    'HTTP endpoints, WebSocket framing, seat token lifecycle, and JSON message schemas for CouchPadServer on port 7742.',
  'reference/cli-and-ci.md':
    'Command-line flags and exit codes for couchkit-preview (macOS live preview) and couchkit-harness (headless CI frame-budget runner).',
  'architecture.md':
    'Internal architecture of CouchKit across JavaScriptCore, Metal and CoreGraphics Canvas2D, AVAudioEngine, and Network.framework.',
}

const referenceSidebar = [
  {
    text: 'Reference',
    items: [
      { text: 'JavaScript & TypeScript API', link: '/reference/js-api' },
      { text: 'Configuration', link: '/reference/configuration' },
      { text: 'Wire Protocol', link: '/reference/wire-protocol' },
      { text: 'CLI & CI', link: '/reference/cli-and-ci' },
      { text: 'Architecture', link: '/architecture' },
    ],
  },
]

export default defineConfig({
  title: 'CouchKit',
  description:
    'Build Apple TV games in JavaScript and TypeScript with Canvas2D or WebGL, Bluetooth gamepads, and custom Wi-Fi phone controllers for up to 16 players.',
  base: BASE,
  lang: 'en-US',
  cleanUrls: true,
  lastUpdated: false,
  sitemap: { hostname: SITE_URL },
  srcExclude: ['**/node_modules/**'],

  markdown: {
    theme: {
      light: 'github-light',
      dark: 'github-dark-default',
    },
    config(md) {
      md.use(taskListsPlugin)
    },
  },

  head: [
    ['link', { rel: 'icon', type: 'image/svg+xml', href: `${BASE}favicon.svg` }],
    ['link', { rel: 'apple-touch-icon', href: `${BASE}images/couchkit-logo-1024.png` }],
    ['meta', { property: 'og:type', content: 'website' }],
    ['meta', { property: 'og:site_name', content: 'CouchKit' }],
    ['meta', { property: 'og:image', content: `${SITE_URL}images/og.png` }],
    ['meta', { property: 'og:image:type', content: 'image/png' }],
    ['meta', { property: 'og:image:width', content: '1200' }],
    ['meta', { property: 'og:image:height', content: '630' }],
    [
      'meta',
      {
        property: 'og:image:alt',
        content:
          'CouchKit Couch Pad logo — Multiplayer Apple TV games in JavaScript. Phones are the controllers.',
      },
    ],
    ['meta', { name: 'twitter:card', content: 'summary_large_image' }],
  ],

  transformPageData(pageData) {
    const mapped = PAGE_DESCRIPTIONS[pageData.relativePath]
    if (!pageData.frontmatter?.description && mapped) {
      pageData.description = mapped
    }

    const isHome = pageData.relativePath === 'index.md'
    const homeTitle = 'CouchKit — Build Apple TV Games in TypeScript & JavaScript'
    if (isHome) {
      pageData.title = homeTitle
      pageData.titleTemplate = false
    }
    const ogTitle = isHome ? homeTitle : `${pageData.title || 'Docs'} | CouchKit`
    const defaultDesc =
      'Run JavaScript and TypeScript games natively on Apple TV with Canvas2D or WebGL. Play with paired Bluetooth gamepads or custom phone controllers over Wi-Fi.'
    const ogDesc =
      (typeof pageData.frontmatter?.description === 'string' && pageData.frontmatter.description.trim()) ||
      (typeof pageData.description === 'string' && pageData.description.trim()) ||
      mapped ||
      defaultDesc
    const cleanPath = pageData.relativePath
      .replace(/(^|\/)index\.md$/, '$1')
      .replace(/\.md$/, '')
    const canonicalUrl = `${SITE_ORIGIN}/${cleanPath}`

    const managedOgProps = new Set(['og:title', 'og:description', 'og:url'])
    const existingHead = Array.isArray(pageData.frontmatter.head) ? pageData.frontmatter.head : []
    pageData.frontmatter.head = existingHead.filter((entry) => {
      if (!Array.isArray(entry)) return true
      const [tag, attrs] = entry
      if (tag === 'link' && attrs?.rel === 'canonical') return false
      if (tag === 'meta' && typeof attrs?.property === 'string' && managedOgProps.has(attrs.property)) return false
      return true
    })

    if (!pageData.isNotFound) {
      pageData.frontmatter.head.push(['link', { rel: 'canonical', href: canonicalUrl }])
    }
    pageData.frontmatter.head.push(
      ['meta', { property: 'og:title', content: ogTitle }],
      ['meta', { property: 'og:description', content: ogDesc }],
      ['meta', { property: 'og:url', content: canonicalUrl }]
    )
  },

  transformHead({ pageData }) {
    if (!pageData.isNotFound) return []
    return [
      ['meta', { property: 'og:title', content: '404 | CouchKit' }],
      [
        'meta',
        {
          property: 'og:description',
          content:
            'Build Apple TV games and apps in JavaScript and TypeScript with Bluetooth gamepads and custom Wi-Fi phone controllers.',
        },
      ],
      ['meta', { property: 'og:url', content: SITE_URL }],
    ]
  },

  themeConfig: {
    logo: { light: '/logo-light.svg', dark: '/logo-dark.svg', alt: 'CouchKit' },
    nav: [
      { text: 'Guide', link: '/guide/', activeMatch: '^/guide/' },
      { text: 'Showcase', link: '/showcase/', activeMatch: '^/showcase/' },
      { text: 'Designer', link: '/pad-designer', activeMatch: '^/pad-designer' },
      { text: 'Reference', link: '/reference/js-api', activeMatch: '^/(reference/|architecture)' },
    ],

    socialLinks: [
      { icon: 'github', link: 'https://github.com/CouchKit/CouchKit' },
    ],

    sidebar: {
      '/guide/': [
        {
          text: 'Guide',
          items: [
            { text: 'What is CouchKit', link: '/guide/' },
            { text: 'Quickstart', link: '/guide/quickstart' },
            { text: 'Building with AI Agents', link: '/guide/ai-agents' },
            { text: 'Live Reload & Dev Loop', link: '/guide/live-reload' },
            { text: 'Apple TV Setup', link: '/guide/apple-tv-setup' },
            { text: 'Gamepads & Phone Controllers', link: '/guide/controllers' },
            { text: 'Secure Transports', link: '/guide/secure-transports' },
            { text: 'Audio & Foley', link: '/guide/audio-and-foley' },
            { text: 'Rendering & Performance', link: '/guide/rendering-and-perf' },
            { text: 'Saves, Profiles & Game Center', link: '/guide/saves-and-game-center' },
            { text: '3D with CouchKit3D (Experimental)', link: '/guide/3d' },
            { text: 'Testing on Apple TV', link: '/guide/testing-on-apple-tv' },
            { text: 'Security & App Store Review', link: '/guide/security-and-fit' },
          ],
        },
      ],
      '/showcase/': [
        {
          text: 'Showcase',
          items: [
            { text: 'All Games', link: '/showcase/' },
            { text: 'Card Night', link: '/showcase/card-night' },
            { text: 'Tsumiki', link: '/showcase/tsumiki' },
            { text: 'CouchWords', link: '/showcase/couch-words' },
            { text: 'CouchSudoku', link: '/showcase/couch-sudoku' },
            { text: 'CouchShowcase', link: '/showcase/couch-showcase' },
          ],
        },
      ],
      '/reference/': referenceSidebar,
      '/architecture': referenceSidebar,
    },

    editLink: {
      pattern: 'https://github.com/CouchKit/CouchKit/edit/main/docs/:path',
      text: 'Edit this page on GitHub',
    },

    search: { provider: 'local' },

    outline: { level: [2, 3], label: 'On this page' },

    docFooter: { prev: 'Previous', next: 'Next' },

    footer: {
      message:
        'Released under the <a href="https://github.com/CouchKit/CouchKit/blob/main/LICENSE">MIT License</a> · tvOS 15+ · macOS 13+',
      copyright: 'Copyright © 2026 CouchKit Contributors',
    },
  },
})
