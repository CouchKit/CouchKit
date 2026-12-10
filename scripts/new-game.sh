#!/usr/bin/env bash
set -euo pipefail

# Scaffold a new no-build TypeScript CouchKit game with strict tsconfig, probes, and AGENTS.md.
# Usage:
#   ./scripts/new-game.sh <dest-dir> [--name "My Game"] [--template arcade|dual-stick|cards|custom-html]

usage() {
  cat <<'EOF'
Usage:
  ./scripts/new-game.sh <dest-dir> [--name "My Game"] [--template arcade|dual-stick|cards|custom-html]

Templates:
  arcade       Landscape stick + A/B buttons (default)
  dual-stick   Twin-stick MOVE + AIM with DASH / FIRE shoulder triggers
  cards        Portrait hold-to-peek card tray + Fold/Call/Raise bar
  custom-html  Custom HTML/CSS/Canvas phone UI via setPadHTML() + CouchPhone
EOF
}

if [[ $# -lt 1 ]]; then
  usage >&2
  exit 2
fi

if [[ "$1" == "-h" || "$1" == "--help" ]]; then
  usage
  exit 0
fi

DEST_DIR="$1"
shift

GAME_NAME=""
TEMPLATE="arcade"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --name)
      [[ $# -ge 2 ]] || { echo "Missing value for --name" >&2; exit 2; }
      GAME_NAME="$2"
      shift 2
      ;;
    --template)
      [[ $# -ge 2 ]] || { echo "Missing value for --template" >&2; exit 2; }
      TEMPLATE="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

case "$TEMPLATE" in
  arcade|dual-stick|cards|custom-html) ;;
  *)
    echo "Unsupported template '$TEMPLATE'. Expected: arcade | dual-stick | cards | custom-html" >&2
    exit 2
    ;;
esac

if [[ -e "$DEST_DIR" ]]; then
  echo "Destination already exists: $DEST_DIR" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TYPES_PATH="$REPO_ROOT/Sources/CouchKit/Resources/couchkit.d.ts"

if [[ -z "$GAME_NAME" ]]; then
  GAME_NAME="$(basename "$DEST_DIR")"
fi

escape_comment() {
  V="$1" awk 'BEGIN { s = ENVIRON["V"]; gsub(/[\r\n]+/, " ", s); printf "%s", s }'
}

escape_js_single() {
  V="$1" awk 'BEGIN {
    s = ENVIRON["V"]; out = ""
    for (i = 1; i <= length(s); i++) {
      c = substr(s, i, 1)
      if (c == "\\") out = out "\\\\"
      else if (c == "\047") out = out "\\\047"
      else if (c == "\n") out = out "\\n"
      else if (c == "\r") out = out "\\r"
      else out = out c
    }
    printf "%s", out
  }'
}

escape_html_in_js_template() {
  V="$1" awk 'BEGIN {
    s = ENVIRON["V"]; out = ""
    for (i = 1; i <= length(s); i++) {
      c = substr(s, i, 1)
      if (c == "&") out = out "&amp;"
      else if (c == "<") out = out "&lt;"
      else if (c == ">") out = out "&gt;"
      else if (c == "\"") out = out "&quot;"
      else if (c == "\047") out = out "&#39;"
      else if (c == "\\") out = out "\\\\"
      else if (c == "`") out = out "\\`"
      else if (c == "$" && substr(s, i + 1, 1) == "{") out = out "\\$"
      else if (c == "\n" || c == "\r") out = out " "
      else out = out c
    }
    printf "%s", out
  }'
}

escape_json_string() {
  V="$1" awk 'BEGIN {
    s = ENVIRON["V"]; out = ""
    for (i = 1; i <= length(s); i++) {
      c = substr(s, i, 1)
      if (c == "\\") out = out "\\\\"
      else if (c == "\"") out = out "\\\""
      else if (c == "\n") out = out "\\n"
      else if (c == "\r") out = out "\\r"
      else if (c == "\t") out = out "\\t"
      else out = out c
    }
    printf "%s", out
  }'
}

