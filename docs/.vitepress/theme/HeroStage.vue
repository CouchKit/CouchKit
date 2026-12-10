<script setup lang="ts">
import { ref, computed, onMounted, onUnmounted } from 'vue'
import { withBase } from 'vitepress'
import { openBrowserPlay } from './browser-play-state'

type Mode = 'poker' | 'words' | 'sudoku'
type AvatarKey = 'ada' | 'maya' | 'milo' | 'cleo'

const stageRoot = ref<HTMLElement | null>(null)
const screenEl = ref<HTMLElement | null>(null)
const tvCanvas = ref<HTMLCanvasElement | null>(null)
const mode = ref<Mode>('poker')
const teleHint = ref('Tap phone controls ↓')
const paused = ref(false)

const avatarImgs: Record<AvatarKey, HTMLImageElement | null> = {
  ada: null,
  maya: null,
  milo: null,
  cleo: null,
}

const LOGICAL_W = 480
const LOGICAL_H = 270

// --- 1. Card Night (CouchPoker) state ---
const peekOn = ref(true)
let pokerPot = 180
let pokerAdaBet = 'Your turn · Pot $180'
let riverDealt = false
let pulsePhase = 0

// --- 2. CouchWords state ---
interface RackTile {
  id: number
  ch: string
  pts: number
}
const rack = ref<RackTile[]>([
  { id: 1, ch: 'G', pts: 2 },
  { id: 2, ch: 'A', pts: 1 },
  { id: 3, ch: 'M', pts: 3 },
  { id: 4, ch: 'E', pts: 1 },
  { id: 5, ch: 'S', pts: 1 },
  { id: 6, ch: 'K', pts: 5 },
])
const selectedTileIdx = ref<number | null>(null)
const wordPlayed = ref(false)
let adaWordsScore = 58

// --- 3. CouchSudoku state ---
// 6x6 visible focal sub-board / 9x9 crisp board
const SUDOKU_GIVEN: number[][] = [
  [5, 3, 0, 0, 7, 0, 0, 1, 2],
  [6, 0, 0, 1, 9, 5, 0, 0, 8],
  [0, 9, 8, 0, 0, 0, 0, 6, 0],
  [8, 0, 0, 0, 6, 0, 0, 0, 3],
  [4, 0, 0, 8, 0, 3, 0, 0, 1],
  [7, 0, 0, 0, 2, 0, 0, 0, 6],
  [0, 6, 0, 0, 0, 0, 2, 8, 0],
  [0, 0, 0, 4, 1, 9, 0, 0, 5],
  [3, 4, 5, 0, 8, 0, 0, 7, 9],
]
const SUDOKU_SOL: number[][] = [
  [5, 3, 4, 6, 7, 8, 9, 1, 2],
  [6, 7, 2, 1, 9, 5, 3, 4, 8],
  [1, 9, 8, 3, 4, 2, 5, 6, 7],
  [8, 5, 9, 7, 6, 1, 4, 2, 3],
  [4, 2, 6, 8, 5, 3, 7, 9, 1],
  [7, 1, 3, 9, 2, 4, 8, 5, 6],
  [9, 6, 1, 5, 3, 7, 2, 8, 4],
  [2, 8, 7, 4, 1, 9, 6, 3, 5],
  [3, 4, 5, 2, 8, 6, 1, 7, 9],
]
const playerEntries: Record<string, number> = {
  '0,2': 4,
  '1,1': 7,
  '4,4': 5,
}
const p1Cursor = ref<{ r: number; c: number }>({ r: 0, c: 3 })
let p2Cursor = { r: 6, c: 2 }
const P2_PATH = [
  { r: 6, c: 2 },
  { r: 6, c: 3 },
  { r: 6, c: 5 },
  { r: 5, c: 3 },
  { r: 3, c: 3 },
]
let p2Step = 0

const activeMeta = computed(() => {
  if (mode.value === 'poker') {
    return { title: 'Card Night', gameId: 'CouchPoker', link: '/showcase/card-night', badge: 'PRIVATE HAND' }
  }
  if (mode.value === 'words') {
    return { title: 'CouchWords', gameId: 'CouchWords', link: '/showcase/couch-words', badge: 'PRIVATE RACK' }
  }
  return { title: 'CouchSudoku', gameId: 'CouchSudoku', link: '/showcase/couch-sudoku', badge: 'CO-OP KEYPAD' }
})

let timerId: ReturnType<typeof setInterval> | null = null
let resizeObs: ResizeObserver | null = null
let intersectObs: IntersectionObserver | null = null
let mql: MediaQueryList | null = null
let mqlHandler: ((e: MediaQueryListEvent) => void) | null = null
let isVisible = true

function launchRealGame(ev: MouseEvent) {
  openBrowserPlay({
    game: activeMeta.value.gameId,
    title: activeMeta.value.title,
    opener: ev.currentTarget as HTMLElement | null,
  })
}

function togglePeek() {
  peekOn.value = !peekOn.value
  teleHint.value = peekOn.value ? 'Only you can see these' : 'Cards hidden on phone'
  render()
}

function pokerAct(act: 'FOLD' | 'CALL $40' | 'RAISE $100') {
  if (act === 'FOLD') {
    pokerPot = 180
    riverDealt = false
    pokerAdaBet = 'Ada folded · new hand'
    teleHint.value = 'Folded — new hand'
  } else if (act === 'CALL $40') {
    pokerPot += 40
    riverDealt = true
    pokerAdaBet = `Ada called $40 · River A♦`
    teleHint.value = `Called $40 · Pot $${pokerPot}`
  } else {
    pokerPot += 100
    riverDealt = true
    pokerAdaBet = `Ada raised $100 · River A♦`
    teleHint.value = `Raised $100 · Pot $${pokerPot}`
  }
  render()
}

function tapRackTile(idx: number) {
  if (selectedTileIdx.value === null) {
    selectedTileIdx.value = idx
    teleHint.value = `Selected '${rack.value[idx].ch}' — tap another tile to swap`
  } else if (selectedTileIdx.value === idx) {
    selectedTileIdx.value = null
    teleHint.value = 'Tile deselected'
  } else {
    const copy = rack.value.slice()
    const tmp = copy[selectedTileIdx.value]
    copy[selectedTileIdx.value] = copy[idx]
    copy[idx] = tmp
    rack.value = copy
    selectedTileIdx.value = null
    teleHint.value = 'Reordered private phone rack'
  }
}

function shuffleRack() {
  const copy = rack.value.slice()
  for (let i = copy.length - 1; i > 0; i--) {
    const j = (i + 2) % (i + 1)
    const tmp = copy[i]
    copy[i] = copy[j]
    copy[j] = tmp
  }
  // Ensure deterministic visible change
  copy.push(copy.shift()!)
  rack.value = copy
  selectedTileIdx.value = null
  teleHint.value = 'Shuffled private rack on phone'
}

