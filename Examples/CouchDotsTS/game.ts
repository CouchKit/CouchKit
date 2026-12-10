/// <reference path="../../Sources/CouchKit/Resources/couchkit.d.ts" />
export {};

// CouchDotsTS — Zero-build single-file TypeScript starter for CouchKit.
// Run directly with:
//   swift run couchkit-preview Examples/CouchDotsTS/game.ts --watch
// Statically check before tvOS deploy with:
//   swift run couchkit-harness --check-ts Examples/CouchDotsTS/game.ts

type GamePhase = 'lobby' | 'play' | 'over';

interface Orb {
  x: number;
  y: number;
  value: number;
  hue: number;
  pulse: number;
}

interface Spark {
  x: number;
  y: number;
  vx: number;
  vy: number;
  life: number;
  color: string;
}

interface PlayerState {
  readonly index: number;
  readonly slot: number;
  readonly isBot: boolean;
  name: string;
  color: string;
  avatar: CouchImage | null;
  x: number;
  y: number;
  vx: number;
  vy: number;
  score: number;
  dashCooldown: number;
  dashTimer: number;
  wasDash: boolean;
  wasPing: boolean;
}

const ARENA = {
  w: 1280,
  h: 720,
  padX: 72,
  padTop: 94,
  padBottom: 52,
  roundSeconds: 45,
} as const;

const PAD_SPEC = {
  title: 'CouchDots TS',
  orientation: 'auto',
  initialPhase: 'lobby',
  phases: {
    lobby: {
      orientation: 'portrait',
      widgets: [
        {
          type: 'lobby',
          id: 'lobby',
          zone: 'center',
          title: 'COUCHDOTS TS',
          subtitle: 'No-build TypeScript couch arena',
        },
      ],
    },
    play: {
      orientation: 'landscape',
      widgets: [
        {
          type: 'joystick',
          id: 'move',
          zone: 'left',
          axis: 'left',
          mode: 'dynamic',
          deadzone: 0.14,
        },
        {
          type: 'buttons',
          id: 'acts',
          zone: 'right',
          layout: 'row',
          items: [
            { id: 'dash', label: 'DASH', bit: 0, color: 'green', haptic: 'medium' },
            { id: 'honk', label: 'PING', action: 'ping', color: 'blue', haptic: 'light' },
          ],
        },
      ],
    },
  },
} satisfies CouchPadLayoutSpec;

CouchKit.setPadLayout(PAD_SPEC);

const ctx = CouchKit.canvas.getContext('2d')!;
let phase: GamePhase = 'lobby';
let players: PlayerState[] = [];
let orbs: Orb[] = [];
let sparks: Spark[] = [];
let timeLeft: number = ARENA.roundSeconds;
let lastMs: number = 0;
let roundBanner: string = '';
let bannerTimer: number = 0;
let prevKeys = { up: false, down: false, left: false, right: false, select: false, back: false };
let lastStyle: CouchPadStyle | 'kbd' = 'kbd';

function clamp<T extends number>(v: T, lo: number, hi: number): number {
  return v < lo ? lo : v > hi ? hi : v;
}

function spawnOrb(bonus: boolean = false): Orb {
  return {
    x: ARENA.padX + 40 + Math.random() * (ARENA.w - ARENA.padX * 2 - 80),
    y: ARENA.padTop + 40 + Math.random() * (ARENA.h - ARENA.padTop - ARENA.padBottom - 80),
    value: bonus ? 3 : 1,
    hue: bonus ? 46 : 162,
    pulse: Math.random() * Math.PI * 2,
  };
}

function burstSparks(x: number, y: number, color: string, count: number = 10): void {
  for (let i = 0; i < count; i++) {
    const a = (Math.PI * 2 * i) / count + Math.random() * 0.4;
    const spd = 90 + Math.random() * 190;
    sparks.push({ x, y, vx: Math.cos(a) * spd, vy: Math.sin(a) * spd, life: 0.45, color });
  }
}

const lobby = CouchKit.createLobby({
  title: 'CouchDots TS',
  subtitle: 'Zero-build single-file TypeScript starter. Scan QR or press Select / Enter.',
  minPlayers: 1,
  maxPlayers: 4,
  fillBots: true,
  playPhase: 'play',
  settings: [
    { key: 'length', label: 'Round', options: ['30s', '45s', '60s'], value: '45s' },
    { key: 'speed', label: 'Speed', options: ['Normal', 'Turbo'], value: 'Normal' },
  ],
  onStart(roster: CouchLobbySeat[], settings: { [key: string]: string }) {
    startRound(roster, settings);
  },
});