replace_literal() {
  local needle="$1" replacement="$2" src="$3" dst="$4"
  NEEDLE="$needle" REPL="$replacement" awk '
    BEGIN { needle = ENVIRON["NEEDLE"]; repl = ENVIRON["REPL"]; nlen = length(needle) }
    {
      line = $0; out = ""
      while ((idx = index(line, needle)) > 0) {
        out = out substr(line, 1, idx - 1) repl
        line = substr(line, idx + nlen)
      }
      print out line
    }
  ' "$src" > "$dst"
}

GAME_NAME_COMMENT="$(escape_comment "$GAME_NAME")"
GAME_NAME_JS="$(escape_js_single "$GAME_NAME")"
GAME_NAME_HTML_TPL="$(escape_html_in_js_template "$GAME_NAME")"

mkdir -p "$DEST_DIR"
DEST_ABS="$(cd "$DEST_DIR" && pwd)"

# Compute relative path from DEST_ABS to couchkit.d.ts (fallback to absolute if python3 unavailable)
REL_TYPES="$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$TYPES_PATH" "$DEST_ABS" 2>/dev/null || echo "$TYPES_PATH")"
REL_TYPES_JSON="$(escape_json_string "$REL_TYPES")"

cat > "$DEST_ABS/tsconfig.json" <<EOF
{
  "compilerOptions": {
    "target": "ES2022",
    "lib": ["ES2022", "DOM"],
    "module": "none",
    "strict": true,
    "erasableSyntaxOnly": true,
    "noEmit": true,
    "skipLibCheck": true
  },
  "files": [
    "$REL_TYPES_JSON",
    "game.ts"
  ]
}
EOF

cat > "$DEST_ABS/probes.json" <<'EOF'
[
  {
    "name": "boot",
    "warmup": 30,
    "measure": 30,
    "budgetAvg": 12,
    "budgetMax": 45,
    "snapshot": "boot.png"
  }
]
EOF

if [[ -f "$REPO_ROOT/Templates/DownstreamGame/AGENTS.md" ]]; then
  replace_literal "<Game Name>" "$GAME_NAME_COMMENT" "$REPO_ROOT/Templates/DownstreamGame/AGENTS.md" "$DEST_ABS/AGENTS.md"
fi

