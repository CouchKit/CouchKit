---
layout: home

hero:
  name: CouchKit
  text: Build Apple TV Games in TypeScript & JavaScript
  tagline: Play with Bluetooth gamepads or custom phone controllers in the same game. Friends scan a QR code and play in their browser, no app needed.
  actions:
    - theme: brand
      text: Quickstart
      link: /guide/quickstart
    - theme: alt
      text: Play a demo
      link: '#built-with-couchkit'
    - theme: alt
      text: Try phone controls
      link: '#any-phone-becomes-the-controller-your-game-needs'
---

<script setup>
import { ref, nextTick, onMounted, onUnmounted } from 'vue'
import { withBase } from 'vitepress'
import { SHOWCASE_DEMOS } from './.vitepress/theme/demos-data'
import { openBrowserPlay, setBackgroundInert } from './.vitepress/theme/browser-play-state'

const demos = SHOWCASE_DEMOS

const launchProofDemo = (d, ev) => {
  const trigger = ev?.currentTarget
  const card = trigger && typeof trigger.closest === 'function' ? trigger.closest('.ck-proof-card') : null
  const cardOpener = card?.querySelector('.ck-play-btn') || card?.querySelector('.ck-proof-title')
  openBrowserPlay({
    game: d.gameId,
    title: d.title,
    opener: cardOpener || trigger || document.activeElement,
  })
}

const active = ref(null)
const lightboxEl = ref(null)
const lightboxCloseBtn = ref(null)
const lightboxOpener = ref(null)

const openLightbox = async (d, ev) => {
  lightboxOpener.value = ev?.currentTarget || document.activeElement
  active.value = d
  setBackgroundInert(true)
  await nextTick()
  lightboxCloseBtn.value?.focus()
}

const closeLightbox = (restoreFocus = true) => {
  if (!active.value) return
  active.value = null
  if (restoreFocus) setBackgroundInert(false)
  const target = lightboxOpener.value
  lightboxOpener.value = null
  if (restoreFocus && target && typeof target.focus === 'function') {
    nextTick(() => target.focus())
  }
}

const onLightboxKeydown = (e) => {
  if (!active.value) return
  if (e.key === 'Escape') {
    e.preventDefault()
    closeLightbox(true)
    return
  }
  if (e.key === 'Tab' && lightboxEl.value) {
    const focusables = Array.from(
      lightboxEl.value.querySelectorAll('a[href], button:not([disabled])')
    ).filter((el) => el.getClientRects().length > 0)
    if (!focusables.length) return
    const first = focusables[0]
    const last = focusables[focusables.length - 1]
    if (e.shiftKey && document.activeElement === first) {
      e.preventDefault()
      last.focus()
    } else if (!e.shiftKey && document.activeElement === last) {
      e.preventDefault()
      first.focus()
    }
  }
}

const onKey = (e) => { if (e.key === 'Escape' && active.value) closeLightbox(true) }
onMounted(() => window.addEventListener('keydown', onKey))
onUnmounted(() => {
  window.removeEventListener('keydown', onKey)
  if (active.value) setBackgroundInert(false)
})

const padPresets = [
  {
    id: 'arcade',
    name: 'Arcade Stick',
    orientation: 'landscape',
    summary: 'A thumbstick and four face buttons. Your game reads it like any gamepad.',
    config: `CouchKit.setPadLayout({
  orientation: 'landscape',
  widgets: [
    { type: 'joystick', zone: 'left', mode: 'dynamic' },
    {
      type: 'buttons', zone: 'right', layout: 'grid-2x2',
      items: [
        { label: 'Y', bit: 3, color: 'gold' },
        { label: 'B', bit: 1, color: 'red' },
        { label: 'X', bit: 2, color: 'blue' },
        { label: 'A', bit: 0, color: 'green' },
      ],
    },
  ],
});`,
  },
  {
    id: 'dualstick',
    name: 'Dual Stick',
    orientation: 'landscape',
    summary: 'Twin analog sticks with shoulder buttons for action and 3D games. Drag MOVE or AIM, or tap DASH / FIRE.',
    config: `CouchKit.setPadLayout({
  orientation: 'landscape',
  widgets: [
    { type: 'joystick', zone: 'left', axis: 'left',
      label: 'MOVE', shoulder: { label: 'DASH', bit: 4 } },
    { type: 'joystick', zone: 'right', axis: 'right',
      label: 'AIM',  shoulder: { label: 'FIRE', bit: 5 } },
  ],
});

// Read both sticks in your frame loop:
const pad = navigator.getGamepads()[0];
const [mx, my, rx, ry] = pad.axes;`,
  },
  {
    id: 'dpad',
    name: '8-Way D-Pad',
    orientation: 'landscape',
    summary: 'An 8-way D-pad you can slide across, plus two big action buttons.',
    config: `CouchKit.setPadLayout({
  orientation: 'landscape',
  widgets: [
    { type: 'dpad', zone: 'left', mode: '8way' },
    {
      type: 'buttons', zone: 'right', layout: 'row',
      items: [
        { label: 'B', sublabel: 'DASH', bit: 1, color: 'red' },
        { label: 'A', sublabel: 'JUMP', bit: 0, color: 'green' },
      ],
    },
  ],
});`,
  },
  {
    id: 'autorotate',
    name: 'Portrait ↔ Landscape',
    orientation: 'auto',
    summary: 'One layout, two grips. It rearranges itself when a player turns their phone — tap rotate to see it.',
    config: `CouchKit.setPadLayout({
  orientation: 'auto', // follows how the phone is held
  landscape: {
    widgets: [
      { type: 'joystick', zone: 'left',
        shoulder: { label: 'DASH', bit: 4 } },
      { type: 'buttons', zone: 'right', layout: 'row',
        items: [
          { label: 'FIRE', bit: 1, color: 'red' },
          { label: 'JUMP', bit: 0, color: 'green' },
        ] },
    ],
  },
  portrait: {
    widgets: [
      { type: 'choices', id: 'wpn', zone: 'center',
        prompt: 'Weapon loadout',
        choices: ['Laser', 'Spread', 'Wave'] },
      { type: 'dpad', zone: 'left', mode: '8way' },
      { type: 'button', zone: 'right',
        label: 'FIRE', bit: 1, color: 'red' },
    ],
  },
});`,
  },
  {
    id: 'cards',
    name: 'Card Table',
    orientation: 'portrait',
    summary: 'Private hold-to-peek cards on each phone, plus a Fold / Call / Raise betting bar.',
    config: `CouchKit.setPadLayout({
  orientation: 'portrait',
  widgets: [
    { type: 'cardTray', id: 'hand', zone: 'center',
      cards: ['AS', 'KH'], peek: true },
    { type: 'bettingBar', id: 'bet', zone: 'center',
      value: 20, step: 10, min: 20,
      actions: [
        { label: 'FOLD', action: 'fold', color: 'red' },
        { label: 'CALL', action: 'call', color: 'blue' },
        { label: 'RAISE', action: 'raise', color: 'green' },
      ] },
  ],
});

// Deal privately to one seat (guard with occupant):
CouchKit.sendToPad(slot, {
  couchPatch: { hand: { cards: ['QD', '9C'] } },
}, { occupant });`,
  },
  {
    id: 'trivia',
    name: 'Trivia Buzzer',
    orientation: 'portrait',
    summary: 'A buzzer and multiple-choice answers for party games.',
    config: `CouchKit.setPadLayout({
  orientation: 'portrait',
  widgets: [
    { type: 'buzzer', id: 'buzzer',
      label: 'BUZZ IN', lockoutMs: 1500 },
    { type: 'choices', id: 'q',
      prompt: 'Which planet has the most moons?',
      choices: ['Jupiter', 'Saturn', 'Uranus', 'Neptune'] },
  ],
});

CouchKit.onPadMessage((slot, msg) => {
  if (msg?.a === 'buzz') lockOutEveryoneBut(slot);
  if (msg?.a === 'answer') grade(slot, msg.choice);
});`,
  },
  {
    id: 'lobby',
    name: 'Lobby',
    orientation: 'portrait',
    summary: 'Built-in pre-game lobby: players snap a selfie, pick a name and color, tap READY, and start.',
    config: `const lobby = CouchKit.createLobby({
  title: 'Card Night',
  minPlayers: 1, maxPlayers: 8,
  settings: [{
    key: 'mode', label: 'Mode',
    options: ['Classic', 'Chaos'],
  }],
  playPhase: 'play',
  onStart(roster, cfg) { startMatch(roster, cfg); },
});

// Selfies arrive ready to draw:
CouchKit.onPadProfile((slot, p) => {
  if (p.avatarImage) ctx.drawImage(p.avatarImage, x, y, 48, 48);
});

CouchKit.setPadLayout({
  orientation: 'portrait',
  initialPhase: 'lobby',
  phases: {
    lobby: { widgets: [{ type: 'lobby', id: 'lobby' }] },
    play:  { widgets: [ /* match controller */ ] },
  },
});

lobby.open();`,
  },
  {
    id: 'racer',
    name: 'Racer Wheel',
    orientation: 'landscape',
    summary: 'A steering wheel with gas and brake. Tilt to steer where the phone allows it, or drag the wheel.',
    config: `CouchKit.setPadLayout({
  orientation: 'landscape',
  widgets: [
    { type: 'button', zone: 'left',
      label: 'BRAKE', color: 'red', bit: 6 },
    { type: 'tilt', zone: 'center',
      maxAngle: 35, recenterButton: true, fallback: 'drag' },
    { type: 'button', zone: 'right',
      label: 'GAS', color: 'green', bit: 7 },
  ],
});`,
  },
  {
    id: 'custom',
    name: 'Custom HTML App',
    orientation: 'portrait',
    summary: 'Need something beyond a gamepad? Serve any HTML, CSS, or Canvas UI to each phone — radar maps, mixers, sketch pads, or tactical panels.',
    config: `// Serve any custom HTML/CSS/Canvas page at /pad:
CouchKit.setPadHTML(\`
  <canvas id="radar"></canvas>
  <input type="range" id="shields" />
  <script src="/couchkit-phone.js">${'<'}/script>
  <script>
    const phone = CouchPhone.connect();
    radar.onpointerdown = (e) =>
      phone.send({ a: 'radar', x, y });
    shields.oninput = (e) =>
      phone.send({ a: 'power', sys: 'shields', val: +e.target.value });
  ${'<'}/script>
\`);

CouchKit.onPadMessage((slot, msg) => {
  if (msg?.a === 'radar') pingSector(slot, msg.x, msg.y);
  if (msg?.a === 'power') setShipPower(slot, msg.sys, msg.val);
});`,
  },
]

const padIdx = ref(0)
const padEvent = ref(padPresets[0].summary)
const padIsCode = ref(false)
const peeking = ref(false)
const steerVal = ref(0)
const wheelDragging = ref(false)
const activeBtn = ref('')
const pickedChoice = ref(-1)
const autoWeapon = ref(0)
const autoOrient = ref('landscape')
const dpadDirs = ref({ up: false, down: false, left: false, right: false })
const dpadDragging = ref(false)
const heldDpadKeys = new Set()
const stick = ref({ x: 0, y: 0, dragging: false })
const rightStick = ref({ x: 0, y: 0, dragging: false })
const radarPos = ref({ x: 0.66, y: 0.38 })
const radarDragging = ref(false)
const bridgePower = ref({ shields: 75, thrust: 60, comms: 40 })
const bridgeModes = ref({ cloak: false, scan: true, lock: false })
const betAmt = ref(20)
const selfieCast = [
  { id: 'ada', name: 'Ada', color: '#f5d365' },
  { id: 'maya', name: 'Maya', color: '#5ce1ff' },
  { id: 'milo', name: 'Milo', color: '#c586ff' },
  { id: 'cleo', name: 'Cleo', color: '#ffb27a' },
]
const lobbyAvatar = ref('ada')
const lobbySwatches = [
  { hex: '#f5d365', name: 'Gold' },
  { hex: '#5ce1ff', name: 'Cyan' },
  { hex: '#6ef57a', name: 'Green' },
  { hex: '#ff7396', name: 'Pink' },
  { hex: '#c586ff', name: 'Violet' },
  { hex: '#ffb27a', name: 'Amber' },
]
const lobbyName = ref('Ada')
const lobbyColor = ref(lobbySwatches[0].hex)
const lobbyReady = ref(false)

const emitCodeEvent = (payload) => {
  padEvent.value = payload
  padIsCode.value = true
}

const stepBet = (delta) => {
  const next = Math.max(20, Math.min(200, betAmt.value + delta))
  betAmt.value = next
  pressBtn(delta > 0 ? 'BET_UP' : 'BET_DN', `onPadMessage(0, { a: 'bet', value: ${next} })`)
}

const lobbyPickSelfie = (s) => {
  lobbyAvatar.value = s.id
  lobbyName.value = s.name
  lobbyColor.value = s.color
  emitCodeEvent(`onPadProfile(0, { name: '${s.name}', color: '${s.color}', avatar })`)
}

const lobbyNameCommit = () => {
  padEvent.value = `Lobby: player renamed to ${lobbyName.value}`
  padIsCode.value = false
}
const lobbyPickColor = (c) => {
  lobbyColor.value = c
  padEvent.value = `Lobby: ${lobbyName.value} picked color ${c}`
  padIsCode.value = false
}
const lobbyToggleReady = () => {
  lobbyReady.value = !lobbyReady.value
  activeBtn.value = 'READY'
  padEvent.value = lobbyReady.value ? `Lobby: ${lobbyName.value} is ready` : `Lobby: ${lobbyName.value} unready`
  padIsCode.value = false
  setTimeout(() => { if (activeBtn.value === 'READY') activeBtn.value = '' }, 220)
}
const lobbyStart = () => {
  pressBtn('START', `onStart(roster, settings)`)
}

let stickCenter = { x: 0, y: 0 }
let rightStickCenter = { x: 0, y: 0 }
let wheelStart = { x: 0, moved: false }

const switchPreset = (idx) => {
  padIdx.value = idx
  peeking.value = false
  steerVal.value = 0
  wheelDragging.value = false
  activeBtn.value = ''
  pickedChoice.value = -1
  dpadDirs.value = { up: false, down: false, left: false, right: false }
  dpadDragging.value = false
  heldDpadKeys.clear()
  stick.value = { x: 0, y: 0, dragging: false }
  rightStick.value = { x: 0, y: 0, dragging: false }
  radarDragging.value = false
  lobbyReady.value = false
  padEvent.value = padPresets[idx].summary
  padIsCode.value = false
}

const onPadTabKeydown = (e, idx) => {
  const count = padPresets.length
  let next = idx
  if (e.key === 'ArrowRight') next = (idx + 1) % count
  else if (e.key === 'ArrowLeft') next = (idx - 1 + count) % count
  else if (e.key === 'Home') next = 0
  else if (e.key === 'End') next = count - 1
  else return
  e.preventDefault()
  switchPreset(next)
  nextTick(() => {
    const target = document.getElementById(`ck-pad-tab-${padPresets[next].id}`)
    target?.focus()
  })
}