let speedScale = 1.0;

function startRound(roster: CouchLobbySeat[], settings: { [key: string]: string }): void {
  const secs = parseInt(settings.length || '45', 10);
  timeLeft = Number.isFinite(secs) ? secs : ARENA.roundSeconds;
  speedScale = settings.speed === 'Turbo' ? 1.32 : 1.0;
  players = roster.map((seat, i) => {
    const angle = (Math.PI * 2 * i) / Math.max(1, roster.length);
    return {
      index: seat.index,
      slot: seat.slot,
      isBot: seat.kind === 'bot',
      name: seat.name,
      color: seat.color,
      avatar: seat.avatar,
      x: ARENA.w / 2 + Math.cos(angle) * 210,
      y: ARENA.h / 2 + 20 + Math.sin(angle) * 140,
      vx: 0,
      vy: 0,
      score: 0,
      dashCooldown: 0,
      dashTimer: 0,
      wasDash: false,
      wasPing: false,
    };
  });
  orbs = [spawnOrb(false), spawnOrb(false), spawnOrb(false), spawnOrb(true)];
  sparks = [];
  phase = 'play';
  roundBanner = 'COLLECT THE ORBS!';
  bannerTimer = 1.6;
  CouchKit.playFoley('confirm');
  CouchKit.haptic('light');
}

CouchKit.onPadProfile((slot: number, profile: CouchPadProfile) => {
  const p = players.find((pl) => !pl.isBot && pl.slot === slot);
  if (p) {
    if (profile.name) p.name = profile.name;
    if (profile.color) p.color = profile.color;
    if (profile.avatarImage) p.avatar = profile.avatarImage;
  }
});

CouchKit.onPadMessage((slot: number, data: unknown) => {
  const msg = data as { a?: string } | null;
  if (phase === 'play' && msg && msg.a === 'ping') {
    const p = players.find((pl) => !pl.isBot && pl.slot === slot);
    if (p) {
      burstSparks(p.x, p.y, p.color, 12);
      CouchKit.playFoley('uiTick');
      CouchKit.haptic('light', slot);
    }
  }
});

window.addEventListener('keydown', (e: KeyboardEvent) => {
  lastStyle = 'kbd';
  if (phase === 'lobby') {
    if (e.code === 'ArrowUp') lobby.handleInput('up');
    else if (e.code === 'ArrowDown') lobby.handleInput('down');
    else if (e.code === 'ArrowLeft') lobby.handleInput('left');
    else if (e.code === 'ArrowRight') lobby.handleInput('right');
    else if (e.code === 'Enter' || e.code === 'Space') lobby.handleInput('select');
  } else if (phase === 'over' && (e.code === 'Enter' || e.code === 'Space' || e.code === 'Escape')) {
    phase = 'lobby';
    CouchKit.sendToPad(-1, { couchLayout: 'lobby' });
    lobby.open();
  } else if (phase === 'play' && e.code === 'Escape') {
    phase = 'lobby';
    CouchKit.sendToPad(-1, { couchLayout: 'lobby' });
    lobby.open();
  }
});

