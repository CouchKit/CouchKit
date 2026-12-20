import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = dirname(fileURLToPath(import.meta.url))
const docsDir = resolve(__dirname, '..')
const repoRoot = resolve(docsDir, '..')
const publicDir = resolve(docsDir, 'public')

const rawBase = process.env.DOCS_BASE ?? '/'
const BASE = rawBase.endsWith('/') ? rawBase : `${rawBase}/`
const SITE_URL = `https://couchkit.github.io${BASE}`

function readOrEmpty(absPath) {
  return existsSync(absPath) ? readFileSync(absPath, 'utf8').trim() : ''
}

function stripFrontmatter(md) {
  return md.replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n*/, '').trim()
}

mkdirSync(publicDir, { recursive: true })

const llmsIndex = `# CouchKit

> Build native Apple TV (tvOS 15+) and macOS (13+) games in TypeScript and JavaScript with Bluetooth gamepads, custom Wi-Fi phone controllers (up to 16 players), procedural audio, live reload, and headless CI checks.

- Full single-file SDK + types + recipes for agents: ${SITE_URL}llms-full.txt
- GitHub repository: https://github.com/CouchKit/CouchKit

## Guides
- [What is CouchKit](${SITE_URL}guide/): Overview, TV vs. phone responsibilities, genre fit
- [Quickstart](${SITE_URL}guide/quickstart): No-build game.ts, Mac live preview, phone QR join, Apple TV deploy
- [Building with AI Agents](${SITE_URL}guide/ai-agents): llms.txt, skills, scaffolding, headless PNG & budget self-checks
- [Live Reload & Dev Loop](${SITE_URL}guide/live-reload): couchkit-preview --watch, rollback on syntax errors, phone reconnects
- [Apple TV Setup](${SITE_URL}guide/apple-tv-setup): Wireless Xcode 15+ pairing, free Personal Team (Apple Account) signing, LAN troubleshooting
- [Gamepads & Phone Controllers](${SITE_URL}guide/controllers): Bluetooth gamepads, Siri Remote, custom phone UIs (setPadLayout, setPadHTML), lobbies, private hands, guarded occupant sends
- [Secure Transports](${SITE_URL}guide/secure-transports): Opt-in relay and localTls transports via CouchKit.configure(), widget secureContext requirements, loud failures, and explicit fallbacks
- [Audio & Foley](${SITE_URL}guide/audio-and-foley): Procedural foley presets, tones, auto-ducking, lounge loop
- [Rendering & Performance](${SITE_URL}guide/rendering-and-perf): 1280x720 Canvas2D, sprite caching, 60 fps frame budgets
- [Saves, Profiles & Game Center](${SITE_URL}guide/saves-and-game-center): localStorage, iCloud KVS, selfies, leaderboards
- [3D with CouchKit3D (Experimental)](${SITE_URL}guide/3d): Opt-in WebGL 1/2 layer under Canvas2D HUD
- [Testing on Apple TV](${SITE_URL}guide/testing-on-apple-tv): Real-TV golden frames, perf A/B, 4-phone pad load, memory soak, and issue bundles
- [Security & App Store Review](${SITE_URL}guide/security-and-fit): LAN trust model, ceilings, App Review checklist

## Reference
- [JavaScript & TypeScript API](${SITE_URL}reference/js-api): Complete CouchKit.* and CouchPhone.* reference
- [Swift Configuration](${SITE_URL}reference/configuration): CouchCanvasConfig, CouchMetalCanvasConfig, CouchPadConfig, CouchPadTransport, CouchMicroNavTuning, Couch3DSurfaceConfig, and diagnostic environment variables
- [Wire Protocol](${SITE_URL}reference/wire-protocol): HTTP endpoints, WebSocket frames, seat tokens
- [CLI & CI](${SITE_URL}reference/cli-and-ci): couchkit-preview, couchkit-harness (--check-ts, --strip-ts, --print-types, --json), scripts/verify
- [Architecture](${SITE_URL}architecture): Swift, JavaScriptCore, Metal + CoreGraphics Canvas2D, AVAudioEngine, Network.framework

## Agent Skills & Templates (in repo)
- AGENTS.md: Repo map, verification commands, tvOS/Canvas2D invariants
- skills/couchkit-game/SKILL.md: End-to-end game creation and visual self-verification workflow
- skills/couchkit-phone-ui/SKILL.md: Phone layouts, custom HTML pads, guarded private sends
- scripts/verify: Single verification entrypoint (fast inner loop and --full pre-push suite)
- scripts/new-game.sh: One-command starter generator (arcade, dual-stick, cards, custom-html)
- Sources/CouchKit/Resources/couchkit.d.ts: TV runtime TypeScript declarations
- Sources/CouchKit/Resources/couchkit-phone.d.ts: Phone browser SDK TypeScript declarations
`