const activePhoneOrientation = () => {
  const p = padPresets[padIdx.value]
  return p.orientation === 'auto' ? autoOrient.value : p.orientation
}

const toggleAutoOrient = () => {
  autoOrient.value = autoOrient.value === 'landscape' ? 'portrait' : 'landscape'
  dpadDirs.value = { up: false, down: false, left: false, right: false }
  stick.value = { x: 0, y: 0, dragging: false }
  padEvent.value =
    autoOrient.value === 'portrait'
      ? 'Portrait: weapon picker on top, D-pad and FIRE under the thumbs'
      : 'Landscape: stick on the left, FIRE and JUMP on the right'
  padIsCode.value = false
}

const formatDpadPayload = (dirs) => {
  const map = [
    ['up', 12, 'Up'],
    ['down', 13, 'Down'],
    ['left', 14, 'Left'],
    ['right', 15, 'Right'],
  ]
  const active = map.filter(([k]) => dirs[k])
  if (!active.length) return 'buttons 12–15 released'
  if (active.length === 1) {
    const [, bit, name] = active[0]
    return `buttons[${bit}].pressed = true (${name})`
  }
  const bits = active.map(([, b]) => b).join(' + ')
  const names = active.map(([, , n]) => n).join(' + ')
  return `buttons ${bits} pressed (${names})`
}

const resolveDpadPointer = (el, clientX, clientY) => {
  const next = { up: false, down: false, left: false, right: false }
  const rect = el.getBoundingClientRect()
  const dx = clientX - (rect.left + rect.width / 2)
  const dy = clientY - (rect.top + rect.height / 2)
  const rad = Math.max(1, Math.min(rect.width, rect.height) / 2)
  if (Math.hypot(dx, dy) / rad < 0.18) return next
  const sector = Math.round(Math.atan2(dy, dx) / (Math.PI / 4))
  next.right = sector >= -1 && sector <= 1
  next.down = sector >= 1 && sector <= 3
  next.left = sector >= 3 || sector <= -3
  next.up = sector <= -1 && sector >= -3
  return next
}

const applyDpad = (next) => {
  const prev = dpadDirs.value
  if (
    prev.up === next.up &&
    prev.down === next.down &&
    prev.left === next.left &&
    prev.right === next.right
  ) {
    return
  }
  dpadDirs.value = next
  emitCodeEvent(formatDpadPayload(next))
}

const onDpadDown = (e) => {
  e.preventDefault()
  dpadDragging.value = true
  try { e.currentTarget.setPointerCapture(e.pointerId) } catch (_) {}
  applyDpad(resolveDpadPointer(e.currentTarget, e.clientX, e.clientY))
}
const onDpadMove = (e) => {
  if (!dpadDragging.value) return
  e.preventDefault()
  applyDpad(resolveDpadPointer(e.currentTarget, e.clientX, e.clientY))
}
const onDpadUp = (e) => {
  if (!dpadDragging.value) return
  dpadDragging.value = false
  try { e.currentTarget.releasePointerCapture(e.pointerId) } catch (_) {}
  applyDpad({ up: false, down: false, left: false, right: false })
}
const onDpadKeyDown = (e) => {
  const keyMap = { ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right' }
  const dir = keyMap[e.key]
  if (!dir) return
  e.preventDefault()
  heldDpadKeys.add(dir)
  applyDpad({
    up: heldDpadKeys.has('up'),
    down: heldDpadKeys.has('down'),
    left: heldDpadKeys.has('left'),
    right: heldDpadKeys.has('right'),
  })
}
const onDpadKeyUp = (e) => {
  const keyMap = { ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right' }
  const dir = keyMap[e.key]
  if (!dir) return
  heldDpadKeys.delete(dir)
  applyDpad({
    up: heldDpadKeys.has('up'),
    down: heldDpadKeys.has('down'),
    left: heldDpadKeys.has('left'),
    right: heldDpadKeys.has('right'),
  })
}
const onDpadBlur = () => {
  if (!heldDpadKeys.size) return
  heldDpadKeys.clear()
  applyDpad({ up: false, down: false, left: false, right: false })
}

const pressBtn = (label, msg) => {
  activeBtn.value = label
  emitCodeEvent(msg)
  setTimeout(() => { if (activeBtn.value === label) activeBtn.value = '' }, 220)
}

const onKeyClick = (e, fn) => {
  if (e.detail === 0) fn()
}

const updateStick = (clientX, clientY) => {
  const maxR = 26
  const dx = clientX - stickCenter.x
  const dy = clientY - stickCenter.y
  const dist = Math.hypot(dx, dy)
  const scale = dist > maxR ? maxR / dist : 1
  const cx = dx * scale
  const cy = dy * scale
  stick.value = { x: cx, y: cy, dragging: true }
  const ax = (cx / maxR).toFixed(2)
  const ay = (cy / maxR).toFixed(2)
  emitCodeEvent(`axes = [${ax}, ${ay}]`)
}

const onStickDown = (e) => {
  e.preventDefault()
  const rect = e.currentTarget.getBoundingClientRect()
  stickCenter = { x: rect.left + rect.width / 2, y: rect.top + rect.height / 2 }
  try { e.currentTarget.setPointerCapture(e.pointerId) } catch (_) {}
  updateStick(e.clientX, e.clientY)
}
const onStickMove = (e) => {
  if (!stick.value.dragging) return
  e.preventDefault()
  updateStick(e.clientX, e.clientY)
}
const onStickUp = (e) => {
  if (!stick.value.dragging) return
  try { e.currentTarget.releasePointerCapture(e.pointerId) } catch (_) {}
  stick.value = { x: 0, y: 0, dragging: false }
  emitCodeEvent('axes = [0.00, 0.00]')
}
const onStickKeyDown = (e) => {
  const dirs = {
    ArrowLeft: [-1, 0],
    ArrowRight: [1, 0],
    ArrowUp: [0, -1],
    ArrowDown: [0, 1],
  }
  const d = dirs[e.key]
  if (!d) return
  e.preventDefault()
  stick.value = { x: d[0] * 26, y: d[1] * 26, dragging: false }
  emitCodeEvent(`axes = [${d[0].toFixed(2)}, ${d[1].toFixed(2)}]`)
}
const onStickKeyUp = (e) => {
  if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(e.key)) return
  stick.value = { x: 0, y: 0, dragging: false }
  emitCodeEvent('axes = [0.00, 0.00]')
}

const updateRightStick = (clientX, clientY) => {
  const maxR = 22
  const dx = clientX - rightStickCenter.x
  const dy = clientY - rightStickCenter.y
  const dist = Math.hypot(dx, dy)
  const scale = dist > maxR ? maxR / dist : 1
  const cx = dx * scale
  const cy = dy * scale
  rightStick.value = { x: cx, y: cy, dragging: true }
  const rx = (cx / maxR).toFixed(2)
  const ry = (cy / maxR).toFixed(2)
  emitCodeEvent(`axes[2..3] = [${rx}, ${ry}] (aim)`)
}
const onRightStickDown = (e) => {
  e.preventDefault()
  const rect = e.currentTarget.getBoundingClientRect()
  rightStickCenter = { x: rect.left + rect.width / 2, y: rect.top + rect.height / 2 }
  try { e.currentTarget.setPointerCapture(e.pointerId) } catch (_) {}
  updateRightStick(e.clientX, e.clientY)
}
const onRightStickMove = (e) => {
  if (!rightStick.value.dragging) return
  e.preventDefault()
  updateRightStick(e.clientX, e.clientY)
}
const onRightStickUp = (e) => {
  if (!rightStick.value.dragging) return
  try { e.currentTarget.releasePointerCapture(e.pointerId) } catch (_) {}
  rightStick.value = { x: 0, y: 0, dragging: false }
  emitCodeEvent('axes[2..3] = [0.00, 0.00] (aim)')
}
const onRightStickKeyDown = (e) => {
  const dirs = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }
  const d = dirs[e.key]
  if (!d) return
  e.preventDefault()
  rightStick.value = { x: d[0] * 22, y: d[1] * 22, dragging: false }
  emitCodeEvent(`axes[2..3] = [${d[0].toFixed(2)}, ${d[1].toFixed(2)}] (aim)`)
}
const onRightStickKeyUp = (e) => {
  if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(e.key)) return
  rightStick.value = { x: 0, y: 0, dragging: false }
  emitCodeEvent('axes[2..3] = [0.00, 0.00] (aim)')
}

const updateRadar = (el, clientX, clientY) => {
  const r = el.getBoundingClientRect()
  const px = Math.max(0.08, Math.min(0.92, (clientX - r.left) / r.width))
  const py = Math.max(0.18, Math.min(0.92, (clientY - r.top) / r.height))
  radarPos.value = { x: px, y: py }
  const nx = ((px - 0.5) * 2).toFixed(2)
  const ny = ((py - 0.5) * 2).toFixed(2)
  emitCodeEvent(`onPadMessage(0, { a: 'radar', x: ${nx}, y: ${ny} })`)
}
const onRadarDown = (e) => {
  e.preventDefault()
  radarDragging.value = true
  try { e.currentTarget.setPointerCapture(e.pointerId) } catch (_) {}
  updateRadar(e.currentTarget, e.clientX, e.clientY)
}
const onRadarMove = (e) => {
  if (!radarDragging.value) return
  e.preventDefault()
  updateRadar(e.currentTarget, e.clientX, e.clientY)
}
const onRadarUp = (e) => {
  if (!radarDragging.value) return
  radarDragging.value = false
  try { e.currentTarget.releasePointerCapture(e.pointerId) } catch (_) {}
}
const onRadarKeyDown = (e) => {
  const step = 0.08
  let { x, y } = radarPos.value
  if (e.key === 'ArrowLeft') x -= step
  else if (e.key === 'ArrowRight') x += step
  else if (e.key === 'ArrowUp') y -= step
  else if (e.key === 'ArrowDown') y += step
  else if (e.key === 'Home') { x = 0.5; y = 0.55 }
  else if (e.key === 'Enter' || e.key === ' ') {
    e.preventDefault()
    const nx = ((x - 0.5) * 2).toFixed(2)
    const ny = ((y - 0.5) * 2).toFixed(2)
    emitCodeEvent(`onPadMessage(0, { a: 'radar', x: ${nx}, y: ${ny} })`)
    return
  } else {
    return
  }
  e.preventDefault()
  const px = Math.max(0.08, Math.min(0.92, x))
  const py = Math.max(0.18, Math.min(0.92, y))
  radarPos.value = { x: px, y: py }
  const nx = ((px - 0.5) * 2).toFixed(2)
  const ny = ((py - 0.5) * 2).toFixed(2)
  emitCodeEvent(`onPadMessage(0, { a: 'radar', x: ${nx}, y: ${ny} })`)
}
const setBridgePower = (sys, rawVal) => {
  const val = Number(rawVal)
  bridgePower.value = { ...bridgePower.value, [sys]: val }
  emitCodeEvent(`onPadMessage(0, { a: 'power', sys: '${sys}', val: ${val} })`)
}
const toggleBridgeMode = (mode) => {
  const next = !bridgeModes.value[mode]
  bridgeModes.value = { ...bridgeModes.value, [mode]: next }
  emitCodeEvent(`onPadMessage(0, { a: 'mode', id: '${mode}', on: ${next} })`)
}

const onPeekDown = (e) => {
  e.preventDefault()
  try { e.currentTarget.setPointerCapture(e.pointerId) } catch (_) {}
  peeking.value = true
  emitCodeEvent(`onPadMessage(0, { a: 'peek', on: true })  // private to this phone`)
}
const onPeekUp = (e) => {
  if (!peeking.value) return
  try { e.currentTarget.releasePointerCapture(e.pointerId) } catch (_) {}
  peeking.value = false
  emitCodeEvent(`onPadMessage(0, { a: 'peek', on: false })`)
}
const togglePeekKey = () => {
  peeking.value = !peeking.value
  emitCodeEvent(
    peeking.value
      ? `onPadMessage(0, { a: 'peek', on: true })  // private to this phone`
      : `onPadMessage(0, { a: 'peek', on: false })`
  )
}

const onWheelDown = (e) => {
  e.preventDefault()
  try { e.currentTarget.setPointerCapture(e.pointerId) } catch (_) {}
  wheelStart = { x: e.clientX, moved: false }
  wheelDragging.value = true
}
const onWheelMove = (e) => {
  if (!wheelDragging.value) return
  e.preventDefault()
  const dx = e.clientX - wheelStart.x
  if (Math.abs(dx) > 4) wheelStart.moved = true
  const v = Math.max(-1, Math.min(1, dx / 55))
  steerVal.value = v
  emitCodeEvent(`axes[0] = ${v.toFixed(2)} (steer)`)
}
const onWheelUp = (e) => {
  if (!wheelDragging.value) return
  try { e.currentTarget.releasePointerCapture(e.pointerId) } catch (_) {}
  wheelDragging.value = false
  if (wheelStart.moved) {
    steerVal.value = 0
    emitCodeEvent('axes[0] = 0.00 (centered)')
  } else {
    steerVal.value = steerVal.value === 0 ? 0.7 : steerVal.value > 0 ? -0.7 : 0
    emitCodeEvent(`axes[0] = ${steerVal.value.toFixed(2)} (steer)`)
  }
}
const onWheelKeyDown = (e) => {
  if (e.key === 'ArrowLeft') {
    e.preventDefault()
    steerVal.value = -0.7
    emitCodeEvent('axes[0] = -0.70 (steer)')
  } else if (e.key === 'ArrowRight') {
    e.preventDefault()
    steerVal.value = 0.7
    emitCodeEvent('axes[0] = 0.70 (steer)')
  } else if (e.key === ' ' || e.key === 'Enter' || e.key === 'Escape') {
    e.preventDefault()
    steerVal.value = steerVal.value === 0 ? 0.7 : 0
    emitCodeEvent(
      steerVal.value === 0
        ? 'axes[0] = 0.00 (centered)'
        : `axes[0] = ${steerVal.value.toFixed(2)} (steer)`
    )
  }
}

const onPedalDown = (e, label, bit) => {
  e.preventDefault()
  try { e.currentTarget.setPointerCapture(e.pointerId) } catch (_) {}
  activeBtn.value = label
  emitCodeEvent(`buttons[${bit}].value = 1.00 (${label})`)
}
const onPedalUp = (e, label, bit) => {
  if (activeBtn.value !== label) return
  try { e.currentTarget.releasePointerCapture(e.pointerId) } catch (_) {}
  activeBtn.value = ''
  emitCodeEvent(`buttons[${bit}].value = 0.00 (${label})`)
}
const onPedalKeyDown = (e, label, bit) => {
  if (e.repeat) return
  activeBtn.value = label
  emitCodeEvent(`buttons[${bit}].value = 1.00 (${label})`)
}
const onPedalKeyUp = (label, bit) => {
  if (activeBtn.value !== label) return
  activeBtn.value = ''
  emitCodeEvent(`buttons[${bit}].value = 0.00 (${label})`)
}
</script>