function updatePlay(dt: number, pads: (Gamepad | null)[]): void {
  timeLeft = Math.max(0, timeLeft - dt);
  if (bannerTimer > 0) bannerTimer = Math.max(0, bannerTimer - dt);

  if (timeLeft <= 0) {
    phase = 'over';
    CouchKit.playFoley('fanfare');
    CouchKit.haptic('success');
    return;
  }

  for (const p of players) {
    p.dashCooldown = Math.max(0, p.dashCooldown - dt);
    p.dashTimer = Math.max(0, p.dashTimer - dt);

    let ax = 0;
    let ay = 0;
    let wantDash = false;

    if (p.isBot) {
      // Chase nearest orb (prefer bonus orbs)
      let best: Orb | null = null;
      let bestScore = Infinity;
      for (const o of orbs) {
        const d = Math.hypot(o.x - p.x, o.y - p.y) / (o.value > 1 ? 1.45 : 1);
        if (d < bestScore) {
          bestScore = d;
          best = o;
        }
      }
      if (best) {
        const dx = best.x - p.x;
        const dy = best.y - p.y;
        const len = Math.hypot(dx, dy) || 1;
        ax = (dx / len) * 0.78;
        ay = (dy / len) * 0.78;
        if (len > 150 && p.dashCooldown <= 0 && Math.random() < dt * 0.9) {
          wantDash = true;
        }
      }
    } else {
      const gp = pads.find((g) => g && g.connected && g.index === p.slot) ?? null;
      if (gp) {
        ax = Math.abs(gp.axes[0] || 0) > 0.14 ? gp.axes[0] : 0;
        ay = Math.abs(gp.axes[1] || 0) > 0.14 ? gp.axes[1] : 0;
        if (gp.buttons[14]?.pressed) ax = -1;
        if (gp.buttons[15]?.pressed) ax = 1;
        if (gp.buttons[12]?.pressed) ay = -1;
        if (gp.buttons[13]?.pressed) ay = 1;
        const dashDown = Boolean(gp.buttons[0]?.pressed);
        if (dashDown && !p.wasDash) wantDash = true;
        p.wasDash = dashDown;
        const pingDown = Boolean(gp.buttons[2]?.pressed);
        if (pingDown && !p.wasPing) {
          burstSparks(p.x, p.y, p.color, 12);
          CouchKit.playFoley('uiTick');
          CouchKit.haptic('light', p.slot);
        }
        p.wasPing = pingDown;
      }
    }

    if (wantDash && p.dashCooldown <= 0) {
      p.dashTimer = 0.2;
      p.dashCooldown = 1.1;
      burstSparks(p.x, p.y, p.color, 6);
      if (!p.isBot) {
        CouchKit.playFoley('cardSlide');
        CouchKit.haptic('light', p.slot);
      }
    }

    const spd = (p.dashTimer > 0 ? 640 : 330) * speedScale;
    p.vx += (ax * spd - p.vx) * Math.min(1, dt * 11);
    p.vy += (ay * spd - p.vy) * Math.min(1, dt * 11);
    p.x = clamp(p.x + p.vx * dt, ARENA.padX + 22, ARENA.w - ARENA.padX - 22);
    p.y = clamp(p.y + p.vy * dt, ARENA.padTop + 22, ARENA.h - ARENA.padBottom - 22);
  }

  for (let i = 0; i < orbs.length; i++) {
    const o = orbs[i];
    o.pulse += dt * 4.5;
    for (const p of players) {
      if (Math.hypot(o.x - p.x, o.y - p.y) < 34) {
        p.score += o.value;
        burstSparks(o.x, o.y, o.value > 1 ? '#f5d365' : '#7cf0c8', o.value > 1 ? 16 : 9);
        CouchKit.playFoley(o.value > 1 ? 'chipClink' : 'confirm');
        if (!p.isBot) CouchKit.haptic(o.value > 1 ? 'medium' : 'light', p.slot);
        orbs[i] = spawnOrb(o.value > 1);
        break;
      }
    }
  }

  for (let i = sparks.length - 1; i >= 0; i--) {
    const s = sparks[i];
    s.x += s.vx * dt;
    s.y += s.vy * dt;
    s.vx *= 0.94;
    s.vy *= 0.94;
    s.life -= dt;
    if (s.life <= 0) sparks.splice(i, 1);
  }
}

