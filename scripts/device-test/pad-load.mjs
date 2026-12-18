#!/usr/bin/env node
// pad-load: synthetic phones for the pad server. Each seat says hi, then streams stick samples at --hz like a phone
// held under a thumb, taps button 0 (A) for less than a frame every --tap-every ms, and pings every --ping-ms to
// time round trips. Writes one JSON report.
//
//   node scripts/device-test/pad-load.mjs --url ws://<tv>:7742/ws [--seats 4] [--hz 60] [--seconds 60]
//        [--tap-every 250] [--tap-ms 6] [--ping-ms 250] [--out report.json]
//
// --join http://<tv>:7742/... is accepted in place of --url. Needs Node 22+ (global WebSocket). The run ends after
// --seconds, or earlier when the TV sends {couchkitPadLoad: 'done'} (the DeviceTest app's padload mode does).
// Exit 1 when a seat never got one, or a socket dropped during the run.
import { readFileSync, writeFileSync } from 'node:fs';
import { randomBytes } from 'node:crypto';
import { performance } from 'node:perf_hooks';

const FRAME_MS = 1000 / 60;

function parseArgs(argv) {
  const { generator } = JSON.parse(readFileSync(new URL('./pad-load.json', import.meta.url), 'utf8'));
  const opts = { seats: 4, seconds: 60, ...generator, url: '', out: '' };
  for (let i = 0; i < argv.length; i++) {
    const key = argv[i].replace(/^--/, '');
    const val = argv[i + 1];
    switch (key) {
      case 'url': opts.url = val; i++; break;
      case 'join': opts.url = String(val).replace(/^http/, 'ws').replace(/^(wss?:\/\/[^/]+).*$/, '$1/ws'); i++; break;
      case 'seats': opts.seats = +val; i++; break;
      case 'hz': opts.hz = +val; i++; break;
      case 'seconds': opts.seconds = +val; i++; break;
      case 'tap-every': opts.tapEveryMs = +val; i++; break;
      case 'tap-ms': opts.tapMs = +val; i++; break;
      case 'ping-ms': opts.pingMs = +val; i++; break;
      case 'out': opts.out = val; i++; break;
      case 'h': case 'help':
        console.log('usage: pad-load.mjs --url ws://<tv>:7742/ws [--seats 4] [--hz 60] [--seconds 60] [--tap-every 250] [--tap-ms 6] [--ping-ms 250] [--out file]');
        process.exit(0);
        break;
      default: throw new Error(`unknown argument: ${argv[i]}`);
    }
  }
  if (!/^wss?:\/\//.test(opts.url)) throw new Error('--url ws://<tv>:<port>/ws (or --join http://...) is required');
  for (const k of ['seats', 'hz', 'seconds', 'tapEveryMs', 'tapMs', 'pingMs']) {
    if (!Number.isFinite(opts[k]) || opts[k] <= 0) throw new Error(`--${k} must be a positive number`);
  }
  return opts;
}

function percentile(sorted, p) {
  if (!sorted.length) return null;
  return sorted[Math.min(sorted.length - 1, Math.max(0, Math.ceil(p * sorted.length) - 1))];
}

function summarize(values) {
  const s = [...values].sort((a, b) => a - b);
  const round = (v) => (v == null ? null : Math.round(v * 100) / 100);
  return { count: s.length, p50: round(percentile(s, 0.5)), p95: round(percentile(s, 0.95)), p99: round(percentile(s, 0.99)), max: round(s[s.length - 1] ?? null) };
}

let finish = () => {};
let markClosing = () => {};
const finished = new Promise((resolve) => { finish = resolve; });

class Seat {
  constructor(index, opts) {
    this.index = index;
    this.opts = opts;
    this.token = randomBytes(16).toString('hex');
    this.slot = 0;
    this.samples = 0;
    this.taps = 0;
    this.pingsSent = 0;
    this.rtts = [];
    this.pending = new Map();
    this.drops = 0;
    this.errors = [];
    this.maxBuffered = 0;
    this.held = 0;
    this.lastRtt = -1;
    this.closedByUs = false;
    this.closed = false;
    this.onClose = null;
  }

  open() {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(this.opts.url);
      this.ws = ws;
      const timer = setTimeout(() => reject(new Error(`seat ${this.index}: no seat within 10 s`)), 10000);
      ws.onopen = () => ws.send(JSON.stringify({ t: 'hi', n: `Load${this.index + 1}`, tok: this.token }));
      ws.onmessage = (ev) => {
        let msg;
        try { msg = JSON.parse(ev.data); } catch { return; }
        if (msg.t === 'ok') { this.slot = msg.slot; clearTimeout(timer); resolve(); }
        else if (msg.t === 'm') {
          this.lastMessage = msg.d;
          if (msg.d && msg.d.couchkitPadLoad === 'done') { markClosing(); finish(); }
        }
        else if (msg.t === 'full') { clearTimeout(timer); reject(new Error(`seat ${this.index}: lobby full`)); }
        else if (msg.t === 'pong' && typeof msg.q === 'number') {
          const sentAt = this.pending.get(msg.q);
          if (sentAt === undefined) return;
          this.pending.delete(msg.q);
          this.lastRtt = performance.now() - sentAt;
          this.rtts.push(this.lastRtt);
        }
      };
      ws.onerror = (ev) => { this.errors.push(String(ev?.message || 'socket error')); };
      ws.onclose = () => {
        this.closed = true;
        if (!this.closedByUs) this.drops++;
        clearTimeout(timer);
        if (this.onClose) this.onClose();
        reject(new Error(`seat ${this.index}: closed`));
      };
    });
  }

  send(obj) {
    if (this.ws?.readyState !== 1) return false;
    this.ws.send(JSON.stringify(obj));
    this.maxBuffered = Math.max(this.maxBuffered, this.ws.bufferedAmount);
    return true;
  }

  sample(t) {
    // A thumb circling the stick, a quarter turn out of phase per seat.
    const a = t / 700 + this.index * Math.PI / 2;
    const mx = Math.round(Math.cos(a) * 1000) / 1000;
    const my = Math.round(Math.sin(a) * 1000) / 1000;
    const sent = this.send({ t: 's', mx, my, rx: 0, ry: 0, b: this.held, n: `Load${this.index + 1}`, c: Math.round(t * 10) / 10 });
    if (sent) this.samples++;
    return sent;
  }

  tap() {
    this.held |= 1;
    if (!this.sample(performance.now())) {
      this.held &= ~1;
      return;
    }
    this.taps++;
    setTimeout(() => { this.held &= ~1; this.sample(performance.now()); }, this.opts.tapMs);
  }

  ping() {
    const q = ++this.pingsSent;
    const c = performance.now();
    const msg = { t: 'ping', q, c };
    if (this.lastRtt >= 0) msg.r = Math.round(this.lastRtt * 10) / 10;
    if (this.send(msg)) this.pending.set(q, c);
  }

  close() {
    this.closedByUs = true;
    this.send({ t: 'bye' });
    try { this.ws.close(); } catch {}
  }

  report() {
    return {
      seat: this.index,
      slot: this.slot,
      samplesSent: this.samples,
      tapsSent: this.taps,
      pingsSent: this.pingsSent,
      pongsMissing: this.pending.size,
      rttMs: summarize(this.rtts),
      rttOverFrame: this.rtts.filter((r) => r > FRAME_MS).length,
      maxBufferedBytes: this.maxBuffered,
      drops: this.drops,
      errors: this.errors.slice(0, 5),
      lastTVMessage: this.lastMessage ?? null,
    };
  }
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  const seats = Array.from({ length: opts.seats }, (_, i) => new Seat(i, opts));
  markClosing = () => { seats.forEach((s) => { s.closedByUs = true; }); };
  seats.forEach((s) => { s.onClose = () => { if (seats.every((x) => x.closed)) finish(); }; });
  const startedAt = new Date().toISOString();
  let joinError = null;
  try {
    await Promise.all(seats.map((s) => s.open()));
  } catch (e) {
    joinError = String(e.message || e);
  }
  const timers = [];
  if (!joinError) {
    timers.push(setInterval(() => { const t = performance.now(); seats.forEach((s) => s.sample(t)); }, 1000 / opts.hz));
    seats.forEach((s, i) => {
      // Stagger taps and pings so seats don't all fire on one tick.
      timers.push(setTimeout(() => timers.push(setInterval(() => s.tap(), opts.tapEveryMs)), (i * opts.tapEveryMs) / opts.seats));
      timers.push(setTimeout(() => timers.push(setInterval(() => s.ping(), opts.pingMs)), (i * opts.pingMs) / opts.seats));
    });
    let limit;
    await Promise.race([finished, new Promise((r) => { limit = setTimeout(r, opts.seconds * 1000); })]);
    clearTimeout(limit);
  }
  markClosing();
  timers.forEach((t) => { clearInterval(t); clearTimeout(t); });
  await new Promise((r) => setTimeout(r, Math.max(250, opts.tapMs * 2)));
  seats.forEach((s) => s.close());

  const perSeat = seats.map((s) => s.report());
  const allRtts = seats.flatMap((s) => s.rtts);
  const report = {
    tool: 'pad-load',
    startedAt,
    url: opts.url,
    config: { seats: opts.seats, hz: opts.hz, seconds: opts.seconds, tapEveryMs: opts.tapEveryMs, tapMs: opts.tapMs, pingMs: opts.pingMs },
    error: joinError,
    seats: perSeat,
    totals: {
      samplesSent: perSeat.reduce((n, s) => n + s.samplesSent, 0),
      tapsSent: perSeat.reduce((n, s) => n + s.tapsSent, 0),
      rttMs: summarize(allRtts),
      rttOverFrame: perSeat.reduce((n, s) => n + s.rttOverFrame, 0),
      pongsMissing: perSeat.reduce((n, s) => n + s.pongsMissing, 0),
      drops: perSeat.reduce((n, s) => n + s.drops, 0),
    },
  };
  const text = JSON.stringify(report, null, 2);
  if (opts.out) writeFileSync(opts.out, text + '\n');
  else console.log(text);
  console.error(`pad-load: ${opts.seats} seats, ${report.totals.samplesSent} samples, ${report.totals.tapsSent} taps, ` +
    `rtt p50 ${report.totals.rttMs.p50} / p95 ${report.totals.rttMs.p95} / max ${report.totals.rttMs.max} ms, ` +
    `${report.totals.drops} drops${joinError ? `, error: ${joinError}` : ''}`);
  process.exit(joinError || report.totals.drops ? 1 : 0);
}

main().catch((e) => { console.error(`pad-load: ${e.message || e}`); process.exit(2); });
