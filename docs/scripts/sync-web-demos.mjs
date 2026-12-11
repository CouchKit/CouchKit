import { cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = dirname(fileURLToPath(import.meta.url))
const repoRoot = resolve(__dirname, '..', '..')
const examplesDir = resolve(repoRoot, 'Examples')
const outDir = resolve(__dirname, '..', 'public', 'play')
const phoneSdkSrc = resolve(repoRoot, 'Sources', 'CouchKit', 'Resources', 'couchkit-phone.js')
const phoneSdkDest = resolve(__dirname, '..', 'public', 'couchkit-phone.js')

const GAMES = [
  { id: 'CouchPoker', entry: 'game.ts', extra: [] },
  { id: 'Tsumiki', entry: 'game.js', extra: [] },
  { id: 'CouchWords', entry: 'game.ts', extra: ['words.txt'] },
  { id: 'CouchSudoku', entry: 'game.ts', extra: [] },
  { id: 'CouchShowcase', entry: 'game.ts', extra: [] },
]

function stripTsToClassicJs(tsSource, filename) {
  let stripped
  if (typeof stripTypeScriptTypes === 'function') {
    stripped = stripTypeScriptTypes(tsSource, { mode: 'strip' })
  } else {
    throw new Error(`Node >= 22.6 with module.stripTypeScriptTypes is required to strip ${filename}`)
  }
  // Remove standalone `export {};` scope markers so classic <script> tags execute cleanly in browsers.
  return stripped.replace(/^\s*export\s*\{\s*\}\s*;?/gm, (m) => ' '.repeat(m.length))
}

rmSync(outDir, { recursive: true, force: true })
mkdirSync(outDir, { recursive: true })

const playerHtml = resolve(examplesDir, 'web-play.html')
if (!existsSync(playerHtml)) {
  throw new Error(`Missing browser player at ${playerHtml}`)
}
cpSync(playerHtml, resolve(outDir, 'index.html'))

const padHostHtml = resolve(examplesDir, 'web-pad-host.html')
if (!existsSync(padHostHtml)) {
  throw new Error(`Missing companion pad host at ${padHostHtml}`)
}
cpSync(padHostHtml, resolve(outDir, 'pad-host.html'))

for (const game of GAMES) {
  const destGameDir = resolve(outDir, game.id)
  mkdirSync(destGameDir, { recursive: true })

  const entryPath = resolve(examplesDir, game.id, game.entry)
  const jsFallbackPath = resolve(examplesDir, game.id, 'game.js')
  if (existsSync(entryPath)) {
    if (game.entry.endsWith('.ts')) {
      const raw = readFileSync(entryPath, 'utf8')
      const js = stripTsToClassicJs(raw, `${game.id}/${game.entry}`)
      writeFileSync(resolve(destGameDir, 'game.js'), js, 'utf8')
    } else {
      cpSync(entryPath, resolve(destGameDir, 'game.js'))
    }
  } else if (existsSync(jsFallbackPath)) {
    cpSync(jsFallbackPath, resolve(destGameDir, 'game.js'))
  } else {
    throw new Error(`Missing required showcase entry: ${entryPath}`)
  }

  for (const file of game.extra) {
    const src = resolve(examplesDir, game.id, file)
    if (!existsSync(src)) {
      throw new Error(`Missing required showcase asset: ${src}`)
    }
    cpSync(src, resolve(destGameDir, file))
  }
}

if (!existsSync(phoneSdkSrc)) {
  throw new Error(`Missing CouchKit phone runtime at ${phoneSdkSrc}`)
}
cpSync(phoneSdkSrc, phoneSdkDest)

console.log(`[sync-web-demos] Synced ${GAMES.length} browser demos into docs/public/play/ and couchkit-phone.js into docs/public/`)