function drawArena(): void {
  ctx.fillStyle = '#090f1d';
  ctx.fillRect(0, 0, ARENA.w, ARENA.h);

  // Subtle floor grid
  ctx.strokeStyle = 'rgba(124, 240, 200, 0.06)';
  ctx.lineWidth = 1;
  ctx.beginPath();
  for (let x = ARENA.padX; x <= ARENA.w - ARENA.padX; x += 64) {
    ctx.moveTo(x, ARENA.padTop);
    ctx.lineTo(x, ARENA.h - ARENA.padBottom);
  }
  for (let y = ARENA.padTop; y <= ARENA.h - ARENA.padBottom; y += 64) {
    ctx.moveTo(ARENA.padX, y);
    ctx.lineTo(ARENA.w - ARENA.padX, y);
  }
  ctx.stroke();

  // Arena frame
  ctx.strokeStyle = 'rgba(92, 184, 255, 0.28)';
  ctx.lineWidth = 2;
  ctx.strokeRect(
    ARENA.padX,
    ARENA.padTop,
    ARENA.w - ARENA.padX * 2,
    ARENA.h - ARENA.padTop - ARENA.padBottom,
  );

  // Top scoreboard bar
  ctx.fillStyle = '#f8fafc';
  ctx.font = '800 22px system-ui, sans-serif';
  ctx.textAlign = 'left';
  ctx.textBaseline = 'middle';
  ctx.fillText('COUCHDOTS TS', ARENA.padX, 46);

  const secsText = `${Math.ceil(timeLeft)}s`;
  ctx.fillStyle = timeLeft <= 10 ? '#ff6b6b' : '#7cf0c8';
  ctx.font = '800 28px ui-monospace, monospace';
  ctx.textAlign = 'center';
  ctx.fillText(secsText, ARENA.w / 2, 46);

  // Player score pills on right
  let px = ARENA.w - ARENA.padX;
  for (let i = players.length - 1; i >= 0; i--) {
    const p = players[i];
    const label = `${p.name}: ${p.score}`;
    ctx.font = '700 15px system-ui, sans-serif';
    const w = Math.max(108, ctx.measureText(label).width + 28);
    px -= w;
    ctx.fillStyle = 'rgba(20, 29, 46, 0.9)';
    ctx.beginPath();
    ctx.roundRect(px, 28, w, 36, 18);
    ctx.fill();
    ctx.strokeStyle = p.color;
    ctx.lineWidth = 1.5;
    ctx.stroke();
    ctx.fillStyle = '#f8fafc';
    ctx.textAlign = 'center';
    ctx.fillText(label, px + w / 2, 46);
    px -= 10;
  }

  // Orbs
  for (const o of orbs) {
    const r = (o.value > 1 ? 15 : 11) + Math.sin(o.pulse) * 2.2;
    ctx.fillStyle = o.value > 1 ? 'rgba(245, 211, 101, 0.25)' : 'rgba(124, 240, 200, 0.22)';
    ctx.beginPath();
    ctx.arc(o.x, o.y, r + 9, 0, Math.PI * 2);
    ctx.fill();

    ctx.fillStyle = o.value > 1 ? '#f5d365' : '#7cf0c8';
    ctx.beginPath();
    ctx.arc(o.x, o.y, r, 0, Math.PI * 2);
    ctx.fill();
  }

  // Sparks
  for (const s of sparks) {
    ctx.globalAlpha = clamp(s.life / 0.45, 0, 1);
    ctx.fillStyle = s.color;
    ctx.beginPath();
    ctx.arc(s.x, s.y, 4, 0, Math.PI * 2);
    ctx.fill();
  }
  ctx.globalAlpha = 1;

  // Players
  for (const p of players) {
    const r = p.dashTimer > 0 ? 26 : 22;
    ctx.fillStyle = p.color;
    ctx.beginPath();
    ctx.arc(p.x, p.y, r, 0, Math.PI * 2);
    ctx.fill();

    if (p.avatar && p.avatar.complete && p.avatar.width > 0) {
      ctx.save();
      ctx.beginPath();
      ctx.arc(p.x, p.y, r - 3, 0, Math.PI * 2);
      ctx.clip();
      ctx.drawImage(p.avatar, p.x - (r - 3), p.y - (r - 3), (r - 3) * 2, (r - 3) * 2);
      ctx.restore();
    } else {
      ctx.fillStyle = '#09111d';
      ctx.font = '800 16px system-ui, sans-serif';
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText(p.name.slice(0, 1).toUpperCase(), p.x, p.y + 1);
    }

    ctx.fillStyle = '#e2ecf8';
    ctx.font = '700 13px system-ui, sans-serif';
    ctx.textAlign = 'center';
    ctx.fillText(p.name, p.x, p.y + r + 15);
  }

  if (bannerTimer > 0 && roundBanner) {
    ctx.globalAlpha = clamp(bannerTimer, 0, 1);
    ctx.fillStyle = '#ffffff';
    ctx.font = '800 36px system-ui, sans-serif';
    ctx.textAlign = 'center';
    ctx.fillText(roundBanner, ARENA.w / 2, ARENA.h / 2 - 120);
    ctx.globalAlpha = 1;
  }

  if (phase === 'over') {
    ctx.fillStyle = 'rgba(9, 15, 29, 0.78)';
    ctx.fillRect(0, 0, ARENA.w, ARENA.h);
    const ranked = players.slice().sort((a, b) => b.score - a.score);
    const winner = ranked[0];
    ctx.fillStyle = '#f5d365';
    ctx.font = '800 52px system-ui, sans-serif';
    ctx.textAlign = 'center';
    ctx.fillText(`${winner ? winner.name : 'Nobody'} Wins!`, ARENA.w / 2, ARENA.h / 2 - 42);
    ctx.fillStyle = '#cbd5e1';
    ctx.font = '600 22px system-ui, sans-serif';
    const overPrompt =
      lastStyle === 'siri'
        ? 'Press Select or Menu to return to Lobby'
        : lastStyle === 'kbd'
          ? 'Press Enter or Esc to return to Lobby'
          : 'Press A or Menu to return to Lobby';
    ctx.fillText(overPrompt, ARENA.w / 2, ARENA.h / 2 + 26);
  }
}