<section class="ck-proof-strip" aria-label="Example games built with CouchKit">
  <div class="ck-proof-head">
    <span class="ck-proof-eyebrow">Playable examples</span>
    <a class="ck-proof-jump" href="#built-with-couchkit">Previews and case studies <span aria-hidden="true">↓</span></a>
  </div>
  <div class="ck-proof-grid">
    <div v-for="d in demos" :key="d.gameId" class="ck-proof-card">
      <div class="ck-proof-thumb">
        <ShowcaseMedia
          :poster="d.src"
          :video-mp4="d.videoMp4"
          :video-webm="d.videoWebm"
          :alt="d.alt"
          :poster-alt="d.posterAlt"
          :paused="Boolean(active)"
          compact
        />
        <button
          type="button"
          class="ck-proof-hit ck-proof-desktop-only"
          tabindex="-1"
          aria-hidden="true"
          @click="launchProofDemo(d, $event)"
        ></button>
        <a
          class="ck-proof-hit ck-proof-coarse-only"
          :href="withBase(d.link)"
          tabindex="-1"
          aria-hidden="true"
        ></a>
      </div>
      <div class="ck-proof-foot">
        <a class="ck-proof-title" :href="withBase(d.link)">{{ d.title }}</a>
        <BrowserPlayLauncher variant="mini" :game="d.gameId" :title="d.title" :case-study-link="d.link" />
      </div>
    </div>
  </div>
</section>

## How it works

<p class="ck-sec-lead">One TypeScript or JavaScript file runs the TV screen, and Apple TV handles rendering, audio, and controllers natively.</p>

<div class="ck-how-strip" role="group" aria-label="How CouchKit works">
  <div class="ck-how-card">
    <span class="ck-how-step">1 · Write</span>
    <h3>One file, no bundler</h3>
    <p>Start with a single file and full editor autocomplete — no bundler required. Develop and preview on <strong>macOS 13+ (Xcode 15+)</strong>; add your favorite build tools later if your game grows.</p>
  </div>
  <div class="ck-how-card">
    <span class="ck-how-step">2 · On the TV</span>
    <h3>Native 60 fps on Apple TV</h3>
    <p>Apple TV has no web browser, so CouchKit runs your game natively: smooth 2D, with optional <a :href="withBase('/guide/3d')">3D</a>.</p>
  </div>
  <div class="ck-how-card">
    <span class="ck-how-step">3 · Controllers</span>
    <h3>Gamepads or phones</h3>
    <p>Use hardware controllers already paired with Apple TV, or let friends join from Safari or Chrome for up to 16 players.</p>
  </div>
</div>

## Bluetooth gamepads and custom phone pads {#any-phone-becomes-the-controller-your-game-needs}

<div class="ck-ctrl-notes" role="group" aria-label="Supported controller modes">
  <div class="ck-ctrl-note">
    <ControllerStrip variant="hardware" />
    <h3>Hardware controllers</h3>
    <p>Pair an Xbox, PlayStation DualSense, Switch (tvOS 16+), or MFi gamepad in Apple TV Settings, or use the Siri Remote. Read all of them from <code>navigator.getGamepads()</code>, check <code>gp.style</code> for button icons, and call <code>CouchKit.haptic()</code> for rumble on controllers that support it.</p>
  </div>
  <div class="ck-ctrl-note">
    <ControllerStrip variant="phone" />
    <h3>Phone screens over Wi-Fi</h3>
    <p>Build sticks, D-pads, buzzers, or private card hands in JSON with <code>setPadLayout()</code>, or serve your own HTML, CSS, and Canvas page with <code>setPadHTML()</code>. Phone sticks and buttons feed <code>navigator.getGamepads()</code> too; custom actions arrive in <code>onPadMessage()</code> and private hands go out with <code>sendToPad()</code>.</p>
  </div>
</div>

<p class="ck-reload-more">Prefer to design a pad visually? <a :href="withBase('/pad-designer')">Open the Phone Gamepad Designer <span aria-hidden="true">→</span></a></p>

<p class="ck-pad-try">Try a phone preset below:</p>

<div class="ck-pad-tabs" role="tablist" aria-label="Phone controller presets">
  <button
    v-for="(p, idx) in padPresets"
    :id="`ck-pad-tab-${p.id}`"
    :key="p.id"
    type="button"
    role="tab"
    :aria-selected="padIdx === idx"
    :tabindex="padIdx === idx ? 0 : -1"
    :class="['ck-pad-tab', { active: padIdx === idx }]"
    @click="switchPreset(idx)"
    @keydown="onPadTabKeydown($event, idx)"
  >{{ p.name }}</button>
</div>