function togglePlayWord() {
  if (!wordPlayed.value) {
    wordPlayed.value = true
    adaWordsScore = 76
    teleHint.value = 'Played GAMES for 18 points'
  } else {
    wordPlayed.value = false
    adaWordsScore = 58
    teleHint.value = 'Reset turn — ready to play word'
  }
  render()
}

function sudokuEnter(num: number) {
  const { r, c } = p1Cursor.value
  const key = `${r},${c}`
  if (num === 0) {
    delete playerEntries[key]
    teleHint.value = 'Cleared cell'
  } else {
    playerEntries[key] = num
    const right = SUDOKU_SOL[r][c] === num
    teleHint.value = right ? `Placed ${num} ✓ — nice!` : `Placed ${num} (try ${SUDOKU_SOL[r][c]})`
    if (right) {
      // Advance P1 cursor to next open cell
      for (let step = 1; step <= 81; step++) {
        const idx = (r * 9 + c + step) % 81
        const nr = Math.floor(idx / 9)
        const nc = idx % 9
        if (SUDOKU_GIVEN[nr][nc] === 0 && !playerEntries[`${nr},${nc}`]) {
          p1Cursor.value = { r: nr, c: nc }
          break
        }
      }
    }
  }
  render()
}

function switchMode(m: Mode) {
  mode.value = m
  teleHint.value =
    m === 'poker'
      ? 'Tap cards to peek or bet ↓'
      : m === 'words'
        ? 'Swap rack tiles or play word ↓'
        : 'Tap 1–9 to fill cell on TV ↓'
  render()
}

function syncCanvasBackingStore(): void {
  const canvas = tvCanvas.value
  const host = screenEl.value
  if (!canvas || !host) return
  const rect = host.getBoundingClientRect()
  if (rect.width < 20 || rect.height < 20) return
  const dpr = Math.min(window.devicePixelRatio || 1, 3)
  const nextW = Math.max(LOGICAL_W, Math.round(rect.width * dpr))
  const nextH = Math.max(LOGICAL_H, Math.round(rect.height * dpr))
  if (canvas.width !== nextW || canvas.height !== nextH) {
    canvas.width = nextW
    canvas.height = nextH
  }
}

function drawQRCard(ctx: CanvasRenderingContext2D, x: number, y: number, darkTheme = true) {
  ctx.save()
  ctx.fillStyle = darkTheme ? 'rgba(12, 19, 33, 0.92)' : 'rgba(28, 20, 15, 0.92)'
  ctx.strokeStyle = 'rgba(124, 240, 200, 0.38)'
  ctx.lineWidth = 1
  ctx.beginPath()
  ctx.roundRect(x, y, 118, 38, 7)
  ctx.fill()
  ctx.stroke()

  // Crisp high-contrast mini QR
  ctx.fillStyle = '#ffffff'
  ctx.beginPath()
  ctx.roundRect(x + 6, y + 6, 26, 26, 3)
  ctx.fill()
  ctx.fillStyle = '#0b111e'
  ctx.fillRect(x + 9, y + 9, 7, 7)
  ctx.fillRect(x + 22, y + 9, 7, 7)
  ctx.fillRect(x + 9, y + 22, 7, 7)
  ctx.fillStyle = '#ffffff'
  ctx.fillRect(x + 11, y + 11, 3, 3)
  ctx.fillRect(x + 24, y + 11, 3, 3)
  ctx.fillRect(x + 11, y + 24, 3, 3)
  ctx.fillStyle = '#0b111e'
  ctx.fillRect(x + 18, y + 18, 3, 3)
  ctx.fillRect(x + 23, y + 19, 4, 3)
  ctx.fillRect(x + 18, y + 24, 6, 3)

  ctx.fillStyle = '#7cf0c8'
  ctx.font = '700 9px -apple-system, BlinkMacSystemFont, sans-serif'
  ctx.textAlign = 'left'
  ctx.fillText('JOIN ON PHONE', x + 37, y + 18)
  ctx.fillStyle = '#cbd5e1'
  ctx.font = '600 9px ui-monospace, SFMono-Regular, monospace'
  ctx.fillText('Wi-Fi · no app', x + 37, y + 30)
  ctx.restore()
}

function drawAvatarDisc(
  ctx: CanvasRenderingContext2D,
  cx: number,
  cy: number,
  r: number,
  key: AvatarKey,
  accent: string,
  initial: string
) {
  const img = avatarImgs[key]
  ctx.save()
  if (img && img.complete && img.naturalWidth > 0) {
    ctx.beginPath()
    ctx.arc(cx, cy, r, 0, Math.PI * 2)
    ctx.closePath()
    ctx.clip()
    ctx.drawImage(img, cx - r, cy - r, r * 2, r * 2)
    ctx.restore()

    ctx.save()
    ctx.strokeStyle = accent
    ctx.lineWidth = 1.5
    ctx.beginPath()
    ctx.arc(cx, cy, r, 0, Math.PI * 2)
    ctx.stroke()
    ctx.restore()
    return
  }
  ctx.fillStyle = accent
  ctx.beginPath()
  ctx.arc(cx, cy, r, 0, Math.PI * 2)
  ctx.fill()
  ctx.fillStyle = '#09111c'
  ctx.font = `800 ${Math.max(8, Math.round(r * 0.95))}px -apple-system, BlinkMacSystemFont, sans-serif`
  ctx.textAlign = 'center'
  ctx.fillText(initial, cx, cy + 3)
  ctx.restore()
}

function drawPokerSeat(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  avatarKey: AvatarKey,
  name: string,
  chips: string,
  accent: string,
  activeSeat = false
) {
  ctx.save()
  if (activeSeat) {
    const glow = 0.45 + 0.35 * Math.sin(pulsePhase)
    ctx.strokeStyle = `rgba(124, 240, 200, ${glow.toFixed(2)})`
    ctx.lineWidth = 2.2
    ctx.beginPath()
    ctx.roundRect(x - 43, y - 17, 86, 34, 17)
    ctx.stroke()
  }
  ctx.fillStyle = 'rgba(14, 21, 29, 0.94)'
  ctx.strokeStyle = activeSeat ? '#7cf0c8' : 'rgba(255, 255, 255, 0.18)'
  ctx.lineWidth = 1.2
  ctx.beginPath()
  ctx.roundRect(x - 40, y - 15, 80, 30, 15)
  ctx.fill()
  ctx.stroke()

  // Selfie avatar circle
  drawAvatarDisc(ctx, x - 24, y, 11.5, avatarKey, accent, name[0])

  // Name + stack
  ctx.fillStyle = '#f8fafc'
  ctx.font = '700 9.5px -apple-system, BlinkMacSystemFont, sans-serif'
  ctx.textAlign = 'left'
  ctx.fillText(name, x - 9, y - 2)
  ctx.fillStyle = '#f5d365'
  ctx.font = '700 9px ui-monospace, SFMono-Regular, monospace'
  ctx.fillText(chips, x - 9, y + 9)
  ctx.restore()
}