const sections = [
  ['Repo Agent Guide (AGENTS.md)', readOrEmpty(resolve(repoRoot, 'AGENTS.md'))],
  ['Skill: couchkit-game', stripFrontmatter(readOrEmpty(resolve(repoRoot, 'skills/couchkit-game/SKILL.md')))],
  ['Skill: couchkit-phone-ui', stripFrontmatter(readOrEmpty(resolve(repoRoot, 'skills/couchkit-phone-ui/SKILL.md')))],
  ['Quickstart Guide', stripFrontmatter(readOrEmpty(resolve(docsDir, 'guide/quickstart.md')))],
  ['Gamepads & Phone Controllers Guide', stripFrontmatter(readOrEmpty(resolve(docsDir, 'guide/controllers.md')))],
  ['Secure Transports Guide', stripFrontmatter(readOrEmpty(resolve(docsDir, 'guide/secure-transports.md')))],
  ['Audio & Foley Guide', stripFrontmatter(readOrEmpty(resolve(docsDir, 'guide/audio-and-foley.md')))],
  ['Rendering & Performance Guide', stripFrontmatter(readOrEmpty(resolve(docsDir, 'guide/rendering-and-perf.md')))],
  ['3D with CouchKit3D Guide', stripFrontmatter(readOrEmpty(resolve(docsDir, 'guide/3d.md')))],
  ['Testing on Apple TV Guide', stripFrontmatter(readOrEmpty(resolve(docsDir, 'guide/testing-on-apple-tv.md')))],
  ['CLI & CI Reference', stripFrontmatter(readOrEmpty(resolve(docsDir, 'reference/cli-and-ci.md')))],
  ['Swift Configuration Reference', stripFrontmatter(readOrEmpty(resolve(docsDir, 'reference/configuration.md')))],
  ['JavaScript & TypeScript API Reference', stripFrontmatter(readOrEmpty(resolve(docsDir, 'reference/js-api.md')))],
  ['Ambient Types: couchkit.d.ts', '```ts\n' + readOrEmpty(resolve(repoRoot, 'Sources/CouchKit/Resources/couchkit.d.ts')) + '\n```'],
  ['Ambient Types: couchkit-phone.d.ts', '```ts\n' + readOrEmpty(resolve(repoRoot, 'Sources/CouchKit/Resources/couchkit-phone.d.ts')) + '\n```'],
]

const llmsFull = [
  '# CouchKit — Full Agent Context',
  '',
  `Generated from the CouchKit repository for single-fetch AI agent consumption. Site: ${SITE_URL}`,
  '',
  ...sections
    .filter(([, body]) => body.length > 0)
    .flatMap(([heading, body]) => [`---`, '', `## ${heading}`, '', body, '']),
].join('\n')

writeFileSync(resolve(publicDir, 'llms.txt'), llmsIndex)
writeFileSync(resolve(publicDir, 'llms-full.txt'), llmsFull)

console.log(
  `[generate-llms] Wrote docs/public/llms.txt (${llmsIndex.length} B) and docs/public/llms-full.txt (${(llmsFull.length / 1024).toFixed(1)} KB)`
)