write_arcade() {
  cat > "$DEST_ABS/game.ts" <<EOF
// $GAME_NAME_COMMENT — CouchKit starter (arcade template)
(() => {
  'use strict';

  const canvas = document.getElementById('game') as HTMLCanvasElement;
  const ctx = canvas.getContext('2d')!;
  const W = 1280;
  const H = 720;

  // Root screen: let tvOS Menu return to the Apple TV Home Screen (set false once entering a match or submenu).
  CouchKit.setMenuExitsApp(true);

  CouchKit.setPadLayout({
    title: '$GAME_NAME_JS',
    orientation: 'landscape',
    widgets: [
      { type: 'joystick', zone: 'left', mode: 'dynamic' },
      {
        type: 'buttons',
        zone: 'right',
        layout: 'row',
        items: [
          { label: 'B', sublabel: 'DASH', bit: 1, color: 'red' },
          { label: 'A', sublabel: 'JUMP', bit: 0, color: 'green' },
        ],
      },
    ],
  });

  const COLORS = ['#7cf0c8', '#5cb8ff', '#f5c451', '#ff7396'] as const;
  const players = Array.from({ length: 4 }, (_, i) => ({
    x: 340 + i * 200,
    y: H * 0.56,
    color: COLORS[i],
    pulse: 0,
    prevA: false,
  }));
  let isSiri = false;

  function update(): void {
    const pads = navigator.getGamepads();
    let anySiri = false;
    let anyOther = false;
    for (let i = 0; i < players.length; i++) {
      const p = players[i];
      const pad = pads[i];
      if (!pad || !pad.connected) continue;
      if (pad.isMicroGamepad || pad.style === 'siri') anySiri = true;
      else anyOther = true;
      let dx = Math.abs(pad.axes[0] ?? 0) > 0.14 ? (pad.axes[0] ?? 0) : 0;
      let dy = Math.abs(pad.axes[1] ?? 0) > 0.14 ? (pad.axes[1] ?? 0) : 0;
      if (pad.buttons[14]?.pressed) dx = -1;
      if (pad.buttons[15]?.pressed) dx = 1;
      if (pad.buttons[12]?.pressed) dy = -1;
      if (pad.buttons[13]?.pressed) dy = 1;
      // Siri Remote maps Play/Pause to buttons[2] (no B button at buttons[1]).
      const boost = pad.buttons[1]?.pressed || pad.buttons[2]?.pressed ? 1.8 : 1;
      p.x = Math.max(96, Math.min(W - 96, p.x + dx * 7 * boost));
      p.y = Math.max(120, Math.min(H - 96, p.y + dy * 7 * boost));
      const aDown = !!pad.buttons[0]?.pressed;
      if (aDown && !p.prevA) {
        p.pulse = 1;
        CouchKit.playFoley('confirm');
        CouchKit.haptic('light', i);
      }
      p.prevA = aDown;
      if (p.pulse > 0) p.pulse = Math.max(0, p.pulse - 0.06);
    }
    if (anySiri || anyOther) isSiri = anySiri && !anyOther;
  }

  function render(): void {
    ctx.fillStyle = '#090e1a';
    ctx.fillRect(0, 0, W, H);

    ctx.fillStyle = '#f8fafc';
    ctx.font = '800 40px -apple-system, BlinkMacSystemFont, sans-serif';
    ctx.textAlign = 'left';
    ctx.fillText('$GAME_NAME_JS', 72, 92);

    ctx.fillStyle = '#94a3b8';
    ctx.font = '500 20px -apple-system, BlinkMacSystemFont, sans-serif';
    ctx.fillText(
      isSiri
        ? 'Touchpad to move · Select to pulse · Play/Pause to dash'
        : 'Move with stick · A to pulse · B / X to dash',
      72,
      126,
    );

    const url = CouchKit.padUrl();
    if (url) {
      CouchKit.drawQR(ctx, url, W - 210, 56, 138);
    }

    for (let i = 0; i < players.length; i++) {
      const p = players[i];
      if (p.pulse > 0) {
        ctx.strokeStyle = p.color;
        ctx.lineWidth = 4;
        ctx.globalAlpha = p.pulse;
        ctx.beginPath();
        ctx.arc(p.x, p.y, 34 + (1 - p.pulse) * 44, 0, Math.PI * 2);
        ctx.stroke();
        ctx.globalAlpha = 1;
      }
      ctx.fillStyle = p.color;
      ctx.beginPath();
      ctx.arc(p.x, p.y, 28, 0, Math.PI * 2);
      ctx.fill();

      ctx.fillStyle = '#090e1a';
      ctx.font = '800 18px -apple-system, BlinkMacSystemFont, sans-serif';
      ctx.textAlign = 'center';
      ctx.fillText('P' + (i + 1), p.x, p.y + 6);
    }
  }

  function frame(): void {
    update();
    render();
    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
})();
EOF
}

write_dual_stick() {
  cat > "$DEST_ABS/game.ts" <<EOF
// $GAME_NAME_COMMENT — CouchKit starter (dual-stick template)
// Requires an extended or MFi gamepad or dual-stick phone controller. If you add CouchKit.createLobby, pass ignoreMicroGamepads: true.
(() => {
  'use strict';

  const canvas = document.getElementById('game') as HTMLCanvasElement;
  const ctx = canvas.getContext('2d')!;
  const W = 1280;
  const H = 720;

  // Root screen: let tvOS Menu return to the Apple TV Home Screen (set false once entering a match or submenu).
  CouchKit.setMenuExitsApp(true);

  CouchKit.setPadLayout({
    title: '$GAME_NAME_JS',
    orientation: 'landscape',
    widgets: [
      { type: 'joystick', zone: 'left', axis: 'left', label: 'MOVE', shoulder: { label: 'DASH', bit: 4 } },
      { type: 'joystick', zone: 'right', axis: 'right', label: 'AIM', shoulder: { label: 'FIRE', bit: 5 } },
    ],
  });

  interface Shot {
    x: number;
    y: number;
    vx: number;
    vy: number;
    life: number;
  }

  const ship = { x: W / 2, y: H / 2, angle: 0, cooldown: 0 };
  const shots: Shot[] = [];

  function update(): void {
    const pad = navigator.getGamepads()[0];
    if (pad && pad.connected) {
      const mx = Math.abs(pad.axes[0] ?? 0) > 0.14 ? (pad.axes[0] ?? 0) : 0;
      const my = Math.abs(pad.axes[1] ?? 0) > 0.14 ? (pad.axes[1] ?? 0) : 0;
      const rx = pad.axes[2] ?? 0;
      const ry = pad.axes[3] ?? 0;
      const dash = pad.buttons[4]?.pressed ? 1.9 : 1;
      ship.x = Math.max(88, Math.min(W - 88, ship.x + mx * 6.5 * dash));
      ship.y = Math.max(110, Math.min(H - 88, ship.y + my * 6.5 * dash));
      if (Math.hypot(rx, ry) > 0.2) {
        ship.angle = Math.atan2(ry, rx);
      }
      if (pad.buttons[5]?.pressed && ship.cooldown <= 0) {
        shots.push({
          x: ship.x + Math.cos(ship.angle) * 30,
          y: ship.y + Math.sin(ship.angle) * 30,
          vx: Math.cos(ship.angle) * 14,
          vy: Math.sin(ship.angle) * 14,
          life: 45,
        });
        ship.cooldown = 8;
        CouchKit.playFoley('uiTick');
        CouchKit.haptic('light', 0);
      }
    }
    if (ship.cooldown > 0) ship.cooldown--;
    for (let i = shots.length - 1; i >= 0; i--) {
      const s = shots[i];
      s.x += s.vx;
      s.y += s.vy;
      s.life--;
      if (s.life <= 0) shots.splice(i, 1);
    }
  }

  function render(): void {
    ctx.fillStyle = '#090e1a';
    ctx.fillRect(0, 0, W, H);

    ctx.fillStyle = '#f8fafc';
    ctx.font = '800 38px -apple-system, BlinkMacSystemFont, sans-serif';
    ctx.textAlign = 'left';
    ctx.fillText('$GAME_NAME_JS', 72, 90);

    ctx.fillStyle = '#94a3b8';
    ctx.font = '500 18px -apple-system, BlinkMacSystemFont, sans-serif';
    ctx.fillText('Requires extended or MFi gamepad or phone pad · Left stick move · Right stick aim · RB fire · LB dash', 72, 122);

    const url = CouchKit.padUrl();
    if (url) CouchKit.drawQR(ctx, url, W - 210, 56, 138);

    for (const s of shots) {
      ctx.fillStyle = '#7cf0c8';
      ctx.beginPath();
      ctx.arc(s.x, s.y, 6, 0, Math.PI * 2);
      ctx.fill();
    }

    ctx.save();
    ctx.translate(ship.x, ship.y);
    ctx.rotate(ship.angle);
    ctx.fillStyle = '#5cb8ff';
    ctx.beginPath();
    ctx.moveTo(28, 0);
    ctx.lineTo(-20, -18);
    ctx.lineTo(-12, 0);
    ctx.lineTo(-20, 18);
    ctx.closePath();
    ctx.fill();
    ctx.restore();
  }

  function frame(): void {
    update();
    render();
    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
})();
EOF
}

write_cards() {
  cat > "$DEST_ABS/game.ts" <<EOF
// $GAME_NAME_COMMENT — CouchKit starter (private cards template)
(() => {
  'use strict';

  const canvas = document.getElementById('game') as HTMLCanvasElement;
  const ctx = canvas.getContext('2d')!;
  const W = 1280;
  const H = 720;

  // Root screen: let tvOS Menu return to the Apple TV Home Screen (set false once entering a match or submenu).
  CouchKit.setMenuExitsApp(true);

  let pot = 60;
  let lastAction = 'Scan QR on your phone, or use Siri Remote (◀ ▶ + Select)';
  const ACTIONS = ['FOLD', 'CALL', 'RAISE'] as const;
  let focusAction = 1;
  let prevNav = { left: false, right: false, select: false };

  CouchKit.setPadLayout({
    title: '$GAME_NAME_JS',
    orientation: 'portrait',
    widgets: [
      { type: 'cardTray', id: 'hand', zone: 'center', cards: ['AS', 'KH'], peek: true },
      {
        type: 'bettingBar',
        id: 'bet',
        zone: 'center',
        value: 20,
        step: 10,
        min: 20,
        actions: [
          { label: 'FOLD', action: 'fold', color: 'red' },
          { label: 'CALL', action: 'call', color: 'blue' },
          { label: 'RAISE', action: 'raise', color: 'green' },
        ],
      },
    ],
  });

  CouchKit.onPadMessage((slot, msg, _raw, occupant) => {
    if (!msg || msg.type === 'couchkit:profile') return;
    if (msg.a === 'call') {
      pot += 20;
      lastAction = 'Player ' + (slot + 1) + ' called \$20';
      CouchKit.playFoley('chipClink');
    } else if (msg.a === 'raise') {
      const amt = Number(msg.amt) || 40;
      pot += amt;
      lastAction = 'Player ' + (slot + 1) + ' raised \$' + amt;
      CouchKit.playFoley('chipClink');
    } else if (msg.a === 'fold') {
      lastAction = 'Player ' + (slot + 1) + ' folded';
      CouchKit.playFoley('cardSlide');
      if (occupant > 0) {
        CouchKit.sendToPad(slot, { couchPatch: { hand: { cards: ['QD', '9C'] } } }, { occupant });
      }
    }
  });

  function pollRemote(): void {
    let left = false;
    let right = false;
    let select = false;
    for (const gp of navigator.getGamepads()) {
      if (!gp || !gp.connected || gp.remote) continue;
      if (gp.buttons[14]?.pressed) left = true;
      if (gp.buttons[15]?.pressed) right = true;
      if (gp.buttons[0]?.pressed) select = true;
    }
    if (left && !prevNav.left) {
      focusAction = (focusAction + ACTIONS.length - 1) % ACTIONS.length;
      CouchKit.playFoley('uiTick');
    }
    if (right && !prevNav.right) {
      focusAction = (focusAction + 1) % ACTIONS.length;
      CouchKit.playFoley('uiTick');
    }
    if (select && !prevNav.select) {
      const choice = ACTIONS[focusAction];
      if (choice === 'CALL') {
        pot += 20;
        lastAction = 'Host called \$20';
        CouchKit.playFoley('chipClink');
      } else if (choice === 'RAISE') {
        pot += 40;
        lastAction = 'Host raised \$40';
        CouchKit.playFoley('chipClink');
      } else {
        lastAction = 'Host folded';
        CouchKit.playFoley('cardSlide');
      }
    }
    prevNav = { left, right, select };
  }

  function render(): void {
    ctx.fillStyle = '#091512';
    ctx.fillRect(0, 0, W, H);

    ctx.fillStyle = '#13382c';
    ctx.strokeStyle = '#36755e';
    ctx.lineWidth = 6;
    ctx.beginPath();
    ctx.ellipse(W / 2, H / 2 + 20, 440, 230, 0, 0, Math.PI * 2);
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#f8fafc';
    ctx.font = '800 40px -apple-system, BlinkMacSystemFont, sans-serif';
    ctx.textAlign = 'center';
    ctx.fillText('$GAME_NAME_JS', W / 2, 110);

    ctx.fillStyle = '#f5d365';
    ctx.font = '800 48px -apple-system, BlinkMacSystemFont, sans-serif';
    ctx.fillText('POT \$' + pot, W / 2, H / 2 + 12);

    ctx.fillStyle = '#cbd5e1';
    ctx.font = '600 22px -apple-system, BlinkMacSystemFont, sans-serif';
    ctx.fillText(lastAction, W / 2, H / 2 + 64);

    // Siri Remote / controller action bar
    for (let i = 0; i < ACTIONS.length; i++) {
      const bx = W / 2 - 220 + i * 160;
      const by = H - 104;
      ctx.fillStyle = i === focusAction ? '#f5d365' : 'rgba(255,255,255,0.08)';
      ctx.beginPath();
      ctx.roundRect(bx, by, 120, 44, 12);
      ctx.fill();
      ctx.fillStyle = i === focusAction ? '#091512' : '#f8fafc';
      ctx.font = '800 18px -apple-system, BlinkMacSystemFont, sans-serif';
      ctx.fillText(ACTIONS[i], bx + 60, by + 28);
    }

    const url = CouchKit.padUrl();
    if (url) CouchKit.drawQR(ctx, url, W - 210, 56, 138);
  }

  function frame(): void {
    pollRemote();
    render();
    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
})();
EOF
}

write_custom_html() {
  cat > "$DEST_ABS/game.ts" <<EOF
// $GAME_NAME_COMMENT — CouchKit starter (custom HTML phone UI template)
(() => {
  'use strict';

  const canvas = document.getElementById('game') as HTMLCanvasElement;
  const ctx = canvas.getContext('2d')!;
  const W = 1280;
  const H = 720;

  // Root screen: let tvOS Menu return to the Apple TV Home Screen (set false once entering a match or submenu).
  CouchKit.setMenuExitsApp(true);

  let pingX = 0.25;
  let pingY = -0.15;
  let shields = 75;
  let thrust = 60;
  let prevPad = { select: false, play: false };

  CouchKit.setPadHTML(\`<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">
<title>$GAME_NAME_HTML_TPL</title>
<style>
  body { margin: 0; padding: 16px; background: #090e1a; color: #eef4ff; font-family: -apple-system, sans-serif; }
  #radar { width: 100%; height: 220px; border-radius: 14px; border: 1px solid #335c55; background: #07131e; touch-action: none; display: block; margin-bottom: 16px; }
  label { display: flex; justify-content: space-between; font-size: 13px; margin: 10px 0 4px; color: #94a3b8; }
  input[type=range] { width: 100%; accent-color: #7cf0c8; }
</style>
</head>
<body>
  <canvas id="radar" width="320" height="220"></canvas>
  <label><span>SHIELDS</span><span id="sv">75%</span></label>
  <input id="sh" type="range" min="0" max="100" value="75">
  <label><span>THRUST</span><span id="tv">60%</span></label>
  <input id="th" type="range" min="0" max="100" value="60">
  <script src="/couchkit-phone.js"></script>
  <script>
    const phone = CouchPhone.connect();
    const radar = document.getElementById('radar');
    radar.addEventListener('pointerdown', (e) => {
      const r = radar.getBoundingClientRect();
      const x = ((e.clientX - r.left) / r.width) * 2 - 1;
      const y = ((e.clientY - r.top) / r.height) * 2 - 1;
      phone.send({ a: 'radar', x: +x.toFixed(2), y: +y.toFixed(2) });
      CouchPhone.haptic('light');
    });
    document.getElementById('sh').addEventListener('input', (e) => {
      document.getElementById('sv').textContent = e.target.value + '%';
      phone.send({ a: 'power', sys: 'shields', val: +e.target.value });
    });
    document.getElementById('th').addEventListener('input', (e) => {
      document.getElementById('tv').textContent = e.target.value + '%';
      phone.send({ a: 'power', sys: 'thrust', val: +e.target.value });
    });
  </script>
</body>
</html>\`);

  CouchKit.onPadMessage((_slot, msg) => {
    if (!msg || msg.type === 'couchkit:profile') return;
    if (msg.a === 'radar') {
      pingX = Math.max(-1, Math.min(1, Number(msg.x) || 0));
      pingY = Math.max(-1, Math.min(1, Number(msg.y) || 0));
      CouchKit.playFoley('confirm');
    } else if (msg.a === 'power') {
      if (msg.sys === 'shields') shields = Number(msg.val) || 0;
      if (msg.sys === 'thrust') thrust = Number(msg.val) || 0;
    }
  });

  function pollRemote(): void {
    let dx = 0;
    let dy = 0;
    let sel = false;
    let play = false;
    for (const gp of navigator.getGamepads()) {
      if (!gp || !gp.connected || gp.remote) continue;
      if (Math.abs(gp.axes[0] ?? 0) > 0.14) dx = (gp.axes[0] ?? 0) * 0.04;
      if (Math.abs(gp.axes[1] ?? 0) > 0.14) dy = (gp.axes[1] ?? 0) * 0.04;
      if (gp.buttons[14]?.pressed) dx = -0.12;
      if (gp.buttons[15]?.pressed) dx = 0.12;
      if (gp.buttons[12]?.pressed) dy = -0.12;
      if (gp.buttons[13]?.pressed) dy = 0.12;
      if (gp.buttons[0]?.pressed) sel = true;
      if (gp.buttons[2]?.pressed) play = true;
    }
    if (dx || dy) {
      pingX = Math.max(-1, Math.min(1, pingX + dx));
      pingY = Math.max(-1, Math.min(1, pingY + dy));
    }
    if (sel && !prevPad.select) {
      shields = shields >= 100 ? 0 : Math.min(100, shields + 25);
      CouchKit.playFoley('confirm');
    }
    if (play && !prevPad.play) {
      thrust = thrust >= 100 ? 0 : Math.min(100, thrust + 25);
      CouchKit.playFoley('uiTick');
    }
    prevPad = { select: sel, play };
  }

  function render(): void {
    ctx.fillStyle = '#070d18';
    ctx.fillRect(0, 0, W, H);

    ctx.fillStyle = '#f8fafc';
    ctx.font = '800 38px -apple-system, BlinkMacSystemFont, sans-serif';
    ctx.textAlign = 'left';
    ctx.fillText('$GAME_NAME_JS · BRIDGE', 72, 92);

    ctx.fillStyle = '#94a3b8';
    ctx.font = '500 18px -apple-system, BlinkMacSystemFont, sans-serif';
    ctx.fillText('Siri Remote: touchpad/D-pad moves ping · Select cycles shields · Play/Pause cycles thrust · or scan QR', 72, 124);

    const cx = 420;
    const cy = 400;
    const rad = 210;
    ctx.strokeStyle = 'rgba(124, 240, 200, 0.28)';
    ctx.lineWidth = 2;
    for (const f of [1, 0.66, 0.33]) {
      ctx.beginPath();
      ctx.arc(cx, cy, rad * f, 0, Math.PI * 2);
      ctx.stroke();
    }

    const px = cx + pingX * (rad - 24);
    const py = cy + pingY * (rad - 24);
    ctx.fillStyle = '#7cf0c8';
    ctx.beginPath();
    ctx.arc(px, py, 12, 0, Math.PI * 2);
    ctx.fill();

    ctx.fillStyle = '#94a3b8';
    ctx.font = '700 22px -apple-system, BlinkMacSystemFont, sans-serif';
    ctx.fillText('SHIELDS  ' + shields + '%', 720, 340);
    ctx.fillStyle = '#7cf0c8';
    ctx.fillRect(720, 356, shields * 3.4, 22);

    ctx.fillStyle = '#94a3b8';
    ctx.fillText('THRUST   ' + thrust + '%', 720, 440);
    ctx.fillStyle = '#5cb8ff';
    ctx.fillRect(720, 456, thrust * 3.4, 22);

    const url = CouchKit.padUrl();
    if (url) CouchKit.drawQR(ctx, url, W - 210, 56, 138);
  }

  function frame(): void {
    pollRemote();
    render();
    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
})();
EOF
}

case "$TEMPLATE" in
  arcade) write_arcade ;;
  dual-stick) write_dual_stick ;;
  cards) write_cards ;;
  custom-html) write_custom_html ;;
esac

echo "Scaffolded CouchKit game ($TEMPLATE) at: $DEST_ABS"
echo "Next steps:"
echo "  swift run couchkit-preview $DEST_DIR/game.ts --watch"
echo "  swift run -c release couchkit-harness --bundle $DEST_DIR/game.ts --probes $DEST_DIR/probes.json --out-dir /tmp/ck-snaps --json"