function drawPokerScene(ctx: CanvasRenderingContext2D) {
  // Warm lounge background matching real Card Night
  const bg = ctx.createRadialGradient(208, 125, 18, 208, 135, 290)
  bg.addColorStop(0, '#231c16')
  bg.addColorStop(1, '#090c12')
  ctx.fillStyle = bg
  ctx.fillRect(0, 0, LOGICAL_W, LOGICAL_H)

  // Header title
  ctx.fillStyle = '#d6b26a'
  ctx.font = '800 10px -apple-system, BlinkMacSystemFont, sans-serif'
  ctx.textAlign = 'left'
  ctx.fillText('CARD NIGHT  ·  TEXAS HOLD’EM', 18, 22)

  drawQRCard(ctx, 346, 10, true)

  // Mahogany outer rail
  const cx = 198
  const cy = 142
  ctx.fillStyle = '#3c2416'
  ctx.strokeStyle = '#6e472b'
  ctx.lineWidth = 2
  ctx.beginPath()
  ctx.ellipse(cx, cy, 168, 94, 0, 0, Math.PI * 2)
  ctx.fill()
  ctx.stroke()

  // Emerald baize felt with spotlight gradient
  const felt = ctx.createRadialGradient(cx, cy - 12, 12, cx, cy, 160)
  felt.addColorStop(0, '#1f6b4e')
  felt.addColorStop(1, '#0f3a2a')
  ctx.fillStyle = felt
  ctx.strokeStyle = '#d4af63'
  ctx.lineWidth = 1.6
  ctx.beginPath()
  ctx.ellipse(cx, cy, 152, 80, 0, 0, Math.PI * 2)
  ctx.fill()
  ctx.stroke()

  // Pot pill + chip dots
  ctx.fillStyle = 'rgba(9, 20, 16, 0.72)'
  ctx.strokeStyle = 'rgba(245, 211, 101, 0.45)'
  ctx.lineWidth = 1
  ctx.beginPath()
  ctx.roundRect(cx - 46, cy - 49, 92, 20, 10)
  ctx.fill()
  ctx.stroke()
  ctx.fillStyle = '#f5d365'
  ctx.font = '800 10.5px ui-monospace, SFMono-Regular, monospace'
  ctx.textAlign = 'center'
  ctx.fillText(`POT $${pokerPot}`, cx, cy - 35.5)

  // Community cards
  const comm = ['Q♠', 'J♠', '10♥', '4♣', riverDealt ? 'A♦' : '?']
  comm.forEach((card, i) => {
    const x = cx - 93 + i * 38
    const y = cy - 22
    const faceUp = card !== '?'
    ctx.fillStyle = 'rgba(0,0,0,0.32)'
    ctx.beginPath()
    ctx.roundRect(x + 1.5, y + 2, 33, 46, 4.5)
    ctx.fill()

    ctx.fillStyle = faceUp ? '#faf6ee' : '#163547'
    ctx.strokeStyle = faceUp ? '#e2d9c5' : '#5cb8ff'
    ctx.lineWidth = 1
    ctx.beginPath()
    ctx.roundRect(x, y, 33, 46, 4.5)
    ctx.fill()
    ctx.stroke()

    const isRed = card.includes('♥') || card.includes('♦')
    ctx.fillStyle = !faceUp ? '#7cf0c8' : isRed ? '#dc2626' : '#111827'
    ctx.font = '800 11.5px -apple-system, BlinkMacSystemFont, sans-serif'
    ctx.textAlign = 'center'
    ctx.fillText(card, x + 16.5, y + 27)
  })

  // Status line on felt
  ctx.fillStyle = '#d1fae5'
  ctx.font = '700 9.5px -apple-system, BlinkMacSystemFont, sans-serif'
  ctx.textAlign = 'center'
  ctx.fillText(pokerAdaBet, cx, cy + 42)

  // Seated players around the table (avoiding bottom-right where phone overlays)
  drawPokerSeat(ctx, 94, 62, 'maya', 'Maya', '$2,120', '#60a5fa', false)
  drawPokerSeat(ctx, 294, 62, 'milo', 'Milo', '$1,540', '#c084fc', false)
  drawPokerSeat(ctx, 58, 176, 'cleo', 'Cleo', '$1,860', '#fb923c', false)
  drawPokerSeat(ctx, 168, 232, 'ada', 'Ada', '$1,980', '#7cf0c8', true)
}