<div class="ck-pad-demo" role="tabpanel" :aria-labelledby="`ck-pad-tab-${padPresets[padIdx].id}`">
  <div class="ck-phone-stage">
    <div v-if="padPresets[padIdx].id === 'autorotate'" class="ck-orient-bar">
      <button
        type="button"
        class="ck-orient-btn"
        :aria-label="`Switch phone preview to ${autoOrient === 'landscape' ? 'portrait' : 'landscape'} orientation`"
        @click="toggleAutoOrient"
      >
        <span aria-hidden="true">↻</span>
        <span><strong>{{ autoOrient === 'landscape' ? 'Landscape' : 'Portrait' }}</strong> — tap to rotate</span>
      </button>
    </div>
    <div :class="['ck-phone-shell', activePhoneOrientation()]">
      <div :class="['ck-phone-frame', activePhoneOrientation()]">
        <div class="ck-phone-screen">
          <span v-show="activePhoneOrientation() === 'landscape'" class="ck-phone-land-island" aria-hidden="true"></span>
          <div v-show="activePhoneOrientation() === 'portrait'" class="ck-phone-ios-status" aria-hidden="true">
            <span>9:41</span>
            <span class="ck-phone-port-island"></span>
            <span class="ck-phone-sys-icons">
              <svg width="10" height="8" viewBox="0 0 12 9" fill="none"><path d="M1 3.2C3.8 0.9 8.2 0.9 11 3.2M2.8 5.2C4.6 3.7 7.4 3.7 9.2 5.2M4.8 7.2C5.5 6.6 6.5 6.6 7.2 7.2" stroke="currentColor" stroke-width="1.3" stroke-linecap="round"/></svg>
              <svg width="14" height="8" viewBox="0 0 16 9" fill="none"><rect x="0.7" y="1" width="12.5" height="7" rx="1.8" stroke="currentColor" stroke-width="1.1"/><rect x="2.2" y="2.5" width="9.5" height="4" rx="0.8" fill="#7cf0c8"/><path d="M14.5 3.2v2.6" stroke="currentColor" stroke-width="1.2" stroke-linecap="round"/></svg>
            </span>
          </div>
          <div class="ck-phone-bar">
            <span class="ck-phone-seat">
              <img class="ck-phone-av" :src="withBase(`/images/avatars/${lobbyAvatar}.webp`)" alt="" width="15" height="15" decoding="async" />
              <i class="ck-phone-dot" aria-hidden="true"></i>
              <span>{{ lobbyName || 'Ada' }}’s phone</span>
            </span>
            <span v-if="activePhoneOrientation() === 'portrait'" class="ck-phone-net">{{ padPresets[padIdx].id === 'custom' ? 'Bridge' : 'Connected' }}</span>
            <span v-else class="ck-phone-sys-icons" aria-hidden="true">
              <span>9:41</span>
              <svg width="10" height="8" viewBox="0 0 12 9" fill="none"><path d="M1 3.2C3.8 0.9 8.2 0.9 11 3.2M2.8 5.2C4.6 3.7 7.4 3.7 9.2 5.2M4.8 7.2C5.5 6.6 6.5 6.6 7.2 7.2" stroke="currentColor" stroke-width="1.3" stroke-linecap="round"/></svg>
              <svg width="14" height="8" viewBox="0 0 16 9" fill="none"><rect x="0.7" y="1" width="12.5" height="7" rx="1.8" stroke="currentColor" stroke-width="1.1"/><rect x="2.2" y="2.5" width="9.5" height="4" rx="0.8" fill="#7cf0c8"/><path d="M14.5 3.2v2.6" stroke="currentColor" stroke-width="1.2" stroke-linecap="round"/></svg>
            </span>
          </div>
      <div v-if="padPresets[padIdx].id === 'arcade'" class="ck-phone-body ck-row">
        <div class="ck-stick-pad">
          <div
            class="ck-stick-ring"
            tabindex="0"
            role="group"
            aria-label="Thumbstick — drag or press Arrow keys"
            @pointerdown="onStickDown"
            @pointermove="onStickMove"
            @pointerup="onStickUp"
            @pointercancel="onStickUp"
            @keydown="onStickKeyDown"
            @keyup="onStickKeyUp"
          >
            <div
              class="ck-stick-knob"
              :class="{ dragging: stick.dragging }"
              :style="{ transform: `translate(${stick.x}px, ${stick.y}px)` }"
            ></div>
          </div>
          <span>DRAG STICK</span>
        </div>
        <div class="ck-abxy">
          <button type="button" class="ck-b ck-gold" :class="{ hit: activeBtn==='Y' }" @pointerdown="pressBtn('Y', 'buttons[3].pressed = true (Y)')" @click="onKeyClick($event, () => pressBtn('Y', 'buttons[3].pressed = true (Y)'))">Y</button>
          <button type="button" class="ck-b ck-red" :class="{ hit: activeBtn==='B' }" @pointerdown="pressBtn('B', 'buttons[1].pressed = true (B)')" @click="onKeyClick($event, () => pressBtn('B', 'buttons[1].pressed = true (B)'))">B</button>
          <button type="button" class="ck-b ck-blue" :class="{ hit: activeBtn==='X' }" @pointerdown="pressBtn('X', 'buttons[2].pressed = true (X)')" @click="onKeyClick($event, () => pressBtn('X', 'buttons[2].pressed = true (X)'))">X</button>
          <button type="button" class="ck-b ck-green" :class="{ hit: activeBtn==='A' }" @pointerdown="pressBtn('A', 'buttons[0].pressed = true (A)')" @click="onKeyClick($event, () => pressBtn('A', 'buttons[0].pressed = true (A)'))">A</button>
        </div>
      </div>
      <div v-else-if="padPresets[padIdx].id === 'dualstick'" class="ck-phone-body ck-row ck-dual-body">
        <div class="ck-dual-col">
          <button
            type="button"
            class="ck-shoulder-btn"
            :class="{ hit: activeBtn==='DUAL_DASH' }"
            @pointerdown="pressBtn('DUAL_DASH', 'buttons[4].pressed = true (DASH)')"
            @click="onKeyClick($event, () => pressBtn('DUAL_DASH', 'buttons[4].pressed = true (DASH)'))"
          >DASH</button>
          <div
            class="ck-stick-ring sm"
            tabindex="0"
            role="group"
            aria-label="Left Move stick — drag or press Arrow keys"
            @pointerdown="onStickDown"
            @pointermove="onStickMove"
            @pointerup="onStickUp"
            @pointercancel="onStickUp"
            @keydown="onStickKeyDown"
            @keyup="onStickKeyUp"
          >
            <div
              class="ck-stick-knob"
              :class="{ dragging: stick.dragging }"
              :style="{ transform: `translate(${stick.x}px, ${stick.y}px)` }"
            ></div>
          </div>
          <span class="ck-dual-lbl">MOVE</span>
        </div>
        <div class="ck-dual-mid" aria-hidden="true">
          <span class="ck-dual-badge">TWIN-STICK</span>
          <small>axes[0..3]</small>
        </div>
        <div class="ck-dual-col">
          <button
            type="button"
            class="ck-shoulder-btn ck-shoulder-fire"
            :class="{ hit: activeBtn==='DUAL_FIRE' }"
            @pointerdown="pressBtn('DUAL_FIRE', 'buttons[5].pressed = true (FIRE)')"
            @click="onKeyClick($event, () => pressBtn('DUAL_FIRE', 'buttons[5].pressed = true (FIRE)'))"
          >FIRE</button>
          <div
            class="ck-stick-ring sm ck-stick-aim"
            tabindex="0"
            role="group"
            aria-label="Right Aim stick — drag or press Arrow keys"
            @pointerdown="onRightStickDown"
            @pointermove="onRightStickMove"
            @pointerup="onRightStickUp"
            @pointercancel="onRightStickUp"
            @keydown="onRightStickKeyDown"
            @keyup="onRightStickKeyUp"
          >
            <div
              class="ck-stick-knob ck-knob-aim"
              :class="{ dragging: rightStick.dragging }"
              :style="{ transform: `translate(${rightStick.x}px, ${rightStick.y}px)` }"
            ></div>
          </div>
          <span class="ck-dual-lbl">AIM</span>
        </div>
      </div>
      <div v-else-if="padPresets[padIdx].id === 'dpad'" class="ck-phone-body ck-row">
        <div class="ck-stick-pad">
          <div
            class="ck-dpad-disc"
            tabindex="0"
            role="group"
            aria-label="8-way D-pad — drag across directions or press Arrow keys"
            @pointerdown="onDpadDown"
            @pointermove="onDpadMove"
            @pointerup="onDpadUp"
            @pointercancel="onDpadUp"
            @keydown="onDpadKeyDown"
            @keyup="onDpadKeyUp"
            @blur="onDpadBlur"
          >
            <span class="ck-dpad-arm up" :class="{ on: dpadDirs.up }" aria-hidden="true">▲</span>
            <span class="ck-dpad-arm down" :class="{ on: dpadDirs.down }" aria-hidden="true">▼</span>
            <span class="ck-dpad-arm left" :class="{ on: dpadDirs.left }" aria-hidden="true">◀</span>
            <span class="ck-dpad-arm right" :class="{ on: dpadDirs.right }" aria-hidden="true">▶</span>
            <span class="ck-dpad-hub" aria-hidden="true"></span>
          </div>
          <span>8-WAY D-PAD</span>
        </div>
        <div class="ck-dpad-btns">
          <button
            type="button"
            class="ck-arcade-btn ck-red"
            :class="{ hit: activeBtn==='B_DASH' }"
            @pointerdown="pressBtn('B_DASH', 'buttons[1].pressed = true (B · DASH)')"
            @click="onKeyClick($event, () => pressBtn('B_DASH', 'buttons[1].pressed = true (B · DASH)'))"
          >
            <strong>B</strong>
            <small>DASH</small>
          </button>
          <button
            type="button"
            class="ck-arcade-btn ck-green"
            :class="{ hit: activeBtn==='A_JUMP' }"
            @pointerdown="pressBtn('A_JUMP', 'buttons[0].pressed = true (A · JUMP)')"
            @click="onKeyClick($event, () => pressBtn('A_JUMP', 'buttons[0].pressed = true (A · JUMP)'))"
          >
            <strong>A</strong>
            <small>JUMP</small>
          </button>
        </div>
      </div>
      <div v-else-if="padPresets[padIdx].id === 'autorotate' && autoOrient === 'landscape'" class="ck-phone-body ck-row">
        <div class="ck-auto-left">
          <button
            type="button"
            class="ck-shoulder-btn"
            :class="{ hit: activeBtn==='DASH' }"
            @pointerdown="pressBtn('DASH', 'buttons[4].pressed = true (DASH)')"
            @click="onKeyClick($event, () => pressBtn('DASH', 'buttons[4].pressed = true (DASH)'))"
          >DASH</button>
          <div
            class="ck-stick-ring sm"
            tabindex="0"
            role="group"
            aria-label="Thumbstick — drag or press Arrow keys"
            @pointerdown="onStickDown"
            @pointermove="onStickMove"
            @pointerup="onStickUp"
            @pointercancel="onStickUp"
            @keydown="onStickKeyDown"
            @keyup="onStickKeyUp"
          >
            <div
              class="ck-stick-knob"
              :class="{ dragging: stick.dragging }"
              :style="{ transform: `translate(${stick.x}px, ${stick.y}px)` }"
            ></div>
          </div>
        </div>
        <div class="ck-dpad-btns">
          <button
            type="button"
            class="ck-arcade-btn ck-red"
            :class="{ hit: activeBtn==='FIRE' }"
            @pointerdown="pressBtn('FIRE', 'buttons[1].pressed = true (FIRE)')"
            @click="onKeyClick($event, () => pressBtn('FIRE', 'buttons[1].pressed = true (FIRE)'))"
          >
            <strong>FIRE</strong>
          </button>
          <button
            type="button"
            class="ck-arcade-btn ck-green"
            :class="{ hit: activeBtn==='JUMP' }"
            @pointerdown="pressBtn('JUMP', 'buttons[0].pressed = true (JUMP)')"
            @click="onKeyClick($event, () => pressBtn('JUMP', 'buttons[0].pressed = true (JUMP)'))"
          >
            <strong>JUMP</strong>
          </button>
        </div>
      </div>
      <div v-else-if="padPresets[padIdx].id === 'autorotate' && autoOrient === 'portrait'" class="ck-phone-body ck-col ck-auto-portrait">
        <div class="ck-auto-center">
          <div class="ck-prompt">Weapon loadout</div>
          <div class="ck-auto-wpns" role="group" aria-label="Weapon loadout">
            <button
              v-for="(w, wi) in ['Laser', 'Spread', 'Wave']"
              :key="w"
              type="button"
              class="ck-choice"
              :class="{ hit: activeBtn===w, picked: autoWeapon===wi }"
              :aria-pressed="autoWeapon===wi"
              @pointerdown="autoWeapon = wi; pressBtn(w, `onPadMessage(0, { a: 'answer', choice: ${wi} })  // ${w}`)"
              @click="onKeyClick($event, () => { autoWeapon = wi; pressBtn(w, `onPadMessage(0, { a: 'answer', choice: ${wi} })  // ${w}`) })"
            >{{ w }}</button>
          </div>
        </div>
        <div class="ck-auto-thumbrow">
          <div
            class="ck-dpad-disc sm"
            tabindex="0"
            role="group"
            aria-label="8-way D-pad — drag across directions or press Arrow keys"
            @pointerdown="onDpadDown"
            @pointermove="onDpadMove"
            @pointerup="onDpadUp"
            @pointercancel="onDpadUp"
            @keydown="onDpadKeyDown"
            @keyup="onDpadKeyUp"
            @blur="onDpadBlur"
          >
            <span class="ck-dpad-arm up" :class="{ on: dpadDirs.up }" aria-hidden="true">▲</span>
            <span class="ck-dpad-arm down" :class="{ on: dpadDirs.down }" aria-hidden="true">▼</span>
            <span class="ck-dpad-arm left" :class="{ on: dpadDirs.left }" aria-hidden="true">◀</span>
            <span class="ck-dpad-arm right" :class="{ on: dpadDirs.right }" aria-hidden="true">▶</span>
            <span class="ck-dpad-hub" aria-hidden="true"></span>
          </div>
          <button
            type="button"
            class="ck-portrait-fire ck-red"
            :class="{ hit: activeBtn==='P_FIRE' }"
            @pointerdown="pressBtn('P_FIRE', 'buttons[1].pressed = true (FIRE)')"
            @click="onKeyClick($event, () => pressBtn('P_FIRE', 'buttons[1].pressed = true (FIRE)'))"
          >FIRE</button>
        </div>
      </div>
      <div v-else-if="padPresets[padIdx].id === 'cards'" class="ck-phone-body ck-col ck-cards-body">
        <button
          type="button"
          class="ck-cards-tray"
          :aria-pressed="peeking"
          :aria-label="peeking ? 'Hide private hole cards A♠ K♥' : 'Hold to peek private hole cards'"
          @pointerdown="onPeekDown"
          @pointerup="onPeekUp"
          @pointercancel="onPeekUp"
          @click="onKeyClick($event, togglePeekKey)"
        >
          <div class="ck-cards-pair" aria-hidden="true">
            <span :class="['ck-pcard', { face: peeking }]">{{ peeking ? 'A♠' : '✦' }}</span>
            <span :class="['ck-pcard ck-heart', { face: peeking }]">{{ peeking ? 'K♥' : '✦' }}</span>
          </div>
          <span class="ck-tray-hint">{{ peeking ? 'Release to hide' : 'Hold to peek' }}</span>
        </button>
        <div class="ck-bet-controls">
          <div class="ck-bet-stepper" role="group" aria-label="Bet amount">
            <button
              type="button"
              class="ck-step-btn"
              :class="{ hit: activeBtn==='BET_DN' }"
              aria-label="Decrease bet"
              @pointerdown="stepBet(-10)"
              @click="onKeyClick($event, () => stepBet(-10))"
            >−</button>
            <div class="ck-bet-readout">
              <small>BET</small>
              <strong>${{ betAmt }}</strong>
            </div>
            <button
              type="button"
              class="ck-step-btn"
              :class="{ hit: activeBtn==='BET_UP' }"
              aria-label="Increase bet"
              @pointerdown="stepBet(10)"
              @click="onKeyClick($event, () => stepBet(10))"
            >+</button>
          </div>
          <div class="ck-bet-row">
            <button type="button" class="ck-pill ck-red" :class="{ hit: activeBtn==='FOLD' }" @pointerdown="pressBtn('FOLD', `onPadMessage(0, { a: 'fold' })`)" @click="onKeyClick($event, () => pressBtn('FOLD', `onPadMessage(0, { a: 'fold' })`))">FOLD</button>
            <button type="button" class="ck-pill ck-blue" :class="{ hit: activeBtn==='CALL' }" @pointerdown="pressBtn('CALL', `onPadMessage(0, { a: 'call' })`)" @click="onKeyClick($event, () => pressBtn('CALL', `onPadMessage(0, { a: 'call' })`))">CALL</button>
            <button type="button" class="ck-pill ck-green" :class="{ hit: activeBtn==='RAISE' }" @pointerdown="pressBtn('RAISE', `onPadMessage(0, { a: 'raise', amt: ${betAmt} })`)" @click="onKeyClick($event, () => pressBtn('RAISE', `onPadMessage(0, { a: 'raise', amt: ${betAmt} })`))">RAISE</button>
          </div>
        </div>
      </div>
      <div v-else-if="padPresets[padIdx].id === 'trivia'" class="ck-phone-body ck-col ck-trivia-body">
        <div class="ck-prompt">Which planet has the most moons?</div>
        <button type="button" class="ck-buzzer" :class="{ hit: activeBtn==='BUZZ' }" @pointerdown="pressBtn('BUZZ', `onPadMessage(0, { a: 'buzz' })`)" @click="onKeyClick($event, () => pressBtn('BUZZ', `onPadMessage(0, { a: 'buzz' })`))">BUZZ IN</button>
        <div class="ck-choices" role="group" aria-label="Trivia answer choices">
          <button
            v-for="(c, ci) in ['Jupiter', 'Saturn', 'Uranus', 'Neptune']"
            :key="c"
            type="button"
            class="ck-choice"
            :class="{ hit: activeBtn===c, picked: pickedChoice===ci }"
            :aria-pressed="pickedChoice===ci"
            @pointerdown="pickedChoice = ci; pressBtn(c, `onPadMessage(0, { a: 'answer', choice: ${ci} })  // ${c}`)"
            @click="onKeyClick($event, () => { pickedChoice = ci; pressBtn(c, `onPadMessage(0, { a: 'answer', choice: ${ci} })  // ${c}`) })"
          >{{ c }}</button>
        </div>
      </div>
      <div v-else-if="padPresets[padIdx].id === 'lobby'" class="ck-phone-body ck-col ck-lobby">
        <div class="ck-lobby-title">CARD NIGHT · SELFIE LOBBY</div>
        <div class="ck-lobby-selfies" role="group" aria-label="Choose selfie avatar">
          <button
            v-for="s in selfieCast"
            :key="s.id"
            type="button"
            class="ck-selfie-btn"
            :class="{ on: lobbyAvatar === s.id }"
            :aria-label="`Use ${s.name}'s selfie avatar`"
            :aria-pressed="lobbyAvatar === s.id"
            @pointerdown="lobbyPickSelfie(s)"
            @click="onKeyClick($event, () => lobbyPickSelfie(s))"
          >
            <img :src="withBase(`/images/avatars/${s.id}.webp`)" :alt="s.name" width="38" height="38" decoding="async" />
          </button>
        </div>
        <input
          v-model="lobbyName"
          class="ck-lobby-name"
          maxlength="18"
          aria-label="Player name"
          @change="lobbyNameCommit"
          @keydown.enter="$event.target.blur()"
        />
        <div class="ck-lobby-swatches" role="group" aria-label="Player color">
          <button
            v-for="sw in lobbySwatches"
            :key="sw.hex"
            type="button"
            class="ck-lobby-sw"
            :class="{ on: lobbyColor === sw.hex }"
            :style="{ background: sw.hex }"
            :aria-label="`${sw.name} color`"
            :aria-pressed="lobbyColor === sw.hex"
            @pointerdown="lobbyPickColor(sw.hex)"
            @click="onKeyClick($event, () => lobbyPickColor(sw.hex))"
          ></button>
        </div>
        <div class="ck-lobby-actions">
          <button type="button" class="ck-pill ck-green ck-lobby-btn" :class="{ hit: activeBtn==='READY', confirmed: lobbyReady }" :aria-pressed="lobbyReady" @pointerdown="lobbyToggleReady" @click="onKeyClick($event, lobbyToggleReady)"><template v-if="lobbyReady">READY <span aria-hidden="true">✓</span></template><template v-else>TAP WHEN READY</template></button>
          <button v-if="lobbyReady" type="button" class="ck-pill ck-gold ck-lobby-btn" :class="{ hit: activeBtn==='START' }" @pointerdown="lobbyStart" @click="onKeyClick($event, lobbyStart)">START GAME</button>
        </div>
        <div class="ck-tray-hint">{{ lobbyReady ? 'Ready — your selfie is on the TV' : 'Pick a selfie' }}</div>
      </div>
      <div v-else-if="padPresets[padIdx].id === 'racer'" class="ck-phone-body ck-row">
        <button
          type="button"
          class="ck-pedal ck-red"
          :class="{ hit: activeBtn==='BRAKE' }"
          @pointerdown="onPedalDown($event, 'BRAKE', 6)"
          @pointerup="onPedalUp($event, 'BRAKE', 6)"
          @pointercancel="onPedalUp($event, 'BRAKE', 6)"
          @keydown.space.prevent="onPedalKeyDown($event, 'BRAKE', 6)"
          @keydown.enter.prevent="onPedalKeyDown($event, 'BRAKE', 6)"
          @keyup.space.prevent="onPedalKeyUp('BRAKE', 6)"
          @keyup.enter.prevent="onPedalKeyUp('BRAKE', 6)"
        >BRAKE</button>
        <div class="ck-wheel-wrap">
          <div
            class="ck-wheel"
            :class="{ dragging: wheelDragging }"
            :style="{ transform: `rotate(${steerVal * 60}deg)` }"
            tabindex="0"
            role="slider"
            aria-label="Steering wheel — drag or press Left and Right Arrow keys"
            :aria-valuemin="-1"
            :aria-valuemax="1"
            :aria-valuenow="Number(steerVal.toFixed(2))"
            @pointerdown="onWheelDown"
            @pointermove="onWheelMove"
            @pointerup="onWheelUp"
            @pointercancel="onWheelUp"
            @keydown="onWheelKeyDown"
          >
            <div class="ck-wheel-bar"></div>
          </div>
          <span>DRAG OR TAP WHEEL</span>
        </div>
        <button
          type="button"
          class="ck-pedal ck-green"
          :class="{ hit: activeBtn==='GAS' }"
          @pointerdown="onPedalDown($event, 'GAS', 7)"
          @pointerup="onPedalUp($event, 'GAS', 7)"
          @pointercancel="onPedalUp($event, 'GAS', 7)"
          @keydown.space.prevent="onPedalKeyDown($event, 'GAS', 7)"
          @keydown.enter.prevent="onPedalKeyDown($event, 'GAS', 7)"
          @keyup.space.prevent="onPedalKeyUp('GAS', 7)"
          @keyup.enter.prevent="onPedalKeyUp('GAS', 7)"
        >GAS</button>
      </div>
      <div v-else class="ck-phone-body ck-col ck-bridge-body">
        <div
          class="ck-radar-box"
          tabindex="0"
          role="application"
          aria-roledescription="2D radar pad"
          aria-label="Sector radar — tap, drag, or press Arrow keys to send coordinates to TV"
          @pointerdown="onRadarDown"
          @pointermove="onRadarMove"
          @pointerup="onRadarUp"
          @pointercancel="onRadarUp"
          @keydown="onRadarKeyDown"
        >
          <div class="ck-radar-hud">
            <span>SECTOR RADAR</span>
            <span>{{ ((radarPos.x - 0.5) * 2).toFixed(2) }}, {{ ((radarPos.y - 0.5) * 2).toFixed(2) }}</span>
          </div>
          <div class="ck-radar-ring r1" aria-hidden="true"></div>
          <div class="ck-radar-ring r2" aria-hidden="true"></div>
          <div
            class="ck-radar-ping"
            :style="{ left: `${(radarPos.x * 100).toFixed(1)}%`, top: `${(radarPos.y * 100).toFixed(1)}%` }"
            aria-hidden="true"
          ></div>
        </div>
        <div class="ck-bridge-sliders">
          <label class="ck-bridge-sl">
            <span>SHIELDS</span>
            <input type="range" min="0" max="100" :value="bridgePower.shields" @input="setBridgePower('shields', $event.target.value)" />
            <span class="ck-bridge-val">{{ bridgePower.shields }}%</span>
          </label>
          <label class="ck-bridge-sl">
            <span>THRUST</span>
            <input type="range" min="0" max="100" :value="bridgePower.thrust" @input="setBridgePower('thrust', $event.target.value)" />
            <span class="ck-bridge-val">{{ bridgePower.thrust }}%</span>
          </label>
          <label class="ck-bridge-sl">
            <span>COMMS</span>
            <input type="range" min="0" max="100" :value="bridgePower.comms" @input="setBridgePower('comms', $event.target.value)" />
            <span class="ck-bridge-val">{{ bridgePower.comms }}%</span>
          </label>
        </div>
        <div class="ck-bridge-modes" role="group" aria-label="Ship systems">
          <button
            v-for="m in ['cloak', 'scan', 'lock']"
            :key="m"
            type="button"
            class="ck-bridge-pill"
            :class="{ on: bridgeModes[m] }"
            :aria-pressed="bridgeModes[m]"
            @click="toggleBridgeMode(m)"
          >{{ m.toUpperCase() }}</button>
        </div>
        <button
          type="button"
          class="ck-bridge-act"
          :class="{ hit: activeBtn==='TRANSMIT' }"
          @pointerdown="pressBtn('TRANSMIT', `onPadMessage(0, { a: 'transmit', x: ${((radarPos.x - 0.5) * 2).toFixed(2)}, y: ${((radarPos.y - 0.5) * 2).toFixed(2)} })`)"
          @click="onKeyClick($event, () => pressBtn('TRANSMIT', `onPadMessage(0, { a: 'transmit', x: ${((radarPos.x - 0.5) * 2).toFixed(2)}, y: ${((radarPos.y - 0.5) * 2).toFixed(2)} })`))"
        >TRANSMIT TO TV</button>
      </div>
          <div class="ck-phone-home" aria-hidden="true"></div>
        </div>
      </div>
    </div>
    <div class="ck-event-bar" aria-live="polite">
      <code v-if="padIsCode">{{ padEvent }}</code>
      <span v-else class="ck-event-idle">{{ padEvent }}</span>
    </div>
  </div>
  <div class="ck-pad-code">
    <div class="ck-code-head">{{ padPresets[padIdx].id === 'custom' ? 'Custom HTML phone UI' : 'Controller layout' }}</div>
    <pre><code>{{ padPresets[padIdx].config }}</code></pre>
  </div>