lobby.open();

function tick(nowMs: number): void {
  const dt = lastMs ? clamp((nowMs - lastMs) / 1000, 0, 0.05) : 1 / 60;
  lastMs = nowMs;
  const pads = navigator.getGamepads();

  if (phase === 'lobby') {
    lobby.update(pads);
    const gp = pads.find((g) => g && g.connected && !g.remote && g.id !== 'Mac Keyboard') ?? null;
    if (gp) {
      const isSiri = Boolean(gp.isMicroGamepad || gp.style === 'siri');
      const useAxes = !isSiri;
      const up = Boolean(gp.buttons[12]?.pressed || (useAxes && (gp.axes[1] || 0) < -0.5));
      const down = Boolean(gp.buttons[13]?.pressed || (useAxes && (gp.axes[1] || 0) > 0.5));
      const left = Boolean(gp.buttons[14]?.pressed || (useAxes && (gp.axes[0] || 0) < -0.5));
      const right = Boolean(gp.buttons[15]?.pressed || (useAxes && (gp.axes[0] || 0) > 0.5));
      const sel = Boolean(gp.buttons[0]?.pressed);
      if (up || down || left || right || sel) lastStyle = isSiri ? 'siri' : gp.style || 'xbox';
      if (up && !prevKeys.up) lobby.handleInput('up');
      if (down && !prevKeys.down) lobby.handleInput('down');
      if (left && !prevKeys.left) lobby.handleInput('left');
      if (right && !prevKeys.right) lobby.handleInput('right');
      if (sel && !prevKeys.select) lobby.handleInput('select');
      prevKeys = { up, down, left, right, select: sel, back: false };
    }
    lobby.draw(ctx, { bg: '#090f1d', panel: '#131d33', accent: '#7cf0c8' });
  } else {
    const backDown = pads.some((g) => Boolean(g && g.connected && !g.remote && g.id !== 'Mac Keyboard' && g.buttons[9]?.pressed));
    const activePad =
      pads.find((g) =>
        Boolean(
          g &&
            g.connected &&
            !g.remote &&
            g.id !== 'Mac Keyboard' &&
            (g.buttons[0]?.pressed || g.buttons[2]?.pressed || g.buttons[9]?.pressed),
        ),
      ) ?? null;
    if (activePad) lastStyle = activePad.isMicroGamepad || activePad.style === 'siri' ? 'siri' : activePad.style || 'xbox';
    if (backDown && !prevKeys.back) {
      phase = 'lobby';
      CouchKit.sendToPad(-1, { couchLayout: 'lobby' });
      lobby.open();
      prevKeys.back = true;
    } else if (phase === 'play') {
      prevKeys.back = backDown;
      updatePlay(dt, pads);
    } else {
      prevKeys.back = backDown;
      const gp = pads.find((g) => g && g.connected && !g.remote && g.id !== 'Mac Keyboard' && g.buttons[0]?.pressed);
      if (gp && !prevKeys.select) {
        phase = 'lobby';
        CouchKit.sendToPad(-1, { couchLayout: 'lobby' });
        lobby.open();
      }
      prevKeys.select = Boolean(gp);
    }
    drawArena();
  }

  requestAnimationFrame(tick);
}

requestAnimationFrame(tick);