function drawWordsScene(ctx: CanvasRenderingContext2D) {
  // Warm walnut tabletop matching real CouchWords
  const bg = ctx.createLinearGradient(0, 0, LOGICAL_W, LOGICAL_H)
  bg.addColorStop(0, '#24160e')
  bg.addColorStop(1, '#130b07')
  ctx.fillStyle = bg
  ctx.fillRect(0, 0, LOGICAL_W, LOGICAL_H)

  // Left scoreboard panel
  ctx.fillStyle = 'rgba(20, 12, 8, 0.88)'
  ctx.strokeStyle = 'rgba(214, 178, 106, 0.28)'
  ctx.lineWidth = 1
  ctx.beginPath()
  ctx.roundRect(12, 14, 134, 242, 10)
  ctx.fill()
  ctx.stroke()

  ctx.fillStyle = '#e7c98a'
  ctx.font = '800 10px -apple-system, BlinkMacSystemFont, sans-serif'
  ctx.textAlign = 'left'
  ctx.fillText('COUCHWORDS', 20, 34)
  ctx.fillStyle = '#a68b6c'
  ctx.font = '600 8.5px -apple-system, BlinkMacSystemFont, sans-serif'
  ctx.fillText('CLASSIC · 58 TILES LEFT', 20, 47)

  const players: Array<{ key: AvatarKey; name: string; score: number; color: string; active: boolean }> = [
    { key: 'ada', name: 'ADA (YOU)', score: adaWordsScore, color: '#7cf0c8', active: true },
    { key: 'maya', name: 'MAYA', score: 64, color: '#f5d365', active: false },
    { key: 'milo', name: 'MILO', score: 44, color: '#60a5fa', active: false },
  ]
  players.forEach((p, idx) => {
    const py = 59 + idx * 41
    ctx.fillStyle = p.active ? 'rgba(124, 240, 200, 0.13)' : 'rgba(255, 255, 255, 0.04)'
    ctx.strokeStyle = p.active ? '#7cf0c8' : 'rgba(255, 255, 255, 0.08)'
    ctx.beginPath()
    ctx.roundRect(19, py, 120, 34, 8)
    ctx.fill()
    ctx.stroke()

    drawAvatarDisc(ctx, 34, py + 17, 10, p.key, p.color, p.name[0])

    ctx.fillStyle = '#f8fafc'
    ctx.font = '700 8.8px -apple-system, BlinkMacSystemFont, sans-serif'
    ctx.textAlign = 'left'
    ctx.fillText(p.name, 49, py + 20)
    ctx.fillStyle = '#fde68a'
    ctx.font = '800 11px ui-monospace, SFMono-Regular, monospace'
    ctx.textAlign = 'right'
    ctx.fillText(String(p.score), 131, py + 20.5)
  })

  drawQRCard(ctx, 20, 206, false)

  // Cream crossword grid (9x9 focal window so tiles & bonus squares are crisp and readable)
  const GX = 162
  const GY = 16
  const N = 9
  const S = 24
  ctx.fillStyle = '#efe7d6'
  ctx.strokeStyle = '#8b6d4b'
  ctx.lineWidth = 2
  ctx.beginPath()
  ctx.roundRect(GX - 4, GY - 4, N * S + 8, N * S + 8, 7)
  ctx.fill()
  ctx.stroke()

  const bonus: Record<string, { lbl: string; bg: string; fg: string }> = {
    '0,0': { lbl: 'TW', bg: '#e06d53', fg: '#fff' },
    '0,4': { lbl: 'DL', bg: '#93c5fd', fg: '#1e3a8a' },
    '0,8': { lbl: 'TW', bg: '#e06d53', fg: '#fff' },
    '1,1': { lbl: 'DW', bg: '#f4a4a4', fg: '#7f1d1d' },
    '1,7': { lbl: 'DW', bg: '#f4a4a4', fg: '#7f1d1d' },
    '2,2': { lbl: 'TL', bg: '#3b82f6', fg: '#fff' },
    '2,6': { lbl: 'TL', bg: '#3b82f6', fg: '#fff' },
    '4,0': { lbl: 'DL', bg: '#93c5fd', fg: '#1e3a8a' },
    '4,8': { lbl: 'DL', bg: '#93c5fd', fg: '#1e3a8a' },
    '6,2': { lbl: 'TL', bg: '#3b82f6', fg: '#fff' },
    '7,1': { lbl: 'DW', bg: '#f4a4a4', fg: '#7f1d1d' },
    '8,0': { lbl: 'TW', bg: '#e06d53', fg: '#fff' },
  }

  for (let r = 0; r < N; r++) {
    for (let c = 0; c < N; c++) {
      const x = GX + c * S
      const y = GY + r * S
      const b = bonus[`${r},${c}`]
      ctx.fillStyle = b ? b.bg : '#e7decb'
      ctx.fillRect(x + 0.8, y + 0.8, S - 1.6, S - 1.6)
      if (b) {
        ctx.fillStyle = b.fg
        ctx.font = '800 9px -apple-system, BlinkMacSystemFont, sans-serif'
        ctx.textAlign = 'center'
        ctx.fillText(b.lbl, x + S / 2, y + 15)
      }
    }
  }

  // Existing board tiles: C O U C H across row 4 (cols 2..6), P L A Y down col 5 (rows 2..5 -> C is shared? Wait: C O U C H at r=4,c=2..6 has C at c=5, so P A C K down col 5: P(2,5), A(3,5), C(4,5), K(5,5)!)
  const placed: Array<{ r: number; c: number; ch: string; fresh?: boolean }> = [
    { r: 4, c: 2, ch: 'C' },
    { r: 4, c: 3, ch: 'O' },
    { r: 4, c: 4, ch: 'U' },
    { r: 4, c: 5, ch: 'C' },
    { r: 4, c: 6, ch: 'H' },
    { r: 2, c: 5, ch: 'P' },
    { r: 3, c: 5, ch: 'A' },
    { r: 5, c: 5, ch: 'K' },
  ]
  if (wordPlayed.value) {
    // G A M E across row 2 (cols 2..5? Wait: col 5 row 2 is P, so G A M E down col 3: G(2,3), A(3,3), O(4,3) -> G L O W! Or G A M E across row 6 cols 2..5 intersecting K(5,5)->S(6,5) G A M E S!)
    placed.push(
      { r: 6, c: 1, ch: 'G', fresh: true },
      { r: 6, c: 2, ch: 'A', fresh: true },
      { r: 6, c: 3, ch: 'M', fresh: true },
      { r: 6, c: 4, ch: 'E', fresh: true },
      { r: 6, c: 5, ch: 'S', fresh: true }
    )
  }

  for (const t of placed) {
    const x = GX + t.c * S + 1.5
    const y = GY + t.r * S + 1.5
    const ts = S - 3
    ctx.fillStyle = 'rgba(40, 22, 8, 0.28)'
    ctx.beginPath()
    ctx.roundRect(x + 0.8, y + 1.4, ts, ts, 3.5)
    ctx.fill()

    ctx.fillStyle = t.fresh ? '#fef0c7' : '#fbf4e4'
    ctx.strokeStyle = t.fresh ? '#10b981' : '#c9ae82'
    ctx.lineWidth = t.fresh ? 1.6 : 1
    ctx.beginPath()
    ctx.roundRect(x, y, ts, ts, 3.5)
    ctx.fill()
    ctx.stroke()

    ctx.fillStyle = '#23170d'
    ctx.font = '800 12px -apple-system, BlinkMacSystemFont, sans-serif'
    ctx.textAlign = 'center'
    ctx.fillText(t.ch, x + ts / 2, y + 15)
  }
}