</div>

<p class="ck-reload-more">Swap phone layouts between rounds or send private cards to one player. <a :href="withBase('/guide/controllers')">Read the Gamepads &amp; Phone Controllers guide <span aria-hidden="true">→</span></a></p>

## Built-in sound and music, or bring your own

<p class="ck-sec-lead">Start with zero audio files, or bundle your own .m4a, .wav, .caf, or .mp3 tracks. Music dips on its own when something big happens. Tap one to hear it.</p>

<FoleySoundboard compact />

<p class="ck-reload-more"><a :href="withBase('/guide/audio-and-foley')">Read the Audio &amp; Foley guide <span aria-hidden="true">→</span></a></p>

## Live reload on Mac

<p class="ck-sec-lead">Playtest on your Mac while friends hold real phones.</p>

<div class="ck-reload">
  <div class="ck-term" role="region" aria-label="couchkit-preview terminal output">
    <div class="ck-term-bar" aria-hidden="true"><span></span><span></span><span></span></div>
<pre><code><span class="ck-t-cmd">$ swift run couchkit-preview game.ts --watch</span>
CouchKit Phone Pad URL: http://192.0.2.23:7742/pad
[couchkit-preview] Watching game.ts for changes
<span class="ck-t-ok">[couchkit-preview] Reloaded game.ts</span>
<span class="ck-t-err">[couchkit-preview] Reload failed — keeping previous version running.
  game.ts:42: error: SyntaxError: Unexpected token '}'</span>
<span class="ck-t-ok">[couchkit-preview] Reloaded game.ts</span></code></pre>
  </div>
  <ul class="ck-reload-points">
    <li>Phones stay connected across saves — nobody has to re-scan the QR code.</li>
    <li>A typo doesn't end the session: the last working version keeps running and the error prints in your terminal.</li>
    <li>Anything you save sticks across reloads, so a few lines can drop you back into the round you're tuning.</li>
    <li>The Mac preview runs the same script and Canvas2D API as Apple TV. It draws with CoreGraphics, while Apple TV uses Metal by default, so check speed and final pixels on a real TV.</li>
  </ul>
</div>

<p class="ck-reload-more"><a :href="withBase('/guide/live-reload')">Read the Live Reload guide <span aria-hidden="true">→</span></a></p>

## Built with CouchKit

<p class="ck-sec-lead">Playable examples from the repo. Open one in your browser, expand a preview, or read how it works.</p>

<div class="ck-gallery">
  <figure v-for="d in demos" :key="d.title" class="ck-card">
    <div class="ck-thumb-wrap">
      <ShowcaseMedia
        :poster="d.src"
        :video-mp4="d.videoMp4"
        :video-webm="d.videoWebm"
        :alt="d.alt"
        :poster-alt="d.posterAlt"
        :paused="Boolean(active)"
      />
      <button type="button" class="ck-thumb-btn" @click="openLightbox(d, $event)" :aria-label="`Enlarge ${d.title} preview`">
        <span class="ck-zoom-pill"><span class="ck-zoom-desktop">Click to enlarge</span><span class="ck-zoom-touch">Expand</span></span>
      </button>
    </div>
    <figcaption>
      <div class="ck-card-copy">
        <div class="ck-card-head">
          <div class="ck-card-title">{{ d.title }}</div>
          <span class="ck-phone-chip">{{ d.phoneHighlight }}</span>
        </div>
        <p class="ck-card-desc">{{ d.desc }}</p>
      </div>
      <div class="ck-card-actions">
        <BrowserPlayLauncher :game="d.gameId" :title="d.title" :case-study-link="d.link" />
        <a class="ck-case-link" :href="withBase(d.link)">Case study <span aria-hidden="true">→</span></a>
      </div>
    </figcaption>
  </figure>
</div>

<p class="ck-gallery-prov">Captured live from the CouchKit examples with each game's real phone controller UI.</p>

<Teleport to="body">
  <div
    v-if="active"
    ref="lightboxEl"
    class="ck-lightbox"
    role="dialog"
    aria-modal="true"
    :aria-label="active.title"
    @click.self="closeLightbox(true)"
    @keydown="onLightboxKeydown"
  >
    <div class="ck-lightbox-inner">
      <button ref="lightboxCloseBtn" type="button" class="ck-lightbox-close" @click="closeLightbox(true)" aria-label="Close"><span aria-hidden="true">×</span></button>
      <ShowcaseMedia
        class="ck-lightbox-media"
        :poster="active.src"
        :video-mp4="active.videoMp4"
        :video-webm="active.videoWebm"
        :alt="active.alt"
        :poster-alt="active.posterAlt"
        eager
      />
      <div class="ck-lightbox-meta">
        <div><strong>{{ active.title }}</strong> <span aria-hidden="true">·</span> {{ active.desc }}</div>
        <div class="ck-lightbox-cmds">
          <BrowserPlayLauncher :game="active.gameId" :title="active.title" :case-study-link="active.link" :restore-el="lightboxOpener" @open="closeLightbox(false)" />
          <a class="ck-lb-case-link" :href="withBase(active.link)" @click="closeLightbox(true)" style="color:#7cf0c8;font-weight:600;">Read case study <span aria-hidden="true">→</span></a>
        </div>
      </div>
    </div>
  </div>
</Teleport>

## Who it's for

<p class="ck-sec-lead">Build something for your own living room in an afternoon, or ship one to the App Store.</p>

<div class="ck-tracks">
  <div class="ck-track hobby">
    <div class="ck-track-eyebrow">Living Room &amp; Game Night</div>
    <h3>Make a game for your own couch</h3>
    <ul class="ck-track-points">
      <li>
        <span class="ck-track-ico" aria-hidden="true"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><polyline points="16 18 22 12 16 6"/><polyline points="8 6 2 12 8 18"/></svg></span>
        <div><strong>An afternoon project.</strong> <span>One file is a whole game, and the examples are there to copy from.</span></div>
      </li>
      <li>
        <span class="ck-track-ico" aria-hidden="true"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><path d="M12 3l1.9 5.8a2 2 0 0 0 1.3 1.3L21 12l-5.8 1.9a2 2 0 0 0-1.3 1.3L12 21l-1.9-5.8a2 2 0 0 0-1.3-1.3L3 12l5.8-1.9a2 2 0 0 0 1.3-1.3Z"/></svg></span>
        <div><strong>Free on your own Apple TV.</strong> <span>Install over Wi-Fi with Xcode 15+ and a free Apple Account; installs expire after 7 days (re-install anytime).</span></div>
      </li>
      <li>
        <span class="ck-track-ico" aria-hidden="true"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><rect x="2" y="4" width="20" height="14" rx="2.5"/><path d="M8 21h8"/></svg></span>
        <div><strong>Everyone already has a controller.</strong> <span>Grab a Bluetooth gamepad you own or let friends scan the TV from Safari or Chrome. No extra hardware to buy.</span></div>
      </li>
    </ul>
    <div class="ck-track-foot">
      <a :href="withBase('/guide/apple-tv-setup')">Wireless Apple TV setup <span aria-hidden="true">→</span></a>
    </div>
  </div>

  <div class="ck-track webdev">
    <div class="ck-track-eyebrow">Indie &amp; Web Developers</div>
    <h3>Ship a couch game to the App Store</h3>
    <ul class="ck-track-points">
      <li>
        <span class="ck-track-ico" aria-hidden="true"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><polygon points="12 2 2 7 12 12 22 7 12 2"/><polyline points="2 17 12 22 22 17"/><polyline points="2 12 12 17 22 12"/></svg></span>
        <div><strong>Web skills carry over.</strong> <span>Canvas drawing and the standard Gamepad API, running natively on Apple TV.</span></div>
      </li>
      <li>
        <span class="ck-track-ico" aria-hidden="true"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><rect x="6" y="2" width="12" height="20" rx="2.5"/><circle cx="12" cy="18" r="1"/></svg></span>
        <div><strong>Up to 16 players in one room.</strong> <span>Phones, the Siri Remote, and Bluetooth gamepads work side by side. iCloud saves and Game Center are built in.</span></div>
      </li>
      <li>
        <span class="ck-track-ico" aria-hidden="true"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/><polyline points="9 12 11 14 15 10"/></svg></span>
        <div><strong>Built for App Review.</strong> <span>Includes Siri Remote support, automated frame-rate checks, and an App Store submission checklist.</span></div>
      </li>
    </ul>
    <div class="ck-track-foot">
      <a :href="withBase('/guide/security-and-fit')">App Store &amp; fit checklist <span aria-hidden="true">→</span></a>
    </div>
  </div>
</div>

<section class="ck-cta-band" aria-label="Get started on your Mac">
  <div class="ck-cta-head">
    <img class="ck-cta-logo" :src="withBase('/logo.svg')" alt="" width="36" height="36" loading="lazy" decoding="async" />
    <h2>Run it on your Mac</h2>
  </div>
  <p class="ck-cta-lead">No Apple TV required. Launch a live game window in two commands and join from any phone on your Wi-Fi:</p>

```bash
git clone https://github.com/CouchKit/CouchKit.git && cd CouchKit
swift run couchkit-preview Examples/CouchPoker/game.ts --watch
```

  <div class="ck-cta-row">
    <div class="ck-cta-btns">
      <a class="ck-cta-btn primary" :href="withBase('/guide/quickstart')">Read the Quickstart</a>
      <a class="ck-cta-btn secondary" href="https://github.com/CouchKit/CouchKit" target="_blank" rel="noopener">View on GitHub <span aria-hidden="true">↗</span></a>
    </div>
    <p class="ck-cta-note">Free &amp; open source (MIT) · macOS 13+ with Xcode 15+ · <a :href="withBase('/guide/apple-tv-setup')">Apple TV Setup <span aria-hidden="true">→</span></a></p>
  </div>
</section>

<style>
/* Home 6-size scale: 32px (h2), 20px (h3), 17px (section lead & card titles), 15px/23px (body), 13px (captions/chips), 12px (device chrome) */

.vp-doc .ck-sec-lead {
  margin: 0 0 20px;
  max-width: 62ch;
  font-size: 17px;
  line-height: 26px;
  color: var(--vp-c-text-2);
}

@media (max-width: 680px) {
  .vp-doc .ck-sec-lead {
    font-size: 15px;
    line-height: 23px;
  }
}

/* 1. Compact 4-Game Proof Strip directly below the hero */
.ck-proof-strip {
  margin: 8px 0 0;
  padding-top: 20px;
  border-top: 1px solid var(--ck-card-border);
}

.ck-proof-head {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  justify-content: space-between;
  gap: 8px 16px;
  margin-bottom: 12px;
}

.ck-proof-eyebrow {
  font-size: 13px;
  font-weight: 700;
  letter-spacing: 0.05em;
  text-transform: uppercase;
  color: var(--vp-c-text-2);
}

.ck-proof-jump {
  font-size: 13px;
  font-weight: 600;
  color: var(--vp-c-brand-1);
  text-decoration: none;
}

.ck-proof-jump:hover {
  text-decoration: underline;
}

.ck-proof-grid {
  display: grid;
  grid-template-columns: repeat(5, minmax(0, 1fr));
  gap: 14px;
}

@media (max-width: 1024px) {
  .ck-proof-grid {
    grid-template-columns: repeat(3, minmax(0, 1fr));
  }
}

@media (max-width: 680px) {
  .ck-proof-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

.ck-proof-card {
  display: flex;
  flex-direction: column;
  border-radius: var(--ck-radius-card);
  border: 1px solid var(--ck-card-border);
  background: var(--vp-c-bg-soft);
  overflow: hidden;
}

.ck-proof-thumb {
  position: relative;
  display: block;
  width: 100%;
  aspect-ratio: 16 / 9;
  padding: 0;
  border: none;
  border-bottom: 1px solid var(--ck-card-border);
  background: #070b14;
  overflow: hidden;
}

.ck-proof-hit {
  position: absolute;
  inset: 0;
  z-index: 2;
  display: block;
  width: 100%;
  height: 100%;
  padding: 0;
  border: none;
  background: transparent;
  cursor: pointer;
}

.ck-proof-hit:focus-visible {
  outline: 2px solid var(--vp-c-brand-1);
  outline-offset: -2px;
}

.ck-proof-coarse-only {
  display: none;
}

@media (hover: none) and (pointer: coarse) and (max-width: 959px) {
  .ck-proof-desktop-only {
    display: none;
  }
  .ck-proof-coarse-only {
    display: block;
  }
}

.ck-proof-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 10px 12px;
}