function drawSudokuScene(ctx: CanvasRenderingContext2D) {
  // Clean slate-ivory backdrop matching CouchSudoku
  const bg = ctx.createLinearGradient(0, 0, LOGICAL_W, LOGICAL_H)
  bg.addColorStop(0, '#141c2b')
  bg.addColorStop(1, '#0b101b')
  ctx.fillStyle = bg
  ctx.fillRect(0, 0, LOGICAL_W, LOGICAL_H)

  // 9x9 crisp board on the left
  const BX = 20
  const BY = 18
  const CELL = 26
  const BW = CELL * 9 // 234px

  ctx.fillStyle = '#f8f5ec'
  ctx.beginPath()
  ctx.roundRect(BX - 3, BY - 3, BW + 6, BW + 6, 7)
  ctx.fill()

  // Highlight P1 & P2 selected cells
  const p1 = p1Cursor.value
  ctx.fillStyle = 'rgba(16, 185, 129, 0.22)'
  ctx.fillRect(BX + p1.c * CELL, BY + p1.r * CELL, CELL, CELL)

  ctx.fillStyle = 'rgba(245, 158, 11, 0.2)'
  ctx.fillRect(BX + p2Cursor.c * CELL, BY + p2Cursor.r * CELL, CELL, CELL)

  // Thin cell lines
  ctx.strokeStyle = '#d6cfc0'
  ctx.lineWidth = 0.8
  for (let i = 1; i < 9; i++) {
    ctx.beginPath()
    ctx.moveTo(BX + i * CELL, BY)
    ctx.lineTo(BX + i * CELL, BY + BW)
    ctx.stroke()
    ctx.beginPath()
    ctx.moveTo(BX, BY + i * CELL)
    ctx.lineTo(BX + BW, BY + i * CELL)
    ctx.stroke()
  }

  // Bold 3x3 box lines
  ctx.strokeStyle = '#3b352c'
  ctx.lineWidth = 2
  for (let i = 0; i <= 9; i += 3) {
    ctx.beginPath()
    ctx.moveTo(BX + i * CELL, BY)
    ctx.lineTo(BX + i * CELL, BY + BW)
    ctx.stroke()
    ctx.beginPath()
    ctx.moveTo(BX, BY + i * CELL)
    ctx.lineTo(BX + BW, BY + i * CELL)
    ctx.stroke()
  }

  // Cursor borders
  ctx.strokeStyle = '#059669'
  ctx.lineWidth = 2.2
  ctx.strokeRect(BX + p1.c * CELL + 1, BY + p1.r * CELL + 1, CELL - 2, CELL - 2)

  ctx.strokeStyle = '#d97706'
  ctx.lineWidth = 1.8
  ctx.strokeRect(BX + p2Cursor.c * CELL + 1, BY + p2Cursor.r * CELL + 1, CELL - 2, CELL - 2)

  // Digits
  ctx.textAlign = 'center'
  for (let r = 0; r < 9; r++) {
    for (let c = 0; c < 9; c++) {
      const g = SUDOKU_GIVEN[r][c]
      const u = playerEntries[`${r},${c}`]
      const val = g || u
      if (!val) continue
      const x = BX + c * CELL + CELL / 2
      const y = BY + r * CELL + 17.5
      if (g) {
        ctx.fillStyle = '#1e293b'
        ctx.font = '800 13.5px -apple-system, BlinkMacSystemFont, sans-serif'
      } else {
        const ok = SUDOKU_SOL[r][c] === u
        ctx.fillStyle = ok ? '#047857' : '#dc2626'
        ctx.font = '800 13.5px -apple-system, BlinkMacSystemFont, sans-serif'
      }
      ctx.fillText(String(val), x, y)
    }
  }

  // Right co-op HUD panel (top half so phone at bottom-right never covers key text)
  ctx.fillStyle = 'rgba(20, 29, 46, 0.9)'
  ctx.strokeStyle = 'rgba(124, 240, 200, 0.25)'
  ctx.lineWidth = 1
  ctx.beginPath()
  ctx.roundRect(270, 16, 192, 116, 9)
  ctx.fill()
  ctx.stroke()

  ctx.fillStyle = '#7cf0c8'
  ctx.font = '800 10px -apple-system, BlinkMacSystemFont, sans-serif'
  ctx.textAlign = 'left'
  ctx.fillText('COUCHSUDOKU · CO-OP', 282, 34)

  ctx.fillStyle = '#f8fafc'
  ctx.font = '700 12.5px ui-monospace, SFMono-Regular, monospace'
  ctx.fillText('02:14  ·  MEDIUM', 282, 52)

  drawAvatarDisc(ctx, 291, 72, 8.5, 'ada', '#34d399', 'A')
  ctx.fillStyle = '#34d399'
  ctx.font = '700 9.5px -apple-system, BlinkMacSystemFont, sans-serif'
  ctx.textAlign = 'left'
  ctx.fillText(`P1 Ada · R${p1.r + 1}C${p1.c + 1} (you)`, 304, 75.5)

  drawAvatarDisc(ctx, 291, 95, 8.5, 'milo', '#fbbf24', 'M')
  ctx.fillStyle = '#fbbf24'
  ctx.fillText(`P2 Milo · R${p2Cursor.r + 1}C${p2Cursor.c + 1} (solving)`, 304, 98.5)

  ctx.fillStyle = '#94a3b8'
  ctx.font = '600 9px -apple-system, BlinkMacSystemFont, sans-serif'
  ctx.fillText('Everyone solves at once', 282, 120)

  drawQRCard(ctx, 344, 140, true)
}

function render() {
  const el = tvCanvas.value
  if (!el) return
  const ctx = el.getContext('2d')
  if (!ctx) return
  ctx.save()
  ctx.setTransform(el.width / LOGICAL_W, 0, 0, el.height / LOGICAL_H, 0, 0)
  if (mode.value === 'poker') drawPokerScene(ctx)
  else if (mode.value === 'words') drawWordsScene(ctx)
  else drawSudokuScene(ctx)
  ctx.restore()
}

let tick = 0
function startLoop() {
  if (timerId || !isVisible) return
  timerId = setInterval(() => {
    if (document.hidden || !isVisible || paused.value) return
    tick++
    if (mode.value === 'poker') {
      pulsePhase += 0.22
      render()
    } else if (mode.value === 'sudoku' && tick % 18 === 0) {
      p2Step = (p2Step + 1) % P2_PATH.length
      p2Cursor = P2_PATH[p2Step]
      render()
    }
  }, 90)
}

function stopLoop() {
  if (timerId) {
    clearInterval(timerId)
    timerId = null
  }
}

onMounted(() => {
  ;(['ada', 'maya', 'milo', 'cleo'] as AvatarKey[]).forEach((k) => {
    const img = new Image()
    img.decoding = 'async'
    img.onload = () => render()
    img.src = withBase(`/images/avatars/${k}.webp`)
    avatarImgs[k] = img
  })

  mql = window.matchMedia?.('(prefers-reduced-motion: reduce)') ?? null
  if (mql?.matches) paused.value = true
  mqlHandler = (ev: MediaQueryListEvent) => {
    paused.value = ev.matches
  }
  mql?.addEventListener?.('change', mqlHandler)

  syncCanvasBackingStore()
  render()

  if (typeof ResizeObserver === 'function' && screenEl.value) {
    resizeObs = new ResizeObserver(() => {
      syncCanvasBackingStore()
      render()
    })
    resizeObs.observe(screenEl.value)
  }

  if (typeof IntersectionObserver === 'function' && stageRoot.value) {
    intersectObs = new IntersectionObserver(
      (entries) => {
        const entry = entries[0]
        if (!entry) return
        isVisible = entry.isIntersecting
        if (isVisible) startLoop()
        else stopLoop()
      },
      { threshold: 0.05 }
    )
    intersectObs.observe(stageRoot.value)
  }

  startLoop()
})

onUnmounted(() => {
  stopLoop()
  resizeObs?.disconnect()
  intersectObs?.disconnect()
  if (mql && mqlHandler) mql.removeEventListener?.('change', mqlHandler)
})
</script>

<template>
  <div ref="stageRoot" class="ck-hero-stage" role="region" aria-label="Interactive two-screen Apple TV and phone controller simulation">
    <div class="ck-hs-bar">
      <div class="ck-hs-tabs" role="group" aria-label="Demo game">
        <button
          type="button"
          class="ck-hs-tab"
          :class="{ on: mode === 'poker' }"
          :aria-pressed="mode === 'poker'"
          @click="switchMode('poker')"
        >Card Night</button>
        <button
          type="button"
          class="ck-hs-tab"
          :class="{ on: mode === 'words' }"
          :aria-pressed="mode === 'words'"
          @click="switchMode('words')"
        >CouchWords</button>
        <button
          type="button"
          class="ck-hs-tab"
          :class="{ on: mode === 'sudoku' }"
          :aria-pressed="mode === 'sudoku'"
          @click="switchMode('sudoku')"
        >CouchSudoku</button>
      </div>
      <span class="ck-hs-hint" aria-live="polite">{{ teleHint }}</span>
    </div>

    <div class="ck-hs-rig">
      <div class="ck-hs-tv">
        <div ref="screenEl" class="ck-hs-screen">
          <canvas ref="tvCanvas" width="480" height="270" role="img" :aria-label="`Simulated Apple TV ${activeMeta.title} screen`"></canvas>
        </div>
      </div>

      <div class="ck-hs-phone" role="group" :aria-label="`Simulated phone browser controller for ${activeMeta.title}`">
        <div class="ck-hs-phone-in">
          <div class="ck-hs-land-island" aria-hidden="true"></div>
          <div class="ck-hs-ph-top">
            <span class="ck-hs-ph-seat">
              <img class="ck-hs-ph-av" :src="withBase('/images/avatars/ada.webp')" alt="" width="15" height="15" decoding="async" />
              <i class="ck-hs-dot" aria-hidden="true"></i>Ada’s phone
            </span>
            <span class="ck-hs-ph-sys" aria-hidden="true">
              <span>9:41</span>
              <svg width="10" height="8" viewBox="0 0 12 9" fill="none"><path d="M1 3.2C3.8 0.9 8.2 0.9 11 3.2M2.8 5.2C4.6 3.7 7.4 3.7 9.2 5.2M4.8 7.2C5.5 6.6 6.5 6.6 7.2 7.2" stroke="currentColor" stroke-width="1.3" stroke-linecap="round"/></svg>
              <svg width="14" height="8" viewBox="0 0 16 9" fill="none"><rect x="0.7" y="1" width="12.5" height="7" rx="1.8" stroke="currentColor" stroke-width="1.1"/><rect x="2.2" y="2.5" width="9.5" height="4" rx="0.8" fill="#7cf0c8"/><path d="M14.5 3.2v2.6" stroke="currentColor" stroke-width="1.2" stroke-linecap="round"/></svg>
            </span>
          </div>

          <!-- 1. Card Night phone UI -->
          <div v-if="mode === 'poker'" class="ck-hs-pad poker">
            <button
              type="button"
              class="ck-hs-cards"
              :aria-pressed="peekOn"
              aria-label="Toggle peek private hole cards"
              @click="togglePeek"
            >
              <div class="ck-hs-card-pair">
                <span class="ck-hs-hcard" :class="{ up: peekOn }">{{ peekOn ? 'A♠' : '✦' }}</span>
                <span class="ck-hs-hcard red" :class="{ up: peekOn }">{{ peekOn ? 'K♥' : '✦' }}</span>
              </div>
              <span class="ck-hs-peek-lbl">{{ peekOn ? 'Hide cards' : 'Peek cards' }}</span>
            </button>
            <div class="ck-hs-bets">
              <div class="ck-hs-bet-top">
                <button type="button" class="ck-hs-bbtn fold" @click="pokerAct('FOLD')">FOLD</button>
                <button type="button" class="ck-hs-bbtn call" @click="pokerAct('CALL $40')">CALL $40</button>
              </div>
              <button type="button" class="ck-hs-bbtn raise" @click="pokerAct('RAISE $100')">RAISE $100</button>
            </div>
          </div>

          <!-- 2. CouchWords phone UI -->
          <div v-else-if="mode === 'words'" class="ck-hs-pad words">
            <div class="ck-hs-rack" role="group" aria-label="Private letter tile rack">
              <button
                v-for="(t, idx) in rack"
                :key="t.id"
                type="button"
                class="ck-hs-tile"
                :class="{ sel: selectedTileIdx === idx }"
                :aria-label="`Tile ${t.ch}, ${t.pts} points`"
                :aria-pressed="selectedTileIdx === idx"
                @click="tapRackTile(idx)"
              >
                <strong>{{ t.ch }}</strong>
                <small>{{ t.pts }}</small>
              </button>
            </div>
            <div class="ck-hs-scr-acts">
              <button type="button" class="ck-hs-sbtn shuf" @click="shuffleRack">SHUFFLE</button>
              <button type="button" class="ck-hs-sbtn play" @click="togglePlayWord">
                {{ wordPlayed ? 'UNDO TURN' : 'PLAY "GAMES" +18' }}
              </button>
            </div>
          </div>

          <!-- 3. CouchSudoku phone UI -->
          <div v-else class="ck-hs-pad sudoku">
            <div class="ck-hs-numpad">
              <button
                v-for="n in [1, 2, 3, 4, 5, 6, 7, 8, 9]"
                :key="n"
                type="button"
                class="ck-hs-num"
                :aria-label="`Place digit ${n}`"
                @click="sudokuEnter(n)"
              >{{ n }}</button>
              <button
                type="button"
                class="ck-hs-num clr"
                aria-label="Clear selected cell"
                @click="sudokuEnter(0)"
              >CLR</button>
            </div>
          </div>
          <div class="ck-hs-home" aria-hidden="true"></div>
        </div>
      </div>
    </div>

    <div class="ck-hs-foot">
      <button type="button" class="ck-hs-real-btn ck-hs-desktop-only" @click="launchRealGame">
        Play the real {{ activeMeta.title }} in browser <span aria-hidden="true">→</span>
      </button>
      <a class="ck-hs-real-link ck-hs-coarse-only" :href="withBase(activeMeta.link)">
        Read {{ activeMeta.title }} case study <span aria-hidden="true">→</span>
      </a>
    </div>
  </div>