.ck-proof-title {
  font-size: 15px;
  font-weight: 700;
  line-height: 1.25;
  color: var(--vp-c-text-1) !important;
  text-decoration: none !important;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.ck-proof-title:hover {
  color: var(--vp-c-brand-1) !important;
}

/* 2. Plain 3-Step How It Works Strip */
.ck-how-strip {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: var(--ck-grid-gap);
}

@media (max-width: 760px) {
  .ck-how-strip {
    grid-template-columns: 1fr;
  }
}

.ck-how-card {
  padding: var(--ck-pad-card);
  border-radius: var(--ck-radius-card);
  border: 1px solid var(--ck-card-border);
  background: var(--vp-c-bg-soft);
}

.ck-how-step {
  display: inline-block;
  margin-bottom: 6px;
  font-size: 12px;
  font-weight: 700;
  letter-spacing: 0.06em;
  text-transform: uppercase;
  color: var(--vp-c-brand-1);
}

.ck-how-card h3 {
  margin: 0 0 8px !important;
  padding: 0 !important;
  border: none !important;
  font-size: 17px;
  font-weight: 700;
  line-height: 1.3;
  letter-spacing: -0.01em;
}

.vp-doc .ck-how-card p {
  margin: 0;
  font-size: 15px;
  line-height: 23px;
  color: var(--vp-c-text-2);
}

/* 2b. Quiet two-column controller breakdown (no extra card chrome) */
.ck-ctrl-notes {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 16px 32px;
  margin: 14px 0 20px;
  padding: 16px 0;
  border-top: 1px solid var(--ck-card-border);
  border-bottom: 1px solid var(--ck-card-border);
}

@media (max-width: 720px) {
  .ck-ctrl-notes {
    grid-template-columns: 1fr;
    gap: 16px;
  }
}

.vp-doc .ck-ctrl-note h3 {
  margin: 0 0 6px;
  padding: 0;
  border: none;
  font-size: 17px;
  font-weight: 700;
  line-height: 1.3;
  letter-spacing: -0.01em;
  color: var(--vp-c-text-1);
}

.vp-doc .ck-ctrl-note p {
  margin: 0;
  font-size: 15px;
  line-height: 23px;
  color: var(--vp-c-text-2);
}

.vp-doc .ck-pad-try {
  margin: 0 0 12px;
  font-size: 13px;
  line-height: 20px;
  color: var(--vp-c-text-2);
}

/* 3. Who It's For (Two-Audience Cards) */
.ck-tracks {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: var(--ck-grid-gap);
}

@media (max-width: 720px) {
  .ck-tracks {
    grid-template-columns: 1fr;
  }
}

.ck-track {
  background: var(--vp-c-bg-soft);
  border: 1px solid var(--ck-card-border);
  border-radius: var(--ck-radius-card);
  padding: var(--ck-pad-card);
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.ck-track.hobby {
  border-top: 3px solid #087a5b;
}

.dark .ck-track.hobby {
  border-top-color: #7cf0c8;
}

.ck-track.webdev {
  border-top: 3px solid #0369a1;
}

.dark .ck-track.webdev {
  border-top-color: #5cb8ff;
}

.ck-track-eyebrow {
  font-size: 13px;
  font-weight: 700;
  text-transform: uppercase;
  letter-spacing: 0.06em;
}

.ck-track.hobby .ck-track-eyebrow { color: #047857; }
.dark .ck-track.hobby .ck-track-eyebrow { color: #7cf0c8; }
.ck-track.webdev .ck-track-eyebrow { color: #0369a1; }
.dark .ck-track.webdev .ck-track-eyebrow { color: #5cb8ff; }

.ck-track h3 {
  margin: -4px 0 0 !important;
  padding: 0 !important;
  border: none !important;
  font-size: 20px;
  font-weight: 700;
  letter-spacing: -0.015em;
  line-height: 1.25;
}

.ck-track-points {
  list-style: none !important;
  margin: 0 !important;
  padding: 0 !important;
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.ck-track-points li {
  margin: 0 !important;
  display: grid;
  grid-template-columns: 26px 1fr;
  gap: 10px;
  align-items: start;
  font-size: 15px;
  line-height: 23px;
}

.ck-track-ico {
  width: 26px;
  height: 26px;
  border-radius: var(--ck-radius-chip);
  display: flex;
  align-items: center;
  justify-content: center;
  margin-top: 1px;
}

.ck-track.hobby .ck-track-ico { background: rgba(16, 185, 129, 0.14); color: #047857; }
.dark .ck-track.hobby .ck-track-ico { color: #7cf0c8; }
.ck-track.webdev .ck-track-ico { background: rgba(59, 130, 246, 0.14); color: #0369a1; }
.dark .ck-track.webdev .ck-track-ico { color: #5cb8ff; }

.ck-track-points strong { color: var(--vp-c-text-1); }
.ck-track-points span { color: var(--vp-c-text-2); }

.ck-track-foot {
  margin-top: auto;
  padding-top: 12px;
  border-top: 1px solid var(--ck-card-border);
  font-size: 13px;
  font-weight: 600;
}

/* 4. Upgraded Built with CouchKit Gallery */
.ck-gallery {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: var(--ck-grid-gap);
  margin: 0 0 14px;
}

@media (max-width: 680px) {
  .ck-gallery {
    grid-template-columns: 1fr;
  }
}

.ck-card {
  margin: 0;
  display: flex;
  flex-direction: column;
  border-radius: var(--ck-radius-card);
  border: 1px solid var(--ck-card-border);
  background: var(--vp-c-bg-soft);
  overflow: hidden;
}

.ck-thumb-wrap {
  position: relative;
  display: block;
  width: 100%;
  aspect-ratio: 16 / 9;
  border-bottom: 1px solid var(--ck-card-border);
  background: #070b14;
  overflow: hidden;
}

.ck-thumb-btn {
  position: absolute;
  inset: 0;
  z-index: 2;
  display: block;
  width: 100%;
  height: 100%;
  padding: 0;
  border: none;
  background: transparent;
  cursor: zoom-in;
}

.ck-thumb-btn:focus-visible {
  outline: 2px solid var(--vp-c-brand-1);
  outline-offset: -2px;
}

.ck-zoom-pill {
  position: absolute;
  left: 8px;
  top: 8px;
  padding: 3px 10px;
  border-radius: 999px;
  font-size: 11.5px;
  font-weight: 600;
  color: #fff;
  background: rgba(10, 15, 25, 0.82);
  border: 1px solid rgba(255, 255, 255, 0.2);
  backdrop-filter: blur(6px);
  transition: opacity 0.15s ease;
}

@media (hover: hover) and (pointer: fine) {
  .ck-zoom-pill {
    opacity: 0;
  }
  .ck-thumb-btn:hover .ck-zoom-pill,
  .ck-thumb-btn:focus-visible .ck-zoom-pill {
    opacity: 1;
  }
}

.ck-zoom-touch {
  display: none;
}

.ck-card figcaption {
  flex: 1;
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  gap: 14px;
  padding: 16px 18px 18px;
}

.ck-card-copy {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.ck-card-head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 6px 10px;
}

.ck-card-title {
  font-size: 17px;
  font-weight: 700;
  line-height: 1.3;
  color: var(--vp-c-text-1);
}

.ck-phone-chip {
  display: inline-flex;
  align-items: center;
  padding: 3px 9px;
  border-radius: 999px;
  font-size: 11.5px;
  font-weight: 600;
  line-height: 1.2;
  color: var(--vp-c-brand-1);
  background: var(--vp-c-brand-soft);
  white-space: nowrap;
}

.vp-doc .ck-card-desc {
  margin: 0;
  font-size: 15px;
  line-height: 23px;
  color: var(--vp-c-text-2);
}

.ck-card-actions {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}

.ck-case-link {
  font-size: 13px;
  font-weight: 600;
  white-space: nowrap;
}

.vp-doc .ck-gallery-prov {
  margin: 0;
  font-size: 13px;
  line-height: 1.5;
  color: var(--vp-c-text-2);
}

@media (hover: none) and (pointer: coarse) and (max-width: 959px) {
  .ck-zoom-desktop {
    display: none;
  }
  .ck-zoom-touch {
    display: inline;
  }
  .ck-card-actions {
    display: block;
  }
  .ck-card-actions .ck-case-link,
  .ck-lb-case-link {
    display: none;
  }
}

@media (max-width: 680px) and (hover: hover) {
  .ck-card-actions .ck-case-link {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    min-height: 44px;
    padding: 8px 14px;
    border-radius: var(--ck-radius-inner);
    border: 1px solid var(--ck-card-border);
    background: var(--vp-c-bg);
    font-size: 13px;
    text-decoration: none;
  }
}

/* Lightbox */
.ck-lightbox {
  --vp-c-text-1: #f1f5f9;
  --vp-c-text-2: #cbd5e1;
  --vp-c-brand-1: #7cf0c8;
  --vp-c-brand-soft: rgba(124, 240, 200, 0.16);
  position: fixed;
  inset: 0;
  z-index: 9999;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 24px;
  background: rgba(5, 8, 15, 0.86);
  backdrop-filter: blur(8px);
  overflow-y: auto;
  overscroll-behavior: contain;
}

.ck-lightbox-inner {
  position: relative;
  max-width: min(1160px, 95vw);
  max-height: 92dvh;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.ck-lightbox-inner .ck-lightbox-media {
  width: min(100%, calc(74dvh * 16 / 9));
  margin: 0 auto;
  border-radius: 12px;
  border: 1px solid rgba(255, 255, 255, 0.16);
  box-shadow: 0 20px 60px rgba(0, 0, 0, 0.6);
}

.ck-lightbox-close {
  position: absolute;
  top: 10px;
  right: 10px;
  z-index: 5;
  width: 38px;
  height: 38px;
  border-radius: 999px;
  border: 1px solid rgba(255, 255, 255, 0.28);
  background: rgba(16, 24, 39, 0.92);
  color: #fff;
  font-size: 22px;
  line-height: 1;
  cursor: pointer;
}

.ck-lightbox-close:focus-visible {
  outline: 2px solid #7cf0c8;
  outline-offset: 2px;
}

@media (orientation: landscape) and (max-height: 540px) {
  .ck-lightbox {
    align-items: flex-start;
    padding: 14px;
  }
  .ck-lightbox-inner {
    max-height: none;
  }
  .ck-lightbox-inner .ck-lightbox-media {
    width: min(100%, calc(54dvh * 16 / 9));
  }
}

.ck-lightbox-meta {
  color: #e5edf8;
  font-size: 15px;
  line-height: 23px;
}

.ck-lightbox-cmds {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px 20px;
  margin-top: 6px;
  font-size: 13px;
  color: #b7c5db;
}

.ck-lightbox-cmds code {
  padding: 2px 6px;
  border-radius: var(--ck-radius-chip);
  background: rgba(255, 255, 255, 0.1);
  color: #7cf0c8;
}

/* 5. Interactive Phone Controller Demo */
.ck-pad-tabs {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  margin: 0 0 14px;
}

.ck-pad-tab {
  padding: 7px 14px;
  border-radius: 999px;
  border: 1px solid var(--ck-card-border);
  background: var(--vp-c-bg-soft);
  color: var(--vp-c-text-2);
  font-size: 13px;
  font-weight: 600;
  cursor: pointer;
  touch-action: manipulation;
  transition: all 0.15s ease;
}

.ck-pad-tab.active,
.ck-pad-tab:hover {
  border-color: var(--vp-c-brand-1);
  color: var(--vp-c-text-1);
  background: var(--vp-c-brand-soft);
}

.ck-pad-tab:focus-visible {
  outline: 2px solid var(--vp-c-brand-1);
  outline-offset: 3px;
}

.ck-pad-demo {
  display: grid;
  grid-template-columns: minmax(280px, 1.05fr) minmax(280px, 1fr);
  gap: var(--ck-grid-gap);
  align-items: stretch;
  margin: 0 0 14px;
}

@media (max-width: 900px) {
  .ck-pad-demo {
    grid-template-columns: 1fr;
  }
}

.ck-phone-stage {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 12px;
  min-height: 552px;
  padding: var(--ck-pad-card);
  border-radius: var(--ck-radius-card);
  border: 1px solid var(--ck-card-border);
  background: radial-gradient(120% 90% at 50% 0%, rgba(124, 240, 200, 0.08), transparent 65%), var(--vp-c-bg-soft);
}

@media (max-width: 640px) {
  .ck-phone-stage {
    min-height: 540px;
  }
}

.ck-phone-shell {
  position: relative;
  display: flex;
  align-items: center;
  justify-content: center;
  max-width: 100%;
  transition: width 0.2s ease;
}

.ck-phone-shell.landscape {
  width: min(100%, 440px);
}

.ck-phone-shell.portrait {
  width: min(100%, 242px);
}

.ck-phone-shell.portrait::before {
  content: '';
  position: absolute;
  left: -3px;
  top: 90px;
  width: 3px;
  height: 28px;
  border-radius: 2px 0 0 2px;
  background: #475569;
  box-shadow: 0 36px 0 #475569;
}

.ck-phone-shell.portrait::after {
  content: '';
  position: absolute;
  right: -3px;
  top: 112px;
  width: 3px;
  height: 44px;
  border-radius: 0 2px 2px 0;
  background: #475569;
}

.ck-phone-shell.landscape::before {
  content: '';
  position: absolute;
  top: -3px;
  left: 76px;
  width: 28px;
  height: 3px;
  border-radius: 2px 2px 0 0;
  background: #475569;
  box-shadow: 36px 0 0 #475569;
}

.ck-phone-shell.landscape::after {
  content: '';
  position: absolute;
  bottom: -3px;
  left: 104px;
  width: 44px;
  height: 3px;
  border-radius: 0 0 2px 2px;
  background: #475569;
}

.ck-phone-frame {
  padding: 6px;
  background: linear-gradient(145deg, #3c4860, #161e2e 46%, #2a354b);
  color: #eef4ff;
  box-shadow:
    0 22px 46px rgba(0, 0, 0, 0.56),
    0 0 0 1px rgba(255, 255, 255, 0.16),
    inset 0 1px 0 rgba(255, 255, 255, 0.22);
  overflow: hidden;
  display: flex;
  flex-direction: column;
  user-select: none;
  -webkit-user-select: none;
  transition: width 0.2s ease, height 0.2s ease, border-radius 0.2s ease;
}

.ck-phone-frame.landscape {
  width: 100%;
  height: 224px;
  border-radius: 30px;
}

.ck-phone-frame.portrait {
  width: 100%;
  height: 468px;
  border-radius: 36px;
}

.ck-phone-screen {
  position: relative;
  flex: 1;
  min-height: 0;
  background: #0a101d;
  color: #eef4ff;
  overflow: hidden;
  display: flex;
  flex-direction: column;
}

.ck-phone-frame.landscape .ck-phone-screen {
  border-radius: 24px;
  padding-left: 18px;
}

.ck-phone-frame.portrait .ck-phone-screen {
  border-radius: 30px;
}

.ck-phone-land-island {
  position: absolute;
  left: 6px;
  top: 50%;
  transform: translateY(-50%);
  width: 9.5px;
  height: 44px;
  border-radius: 999px;
  background: #02040a;
  border: 1px solid rgba(255, 255, 255, 0.08);
  display: flex;
  align-items: flex-end;
  justify-content: center;
  padding-bottom: 5px;
  z-index: 3;
}

.ck-phone-land-island::after {
  content: '';
  width: 4px;
  height: 4px;
  border-radius: 50%;
  background: radial-gradient(circle at 35% 35%, #38bdf8, #0f172a 70%);
}

.ck-phone-ios-status {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 7px 15px 4px;
  font-size: 10px;
  line-height: 1;
  font-weight: 700;
  color: #e2e8f0;
  flex-shrink: 0;
}

.ck-phone-port-island {
  width: 56px;
  height: 13px;
  border-radius: 999px;
  background: #02040a;
  border: 1px solid rgba(255, 255, 255, 0.08);
  display: flex;
  align-items: center;
  justify-content: flex-end;
  padding-right: 5px;
}

.ck-phone-port-island::after {
  content: '';
  width: 4.5px;
  height: 4.5px;
  border-radius: 50%;
  background: radial-gradient(circle at 35% 35%, #38bdf8, #0f172a 70%);
}

.ck-phone-sys-icons {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 9.5px;
  font-weight: 600;
  color: #cbd5e1;
}

.ck-phone-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 5px 12px;
  font-size: 11px;
  line-height: 1.2;
  color: #93a8ca;
  background: rgba(255, 255, 255, 0.035);
  border-bottom: 1px solid rgba(255, 255, 255, 0.075);
  white-space: nowrap;
  flex-shrink: 0;
}

.ck-phone-frame.landscape .ck-phone-bar {
  padding: 5px 13px 4px 6px;
}

.ck-phone-seat {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  font-weight: 650;
  color: #eaf2ff;
}

.ck-phone-dot {
  display: inline-block;
  width: 5.5px;
  height: 5.5px;
  border-radius: 50%;
  background: #34d399;
  box-shadow: 0 0 5px #34d399;
  flex-shrink: 0;
}

.ck-phone-av {
  width: 15px;
  height: 15px;
  border-radius: 50%;
  object-fit: cover;
  border: 1px solid #7cf0c8;
  flex-shrink: 0;
}

.ck-phone-net {
  font-size: 10px;
  font-weight: 600;
  color: #7cf0c8;
  opacity: 0.9;
}

.ck-phone-home {
  width: 34%;
  max-width: 84px;
  height: 3.5px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.28);
  margin: 0 auto 5px;
  flex-shrink: 0;
}

.ck-phone-body {
  flex: 1;
  min-height: 0;
  display: flex;
  padding: 10px 14px 8px;
  gap: 12px;
  align-items: center;
  justify-content: space-between;
}

.ck-phone-frame.landscape .ck-phone-body {
  padding: 8px 15px 6px 8px;
}

@media (max-width: 480px) {
  .ck-phone-frame.landscape {
    height: 214px;
  }
  .ck-phone-frame.landscape .ck-phone-body {
    padding: 7px 10px 5px 6px;
    gap: 8px;
  }
  .ck-pedal {
    width: 54px;
  }
  .ck-wheel {
    width: 82px;
    height: 82px;
  }
  .ck-dual-mid {
    display: none;
  }
}

.ck-phone-body.ck-col {
  flex-direction: column;
  justify-content: space-between;
  padding: 12px 13px 10px;
  gap: 9px;
}

/* Dual Stick preset */
.ck-dual-body {
  justify-content: space-between;
}

.ck-dual-col {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 5px;
}

.ck-dual-lbl {
  font-size: 9px;
  font-weight: 700;
  letter-spacing: 0.08em;
  color: #93a8ca;
}

.ck-dual-mid {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 4px;
  font-family: var(--vp-font-family-mono);
  font-size: 9px;
  color: #7c93b5;
}

.ck-dual-badge {
  padding: 2px 7px;
  border-radius: 5px;
  background: rgba(255, 255, 255, 0.05);
  border: 1px solid rgba(255, 255, 255, 0.09);
  font-weight: 700;
}

.ck-shoulder-fire {
  border-color: rgba(248, 113, 113, 0.5) !important;
  background: linear-gradient(180deg, #991b1b, #7f1d1d) !important;
}

.ck-stick-ring.ck-stick-aim {
  border-color: rgba(92, 184, 255, 0.48);
  background: rgba(92, 184, 255, 0.08);
}

.ck-stick-knob.ck-knob-aim {
  background: linear-gradient(135deg, #5cb8ff, #a78bfa);
}

/* Custom HTML App: Bridge Console preset */
.ck-bridge-body {
  gap: 10px !important;
}

.ck-radar-box {
  position: relative;
  width: 100%;
  height: 132px;
  border-radius: 12px;
  border: 1px solid rgba(124, 240, 200, 0.3);
  background: radial-gradient(circle at center, rgba(124, 240, 200, 0.14) 0%, rgba(124, 240, 200, 0.04) 48%, #07111e 78%);
  overflow: hidden;
  cursor: crosshair;
  touch-action: none;
}

.ck-radar-hud {
  position: absolute;
  top: 6px;
  left: 8px;
  right: 8px;
  display: flex;
  justify-content: space-between;
  font-family: var(--vp-font-family-mono);
  font-size: 9px;
  font-weight: 600;
  color: #7cf0c8;
  pointer-events: none;
}

.ck-radar-ring {
  position: absolute;
  left: 50%;
  top: 52%;
  transform: translate(-50%, -50%);
  border-radius: 50%;
  border: 1px solid rgba(124, 240, 200, 0.22);
  pointer-events: none;
}

.ck-radar-ring.r1 { width: 104px; height: 104px; }
.ck-radar-ring.r2 { width: 58px; height: 58px; }

.ck-radar-ping {
  position: absolute;
  width: 14px;
  height: 14px;
  border-radius: 50%;
  border: 2px solid #7cf0c8;
  background: rgba(124, 240, 200, 0.26);
  transform: translate(-50%, -50%);
  box-shadow: 0 0 12px rgba(124, 240, 200, 0.65);
  pointer-events: none;
}

.ck-bridge-sliders {
  width: 100%;
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.ck-bridge-sl {
  display: grid;
  grid-template-columns: 50px 1fr 30px;
  align-items: center;
  gap: 7px;
  font-size: 9.5px;
  font-weight: 700;
  color: #b7c8e0;
}

.ck-bridge-sl input[type='range'] {
  width: 100%;
  accent-color: #7cf0c8;
  margin: 0;
  cursor: pointer;
}

.ck-bridge-val {
  text-align: right;
  font-family: var(--vp-font-family-mono);
  color: #7cf0c8;
}

.ck-bridge-modes {
  width: 100%;
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 6px;
}

.ck-bridge-pill {
  border: 1px solid rgba(148, 163, 184, 0.24);
  background: rgba(255, 255, 255, 0.05);
  color: #cbd5e1;
  border-radius: 8px;
  padding: 7px 4px;
  font-size: 9.5px;
  font-weight: 800;
  cursor: pointer;
  touch-action: manipulation;
}

.ck-bridge-pill.on {
  border-color: #7cf0c8;
  background: rgba(124, 240, 200, 0.16);
  color: #7cf0c8;
}

.ck-bridge-act {
  width: 100%;
  border: none;
  border-radius: 10px;
  padding: 9px;
  background: linear-gradient(135deg, #f59e0b, #f97316);
  color: #140a02;
  font-size: 10.5px;
  font-weight: 800;
  letter-spacing: 0.05em;
  cursor: pointer;
  touch-action: manipulation;
  transition: transform 0.1s ease;
}

.ck-bridge-act.hit {
  transform: scale(0.95);
  filter: brightness(1.15);
}

.ck-stick-pad {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  line-height: 1.2;
  letter-spacing: 0.06em;
  color: #8fa2c2;
  cursor: pointer;
}

.ck-stick-ring {
  width: 92px;
  height: 92px;
  border-radius: 50%;
  border: 2px solid rgba(124, 240, 200, 0.35);
  background: rgba(124, 240, 200, 0.06);
  display: flex;
  align-items: center;
  justify-content: center;
  cursor: grab;
  touch-action: none;
}

.ck-stick-ring:active { cursor: grabbing; }

.ck-stick-knob {
  width: 40px;
  height: 40px;
  border-radius: 50%;
  background: linear-gradient(135deg, #7cf0c8, #5cb8ff);
  box-shadow: 0 4px 12px rgba(92, 184, 255, 0.4);
  pointer-events: none;
  transition: transform 0.14s ease-out;
}

.ck-stick-knob.dragging { transition: none; }

.ck-abxy {
  display: grid;
  grid-template-columns: repeat(2, 46px);
  gap: 10px;
}

.ck-b {
  width: 46px;
  height: 46px;
  border-radius: 50%;
  border: none;
  font-weight: 700;
  font-size: 15px;
  line-height: 1.2;
  color: #fff;
  cursor: pointer;
  touch-action: manipulation;
  transition: transform 0.1s ease;
}

.ck-b:focus-visible,
.ck-pill:focus-visible,
.ck-buzzer:focus-visible,
.ck-choice:focus-visible,
.ck-pedal:focus-visible,
.ck-cards-tray:focus-visible,
.ck-lobby-sw:focus-visible,
.ck-stick-ring:focus-visible,
.ck-wheel:focus-visible,
.ck-dpad-disc:focus-visible,
.ck-arcade-btn:focus-visible,
.ck-shoulder-btn:focus-visible,
.ck-portrait-fire:focus-visible,
.ck-grip-chip:focus-visible,
.ck-orient-btn:focus-visible,
.ck-step-btn:focus-visible,
.ck-selfie-btn:focus-visible,
.ck-radar-box:focus-visible,
.ck-bridge-pill:focus-visible,
.ck-bridge-act:focus-visible {
  outline: 2px solid #7cf0c8;
  outline-offset: 2px;
}

.ck-b.hit,
.ck-buzzer.hit,
.ck-pill.hit,
.ck-choice.hit,
.ck-pedal.hit,
.ck-arcade-btn.hit,
.ck-shoulder-btn.hit,
.ck-portrait-fire.hit,
.ck-step-btn.hit {
  transform: scale(0.94);
  filter: brightness(1.08);
}

.ck-orient-bar {
  display: flex;
  justify-content: center;
  width: 100%;
}

.ck-orient-btn {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  padding: 6px 13px;
  border-radius: 999px;
  border: 1px solid var(--vp-c-brand-1);
  background: var(--vp-c-brand-soft);
  color: var(--vp-c-text-1);
  font-size: 13px;
  line-height: 1.3;
  cursor: pointer;
  touch-action: manipulation;
  transition: transform 0.12s ease;
}

.ck-orient-btn:hover {
  transform: translateY(-1px);
}

.ck-grip-chip {
  padding: 2px 7px;
  border-radius: 5px;
  border: 1px solid rgba(124, 240, 200, 0.45);
  background: rgba(124, 240, 200, 0.14);
  color: #7cf0c8;
  font: inherit;
  font-size: 11px;
  font-weight: 700;
  cursor: pointer;
  touch-action: manipulation;
}

.ck-dpad-disc {
  position: relative;
  width: 108px;
  height: 108px;
  border-radius: 50%;
  background: rgba(255, 255, 255, 0.045);
  border: 1px solid rgba(255, 255, 255, 0.09);
  cursor: pointer;
  touch-action: none;
  flex-shrink: 0;
}

.ck-dpad-disc.sm {
  width: 96px;
  height: 96px;
}

.ck-dpad-arm,
.ck-dpad-hub {
  position: absolute;
  width: 34%;
  height: 34%;
  background: linear-gradient(180deg, #2d374b, #1c2333);
  color: #9fb0cc;
  font-size: 12px;
  font-weight: 700;
  display: flex;
  align-items: center;
  justify-content: center;
  pointer-events: none;
  transition: background 0.07s ease, color 0.07s ease;
}

.ck-dpad-arm {
  border-radius: 8px;
  box-shadow: inset 0 -2px 0 rgba(0, 0, 0, 0.35);
}

.ck-dpad-arm.up { left: 33%; top: 2%; }
.ck-dpad-arm.down { left: 33%; bottom: 2%; }
.ck-dpad-arm.left { left: 2%; top: 33%; }
.ck-dpad-arm.right { right: 2%; top: 33%; }
.ck-dpad-hub {
  left: 33%;
  top: 33%;
  border-radius: 3px;
}

.ck-dpad-arm.on {
  background: linear-gradient(135deg, #7cf0c8, #5cb8ff);
  color: #05131f;
  box-shadow: 0 0 12px rgba(124, 240, 200, 0.45);
}

.ck-dpad-btns {
  display: flex;
  align-items: center;
  gap: 10px;
}

.ck-arcade-btn {
  width: 62px;
  height: 62px;
  border-radius: 16px;
  border: none;
  color: #fff;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 1px;
  cursor: pointer;
  touch-action: manipulation;
  transition: transform 0.1s ease;
}

.ck-arcade-btn strong {
  font-size: 15px;
  font-weight: 700;
  line-height: 1.1;
}

.ck-arcade-btn small {
  font-size: 10px;
  font-weight: 700;
  letter-spacing: 0.05em;
  opacity: 1;
}

.ck-auto-left {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 7px;
}

.ck-stick-ring.sm {
  width: 82px;
  height: 82px;
}

.ck-shoulder-btn {
  padding: 5px 12px;
  border-radius: 8px;
  border: 1px solid rgba(124, 240, 200, 0.35);
  background: rgba(124, 240, 200, 0.12);
  color: #dffcf2;
  font-size: 11px;
  font-weight: 700;
  line-height: 1.2;
  cursor: pointer;
  touch-action: manipulation;
}

.ck-phone-body.ck-auto-portrait {
  padding: 10px 11px 12px;
  gap: 10px;
}

.ck-auto-center {
  width: 100%;
  padding: 8px;
  border-radius: var(--ck-radius-inner);
  background: rgba(255, 255, 255, 0.04);
  border: 1px solid rgba(255, 255, 255, 0.08);
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.ck-auto-wpns {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 4px;
}

.ck-auto-thumbrow {
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  margin-top: auto;
}

.ck-portrait-fire {
  flex: 1;
  height: 92px;
  border-radius: 14px;
  border: none;
  color: #fff;
  font-size: 15px;
  font-weight: 700;
  letter-spacing: 0.04em;
  cursor: pointer;
  touch-action: manipulation;
  transition: transform 0.1s ease;
}
.ck-choice.picked { border-color: #7cf0c8; background: rgba(124, 240, 200, 0.2); color: #fff; }
.ck-gold { background: #d99b18; color: #2b1c00; }
.ck-red { background: #c52828; }
.ck-blue { background: #1d64d0; }
.ck-green { background: #157347; }

.ck-cards-tray {
  flex: 1;
  width: 100%;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 10px;
  border: 1px dashed rgba(124, 240, 200, 0.22);
  border-radius: 12px;
  background: radial-gradient(circle at 50% 45%, rgba(16, 185, 129, 0.11), rgba(255, 255, 255, 0.02));
  padding: 10px 8px;
  font: inherit;
  color: inherit;
  cursor: pointer;
  touch-action: pan-y;
}

.ck-cards-pair {
  display: flex;
  gap: 10px;
  align-items: center;
  justify-content: center;
}

.ck-pcard {
  width: 72px;
  height: 100px;
  border-radius: var(--ck-radius-inner);
  border: 2px solid rgba(214, 178, 106, 0.42);
  background: linear-gradient(145deg, #1b3b2f, #0f241c);
  color: #d6b26a;
  display: flex;
  align-items: center;
  justify-content: center;
  font-size: 20px;
  font-weight: 700;
  box-shadow: 0 6px 14px rgba(0, 0, 0, 0.35);
  transition: all 0.15s ease;
}

.ck-pcard.face {
  background: #faf6ee;
  color: #151922;
  border-color: #d6b26a;
}

.ck-pcard.face.ck-heart { color: #c82333; }

.ck-tray-hint {
  width: 100%;
  text-align: center;
  font-size: 11.5px;
  line-height: 1.3;
  color: #9fb0cc;
}

.ck-bet-controls {
  width: 100%;
  display: flex;
  flex-direction: column;
  gap: 7px;
}

.ck-bet-stepper {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 5px 6px;
  border-radius: 10px;
  background: rgba(255, 255, 255, 0.05);
  border: 1px solid rgba(255, 255, 255, 0.09);
}

.ck-step-btn {
  width: 34px;
  height: 30px;
  border-radius: 7px;
  border: 1px solid rgba(255, 255, 255, 0.14);
  background: rgba(255, 255, 255, 0.09);
  color: #f8fafc;
  font-size: 16px;
  font-weight: 700;
  line-height: 1;
  cursor: pointer;
  touch-action: manipulation;
  transition: transform 0.1s ease;
}

.ck-bet-readout {
  display: flex;
  align-items: baseline;
  gap: 5px;
}

.ck-bet-readout small {
  font-size: 10px;
  font-weight: 700;
  letter-spacing: 0.08em;
  color: #93a8ca;
}

.ck-bet-readout strong {
  font-family: var(--vp-font-family-mono);
  font-size: 14.5px;
  font-weight: 800;
  color: #f5d365;
}

.ck-bet-row {
  display: flex;
  gap: 6px;
  width: 100%;
}

.ck-pill {
  flex: 1;
  padding: 9px 4px;
  border-radius: var(--ck-radius-inner);
  border: none;
  color: #fff;
  font-size: 12px;
  line-height: 1.2;
  font-weight: 700;
  cursor: pointer;
  touch-action: manipulation;
}

.ck-pill.ck-gold { color: #2b1c00; }

.ck-prompt {
  width: 100%;
  font-size: 12px;
  line-height: 1.35;
  text-align: center;
  color: #e2ecf8;
  padding: 7px 9px;
  border-radius: 9px;
  background: rgba(255, 255, 255, 0.045);
  border: 1px solid rgba(255, 255, 255, 0.08);
}

.ck-buzzer {
  width: 106px;
  height: 106px;
  border-radius: 50%;
  border: 4px solid #ff8c8c;
  background: radial-gradient(circle at 35% 30%, #c81e1e, #991b1b);
  color: #fff;
  font-weight: 700;
  font-size: 14.5px;
  line-height: 1.2;
  letter-spacing: 0.05em;
  cursor: pointer;
  touch-action: manipulation;
  box-shadow: 0 8px 22px rgba(220, 38, 38, 0.45);
  flex-shrink: 0;
}

.ck-choices {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 6px;
  width: 100%;
}

.ck-choice {
  padding: 8px 6px;
  border-radius: var(--ck-radius-inner);
  border: 1px solid rgba(255, 255, 255, 0.14);
  background: rgba(255, 255, 255, 0.07);
  color: #eef4ff;
  font-size: 12px;
  line-height: 1.2;
  font-weight: 600;
  cursor: pointer;
  touch-action: manipulation;
}

.ck-pedal {
  width: 66px;
  height: 118px;
  border-radius: var(--ck-radius-inner);
  border: none;
  color: #fff;
  font-weight: 700;
  font-size: 12px;
  line-height: 1.2;
  cursor: pointer;
  touch-action: manipulation;
}

.ck-wheel-wrap {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
  font-size: 12px;
  line-height: 1.2;
  letter-spacing: 0.04em;
  color: #8fa2c2;
}

.ck-wheel {
  width: 96px;
  height: 96px;
  border-radius: 50%;
  border: 9px solid #7cf0c8;
  display: flex;
  align-items: center;
  justify-content: center;
  cursor: grab;
  touch-action: none;
  transition: transform 0.2s ease;
}

.ck-wheel.dragging { cursor: grabbing; transition: none; }

.ck-wheel-bar {
  width: 100%;
  height: 7px;
  background: #5cb8ff;
  border-radius: 4px;
}

.ck-event-bar {
  width: 100%;
  min-height: 48px;
  display: flex;
  align-items: center;
  justify-content: center;
  text-align: center;
  font-size: 13px;
  line-height: 1.45;
  color: var(--vp-c-text-2);
  overflow-wrap: anywhere;
}

.ck-event-idle {
  font-size: 13px;
  line-height: 1.45;
  color: var(--vp-c-text-2);
}

.ck-event-bar code {
  font-size: 13px;
  line-height: 1.45;
}

@media (max-width: 640px) {
  .ck-event-bar {
    min-height: 68px;
  }
}

.ck-phone-body.ck-lobby {
  justify-content: space-between;
  gap: 7px;
  padding: 11px 14px 12px;
}

.ck-lobby-title {
  font-size: 11px;
  line-height: 1.2;
  font-weight: 800;
  letter-spacing: 0.1em;
  color: #d6b26a;
}

.ck-lobby-selfies {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 9px;
}

.ck-selfie-btn {
  width: 42px;
  height: 42px;
  padding: 0;
  border-radius: 50%;
  border: 2px solid rgba(255, 255, 255, 0.18);
  background: #141d2f;
  overflow: hidden;
  cursor: pointer;
  touch-action: manipulation;
  transition: transform 0.12s ease, border-color 0.12s ease, box-shadow 0.12s ease;
}

.ck-selfie-btn img {
  width: 100%;
  height: 100%;
  object-fit: cover;
  display: block;
}

.ck-selfie-btn.on {
  border-color: #7cf0c8;
  box-shadow: 0 0 0 2px rgba(124, 240, 200, 0.35);
  transform: scale(1.08);
}

.ck-lobby-name {
  width: 100%;
  padding: 4px 10px;
  border-radius: var(--ck-radius-inner);
  border: 1px solid rgba(255, 255, 255, 0.16);
  background: rgba(255, 255, 255, 0.06);
  color: #eef4ff;
  font-size: 16px;
  line-height: 1.3;
  font-weight: 600;
  text-align: center;
  user-select: text;
  -webkit-user-select: text;
}

.ck-lobby-name:focus {
  border-color: #7cf0c8;
  outline: none;
}

.ck-lobby-name:focus-visible {
  outline: 2px solid #7cf0c8;
  outline-offset: 2px;
}

.ck-lobby-swatches {
  display: flex;
  gap: 7px;
  justify-content: center;
}

.ck-lobby-sw {
  width: 26px;
  height: 26px;
  border-radius: 50%;
  border: 2px solid transparent;
  cursor: pointer;
  padding: 0;
  touch-action: manipulation;
  transition: transform 0.12s ease;
}

.ck-lobby-sw.on {
  border-color: #fff;
  transform: scale(1.12);
}

.ck-lobby-actions {
  width: 100%;
  display: flex;
  gap: 6px;
}

.ck-lobby-btn {
  flex: 1 1 0;
  width: 100%;
  padding: 8px 6px;
  font-size: 11.5px;
}

.ck-pill.confirmed { box-shadow: inset 0 0 0 2px #fff; }

.ck-pad-code {
  display: flex;
  flex-direction: column;
  border-radius: var(--ck-radius-card);
  border: 1px solid var(--ck-card-border);
  background: var(--vp-code-block-bg);
  overflow: hidden;
}

.ck-code-head {
  padding: 9px 14px;
  font-size: 12px;
  line-height: 1.4;
  font-weight: 600;
  color: var(--vp-c-text-2);
  border-bottom: 1px solid var(--ck-card-border);
}

.ck-pad-code pre {
  margin: 0;
  padding: 14px;
  overflow-x: auto;
  font-size: 12px;
  line-height: 1.55;
  color: var(--vp-c-text-1);
}

/* 6. Live Reload Section (layout preserved) */
.ck-reload {
  display: grid;
  grid-template-columns: minmax(300px, 1.15fr) minmax(260px, 1fr);
  gap: var(--ck-grid-gap);
  align-items: center;
  margin: 0 0 12px;
}

@media (max-width: 900px) {
  .ck-reload {
    grid-template-columns: 1fr;
  }
}

.ck-term {
  border-radius: var(--ck-radius-card);
  border: 1px solid #24314d;
  background: #0b111e;
  box-shadow: 0 14px 34px rgba(0, 0, 0, 0.35);
  overflow: hidden;
}

.ck-term-bar {
  display: flex;
  gap: 6px;
  padding: 9px 12px;
  background: #121a2b;
  border-bottom: 1px solid #24314d;
}

.ck-term-bar span {
  width: 10px;
  height: 10px;
  border-radius: 50%;
}

.ck-term-bar span:nth-child(1) { background: #ff5f57; }
.ck-term-bar span:nth-child(2) { background: #febc2e; }
.ck-term-bar span:nth-child(3) { background: #28c840; }

.ck-term pre {
  margin: 0 !important;
  padding: 14px 16px !important;
  background: transparent !important;
  overflow-x: auto;
  font-size: 12px;
  line-height: 1.6;
  color: #c9d6ea;
  white-space: pre;
}

.ck-term code { color: inherit; background: none; padding: 0; font-size: inherit; }
.ck-t-cmd { color: #ffffff; font-weight: 600; }
.ck-t-dim { color: #8fa2c2; font-style: italic; }
.ck-t-ok { color: #7cf0c8; }
.ck-t-err { color: #ff8a8a; }

.ck-reload-points {
  margin: 0;
  padding-left: 18px;
  font-size: 15px;
  line-height: 23px;
}

.ck-reload-points li { margin: 0 0 10px; }

.vp-doc .ck-reload-more {
  margin: 6px 0 0;
  font-size: 13px;
  line-height: 1.5;
  color: var(--vp-c-text-2);
}

.ck-reload-more a {
  font-weight: 600;
}

@media (max-width: 680px) {
  .ck-reload-more a {
    display: inline-block;
    padding: 10px 0;
    font-size: 15px;
  }
  .ck-term pre,
  .ck-pad-code pre {
    white-space: pre-wrap;
    overflow-wrap: anywhere;
    word-break: break-word;
  }
}

/* 7. Closing Mac-First CTA Band */
.ck-cta-band {
  margin: var(--ck-section-gap) 0 16px;
  padding: 28px 28px 26px;
  border-radius: var(--ck-radius-card);
  border: 1px solid var(--ck-card-border);
  background: linear-gradient(180deg, rgba(16, 185, 129, 0.07) 0%, rgba(2, 132, 199, 0.05) 100%), var(--vp-c-bg-soft);
}

.dark .ck-cta-band {
  background: linear-gradient(180deg, rgba(124, 240, 200, 0.07) 0%, rgba(92, 184, 255, 0.05) 100%), var(--vp-c-bg-soft);
}

.ck-cta-head {
  display: flex;
  align-items: center;
  gap: 12px;
  margin: 0 0 8px;
}

.ck-cta-logo {
  display: block;
  width: 36px;
  height: 36px;
  border-radius: 9px;
  flex-shrink: 0;
}

.VPHome .vp-doc .ck-cta-band h2 {
  margin: 0;
}

.vp-doc .ck-cta-lead {
  margin: 0 0 16px;
  max-width: 66ch;
  font-size: 15px;
  line-height: 23px;
  color: var(--vp-c-text-2);
}

.ck-cta-band div[class*='language-'] {
  margin: 0 0 18px;
}

.ck-cta-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 12px 20px;
}

.ck-cta-btns {
  display: flex;
  flex-wrap: wrap;
  gap: 10px;
}

.ck-cta-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-height: 40px;
  padding: 0 18px;
  border-radius: 999px;
  font-size: 14px;
  font-weight: 700;
  text-decoration: none !important;
  transition: transform 0.12s ease, background 0.15s ease, border-color 0.15s ease;
}

.ck-cta-btn:focus-visible {
  outline: 2px solid var(--vp-c-brand-1);
  outline-offset: 3px;
}

.ck-cta-btn.primary {
  background: var(--vp-button-brand-bg);
  color: var(--vp-button-brand-text) !important;
  border: 1px solid transparent;
}

.ck-cta-btn.primary:hover {
  background: var(--vp-button-brand-hover-bg);
  transform: translateY(-1px);
}

.dark .ck-cta-btn.primary {
  background: linear-gradient(135deg, #7cf0c8, #5cb8ff);
  color: #05131f !important;
}

.dark .ck-cta-btn.primary:hover {
  background: linear-gradient(135deg, #95f5d4, #76c4ff);
}

.ck-cta-btn.secondary {
  background: var(--vp-c-bg);
  color: var(--vp-c-text-1) !important;
  border: 1px solid var(--ck-card-border);
  font-weight: 600;
}

.dark .ck-cta-btn.secondary {
  background: #172237;
  border-color: #283857;
  color: #e6ecf5 !important;
}

.ck-cta-btn.secondary:hover {
  border-color: var(--vp-c-brand-1);
}

.vp-doc .ck-cta-note {
  margin: 0;
  font-size: 13px;
  line-height: 1.5;
  color: var(--vp-c-text-2);
}

@media (max-width: 680px) {
  .ck-cta-band {
    padding: 20px 18px;
  }
}

@media (prefers-reduced-motion: reduce) {
  .ck-proof-thumb img,
  .ck-thumb-btn img,
  .ck-zoom-pill,
  .ck-pad-tab,
  .ck-phone-shell,
  .ck-phone-frame,
  .ck-bridge-act,
  .ck-stick-knob,
  .ck-b,
  .ck-orient-btn,
  .ck-dpad-arm,
  .ck-dpad-hub,
  .ck-arcade-btn,
  .ck-portrait-fire,
  .ck-pcard,
  .ck-step-btn,
  .ck-wheel,
  .ck-selfie-btn,
  .ck-lobby-sw,
  .ck-cta-btn {
    transition: none !important;
  }
  .ck-proof-thumb:hover img,
  .ck-thumb-btn:hover img,
  .ck-orient-btn:hover,
  .ck-cta-btn.primary:hover,
  .ck-selfie-btn.on,
  .ck-lobby-sw.on,
  .ck-b.hit,
  .ck-buzzer.hit,
  .ck-pill.hit,
  .ck-choice.hit,
  .ck-pedal.hit,
  .ck-arcade-btn.hit,
  .ck-shoulder-btn.hit,
  .ck-portrait-fire.hit,
  .ck-step-btn.hit,
  .ck-bridge-act.hit {
    transform: none !important;
  }
}
</style>