</template>

<style scoped>
.ck-hero-stage {
  width: 100%;
  display: flex;
  flex-direction: column;
  gap: 10px;
  text-align: left;
}

.ck-hs-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
}

.ck-hs-tabs {
  display: flex;
  gap: 6px;
  flex-wrap: wrap;
}

.ck-hs-tab {
  font-size: 12.5px;
  line-height: 1.2;
  font-weight: 700;
  padding: 6px 12px;
  border-radius: 999px;
  border: 1px solid var(--vp-c-divider);
  background: var(--vp-c-bg-soft);
  color: var(--vp-c-text-2);
  cursor: pointer;
  touch-action: manipulation;
  transition: all 0.15s ease;
}

.ck-hs-tab:hover,
.ck-hs-tab.on {
  border-color: var(--vp-c-brand-1);
  background: var(--vp-c-brand-soft);
  color: var(--vp-c-text-1);
}

.ck-hs-tab:focus-visible,
.ck-hs-bbtn:focus-visible,
.ck-hs-cards:focus-visible,
.ck-hs-tile:focus-visible,
.ck-hs-sbtn:focus-visible,
.ck-hs-num:focus-visible {
  outline: 2px solid var(--vp-c-brand-1);
  outline-offset: 2px;
}

.ck-hs-hint {
  font-family: var(--vp-font-family-mono);
  font-size: 12px;
  line-height: 1.3;
  color: var(--vp-c-brand-1);
}

@media (max-width: 640px) {
  .ck-hs-bar {
    flex-direction: column;
    align-items: flex-start;
    gap: 6px;
  }
  .ck-hs-hint {
    display: block;
    font-size: 11.5px;
    line-height: 1.35;
  }
}

.ck-hs-rig {
  position: relative;
  padding-bottom: 36px;
  padding-right: 8px;
}

.ck-hs-tv {
  width: 94%;
  aspect-ratio: 16 / 9;
  border-radius: 13px;
  padding: 5px;
  background: linear-gradient(160deg, #33425e 0%, #111827 100%);
  box-shadow:
    0 24px 54px rgba(0, 0, 0, 0.55),
    0 0 56px rgba(124, 240, 200, 0.13);
}

.ck-hs-screen {
  width: 100%;
  height: 100%;
  border-radius: 9px;
  overflow: hidden;
  background: #070b14;
}

.ck-hs-screen canvas {
  width: 100%;
  height: 100%;
  display: block;
}

.ck-hs-phone {
  position: absolute;
  right: 0;
  bottom: 0;
  width: min(272px, 56%);
  min-width: 238px;
  border-radius: 25px;
  padding: 5px;
  background: linear-gradient(145deg, #3e4a61, #182030 48%, #2a354a);
  box-shadow:
    0 20px 42px rgba(0, 0, 0, 0.76),
    0 0 0 1px rgba(255, 255, 255, 0.18),
    inset 0 1px 0 rgba(255, 255, 255, 0.22);
  transform: rotate(-1.2deg);
  user-select: none;
  -webkit-user-select: none;
  z-index: 4;
}

.ck-hs-phone::before {
  content: '';
  position: absolute;
  top: -2.5px;
  left: 44px;
  width: 22px;
  height: 2.5px;
  border-radius: 2px 2px 0 0;
  background: #475569;
  box-shadow: 28px 0 0 #475569;
}

.ck-hs-phone::after {
  content: '';
  position: absolute;
  bottom: -2.5px;
  left: 62px;
  width: 30px;
  height: 2.5px;
  border-radius: 0 0 2px 2px;
  background: #475569;
}

.ck-hs-phone-in {
  position: relative;
  width: 100%;
  border-radius: 20px;
  background: #090f1c;
  color: #eef4ff;
  line-height: 1.2;
  display: flex;
  flex-direction: column;
  padding-left: 16px;
  overflow: hidden;
}

.ck-hs-land-island {
  position: absolute;
  left: 5px;
  top: 50%;
  transform: translateY(-50%);
  width: 9px;
  height: 36px;
  border-radius: 999px;
  background: #02040a;
  border: 1px solid rgba(255, 255, 255, 0.08);
  display: flex;
  align-items: flex-end;
  justify-content: center;
  padding-bottom: 4px;
  z-index: 3;
}

.ck-hs-land-island::after {
  content: '';
  width: 4px;
  height: 4px;
  border-radius: 50%;
  background: radial-gradient(circle at 35% 35%, #38bdf8, #0f172a 70%);
}

.ck-hs-ph-top {
  display: flex;
  justify-content: space-between;
  align-items: center;
  padding: 5px 10px 4px 4px;
  font-size: 9.5px;
  line-height: 1.2;
  color: #93a8ca;
  background: rgba(255, 255, 255, 0.035);
  border-bottom: 1px solid rgba(255, 255, 255, 0.075);
  white-space: nowrap;
}

.ck-hs-ph-seat {
  display: inline-flex;
  align-items: center;
  font-weight: 650;
  color: #eaf2ff;
}

.ck-hs-ph-sys {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 8.5px;
  font-weight: 600;
  color: #cbd5e1;
}

.ck-hs-home {
  width: 64px;
  height: 3px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.26);
  margin: 0 auto 4px;
  flex-shrink: 0;
}

.ck-hs-ph-av {
  width: 15px;
  height: 15px;
  border-radius: 50%;
  object-fit: cover;
  margin-right: 5px;
  border: 1px solid #7cf0c8;
  flex-shrink: 0;
}

.ck-hs-dot {
  display: inline-block;
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: #34d399;
  margin-right: 5px;
  box-shadow: 0 0 6px #34d399;
}

.ck-hs-pad {
  padding: 7px 10px 7px 4px;
  display: flex;
  align-items: center;
  gap: 8px;
}

/* 1. Card Night phone controls */
.ck-hs-pad.poker {
  justify-content: space-between;
}

.ck-hs-cards {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 4px;
  padding: 0;
  border: none;
  border-radius: 6px;
  background: transparent;
  cursor: pointer;
  touch-action: manipulation;
  flex-shrink: 0;
}

.ck-hs-card-pair {
  display: flex;
  gap: 4px;
}

.ck-hs-hcard {
  width: 34px;
  height: 46px;
  border-radius: 5.5px;
  border: 1.5px solid #d6b26a;
  background: linear-gradient(145deg, #1b3b2f, #0f241c);
  color: #d6b26a;
  font-size: 12.5px;
  line-height: 1.2;
  font-weight: 800;
  display: flex;
  align-items: center;
  justify-content: center;
}

.ck-hs-hcard.up {
  background: #faf6ee;
  color: #141821;
}

.ck-hs-hcard.up.red {
  color: #c82333;
}

.ck-hs-peek-lbl {
  font-size: 8.5px;
  font-weight: 600;
  color: #93a8ca;
  white-space: nowrap;
}

.ck-hs-bets {
  flex: 1;
  display: flex;
  flex-direction: column;
  gap: 5px;
  min-width: 0;
}

.ck-hs-bet-top {
  display: grid;
  grid-template-columns: 1fr 1.2fr;
  gap: 5px;
}

.ck-hs-bbtn {
  border: none;
  border-radius: 7px;
  padding: 7px 5px;
  font-size: 9.5px;
  line-height: 1.2;
  font-weight: 800;
  color: #ffffff;
  cursor: pointer;
  touch-action: manipulation;
  white-space: nowrap;
}

.ck-hs-bbtn:active,
.ck-hs-sbtn:active,
.ck-hs-num:active,
.ck-hs-tile:active {
  transform: scale(0.95);
}

.ck-hs-bbtn.fold { background: #334155; }
.ck-hs-bbtn.call { background: #2563eb; }
.ck-hs-bbtn.raise {
  background: linear-gradient(135deg, #047857, #065f46);
  color: #ffffff;
  padding: 8px 6px;
}

/* 2. CouchWords phone controls */
.ck-hs-pad.words {
  flex-direction: column;
  align-items: stretch;
  gap: 7px;
}

.ck-hs-rack {
  display: grid;
  grid-template-columns: repeat(6, 1fr);
  gap: 4px;
}

.ck-hs-tile {
  position: relative;
  height: 36px;
  padding: 0;
  border-radius: 5px;
  border: 1px solid #c9ae82;
  background: linear-gradient(180deg, #fcf6e8, #eadab8);
  color: #23170d;
  display: flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  touch-action: manipulation;
  box-shadow: 0 2px 0 #9c7e54;
}

.ck-hs-tile.sel {
  transform: translateY(-2px);
  border-color: #10b981;
  box-shadow: 0 0 0 2px #7cf0c8;
}

.ck-hs-tile strong {
  font-size: 13px;
  font-weight: 800;
  line-height: 1;
}

.ck-hs-tile small {
  position: absolute;
  right: 2.5px;
  bottom: 1.5px;
  font-size: 7.5px;
  font-weight: 700;
  line-height: 1;
  color: #5c4528;
}

.ck-hs-scr-acts {
  display: grid;
  grid-template-columns: auto 1fr;
  gap: 5px;
}

.ck-hs-sbtn {
  border: none;
  border-radius: 7px;
  padding: 7px 9px;
  font-size: 9.5px;
  line-height: 1.2;
  font-weight: 800;
  cursor: pointer;
  touch-action: manipulation;
  white-space: nowrap;
}

.ck-hs-sbtn.shuf {
  background: #263248;
  color: #e2e8f0;
}

.ck-hs-sbtn.play {
  background: linear-gradient(135deg, #047857, #065f46);
  color: #ffffff;
}

/* 3. CouchSudoku phone controls */
.ck-hs-pad.sudoku {
  flex-direction: column;
  align-items: stretch;
}

.ck-hs-numpad {
  display: grid;
  grid-template-columns: repeat(5, 1fr);
  gap: 4.5px;
  width: 100%;
}

.ck-hs-num {
  height: 33px;
  padding: 0;
  border-radius: 7px;
  border: 1px solid rgba(148, 163, 184, 0.22);
  background: rgba(255, 255, 255, 0.07);
  color: #f8fafc;
  font-size: 12.5px;
  font-weight: 700;
  line-height: 1;
  cursor: pointer;
  touch-action: manipulation;
}

.ck-hs-num:hover {
  border-color: #7cf0c8;
  background: rgba(124, 240, 200, 0.15);
}

.ck-hs-num.clr {
  font-size: 9.5px;
  font-weight: 800;
  color: #fca5a5;
  background: rgba(239, 68, 68, 0.14);
  border-color: rgba(239, 68, 68, 0.3);
}

.ck-hs-foot {
  display: flex;
  justify-content: flex-end;
  margin-top: -2px;
}

.ck-hs-real-btn {
  appearance: none;
  border: none;
  background: transparent;
  padding: 2px 0;
  font: inherit;
  font-size: 13px;
  font-weight: 600;
  color: var(--vp-c-brand-1);
  cursor: pointer;
}

.ck-hs-real-btn:hover,
.ck-hs-real-link:hover {
  text-decoration: underline;
}

.ck-hs-real-btn:focus-visible,
.ck-hs-real-link:focus-visible {
  outline: 2px solid var(--vp-c-brand-1);
  outline-offset: 3px;
  border-radius: 4px;
}

.ck-hs-real-link {
  font-size: 13px;
  font-weight: 600;
  color: var(--vp-c-brand-1);
  text-decoration: none;
}

.ck-hs-coarse-only {
  display: none;
}

@media (hover: none) and (pointer: coarse) {
  .ck-hs-desktop-only {
    display: none;
  }
  .ck-hs-coarse-only {
    display: inline;
  }
}

/* Stack phone cleanly below TV on narrow mobile screens so controls stay roomy */
@media (max-width: 540px) {
  .ck-hs-rig {
    padding-bottom: 0;
    padding-right: 0;
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  .ck-hs-tv {
    width: 100%;
  }
  .ck-hs-phone {
    position: relative;
    width: 100%;
    min-width: 0;
    transform: none;
  }
  .ck-hs-pad {
    padding: 10px 14px 12px;
    gap: 12px;
  }
  .ck-hs-hcard {
    width: 40px;
    height: 54px;
    font-size: 14px;
  }
  .ck-hs-bbtn,
  .ck-hs-bbtn.raise,
  .ck-hs-sbtn {
    padding: 10px 8px;
    font-size: 11px;
  }
  .ck-hs-tile {
    height: 42px;
  }
  .ck-hs-num {
    height: 38px;
    font-size: 13.5px;
  }
}

@media (max-width: 440px) {
  .ck-hs-tabs {
    flex-wrap: nowrap;
    gap: 5px;
  }
  .ck-hs-tab {
    padding: 5px 10px;
    font-size: 11.5px;
    white-space: nowrap;
  }
}

@media (prefers-reduced-motion: reduce) {
  .ck-hs-tab,
  .ck-hs-bbtn,
  .ck-hs-sbtn,
  .ck-hs-num,
  .ck-hs-tile {
    transition: none !important;
  }
  .ck-hs-bbtn:active,
  .ck-hs-sbtn:active,
  .ck-hs-num:active,
  .ck-hs-tile:active,
  .ck-hs-tile.sel {
    transform: none !important;
  }
}
</style>
