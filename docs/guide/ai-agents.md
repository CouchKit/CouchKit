# Building with AI Agents

CouchKit is built so AI coding agents (Claude Code, Codex, Antigravity, Cursor, and others) can write, typecheck, render, and visually verify Apple TV + phone games in a tight closed loop — without guessing APIs or needing an Apple TV on your desk.

## 1. Give Your Agent Full Context in One Fetch

Every docs deploy publishes two plain-text files designed for AI agents:

- **`/llms.txt`** — concise index of every guide, reference page, skill, and type file ([open `llms.txt`](/llms.txt))
- **`/llms-full.txt`** — single-file bundle containing `AGENTS.md`, both CouchKit skills, the Quickstart, Controllers, Audio & Foley, Rendering & Performance, and CLI & CI guides, the full JS/TS API reference, and both ambient declaration files (`couchkit.d.ts` and `couchkit-phone.d.ts`) ([open `llms-full.txt`](/llms-full.txt))

Point any web-enabled agent at `https://couchkit.github.io/llms-full.txt` before asking it to build a game.

## 2. Use the Built-In Skills & Repo Guide

When working inside the CouchKit repository (or copying them into your own game repo):

- **`AGENTS.md`** — root map of the Swift runtime, examples, exact build/test commands, and tvOS/Canvas2D invariants.
- **`skills/couchkit-game/SKILL.md`** — end-to-end game build workflow: no-DOM Canvas2D rules, erasable TypeScript constraints, 60 fps caching tips, `couchkit-harness` visual + frame-budget verification, and Release-only tvOS deploys.
- **`skills/couchkit-phone-ui/SKILL.md`** — phone controller recipes (`setPadLayout` vs `setPadHTML`), guarded `occupant` private sends, reconnect hygiene, and touch safe areas.
- **`Templates/DownstreamGame/AGENTS.md`** — drop-in `AGENTS.md` for standalone downstream game repositories.

## 3. Scaffold a Runnable Game in One Command

Instead of hand-wiring boilerplate, scaffold a strict TypeScript starter with its own copy of `couchkit.d.ts`, `probes.json`, and `AGENTS.md`. The folder does not depend on the CouchKit clone, so you can create it anywhere:

```bash
./scripts/new-game.sh Examples/MyGame --name "My Game" --template arcade
```

Available templates:

| Template | Phone controller |
|---|---|
| `arcade` | Landscape thumbstick + A/B buttons |
| `dual-stick` | Twin-stick MOVE + AIM with DASH & FIRE shoulders |
| `cards` | Portrait hold-to-peek private card tray + Fold/Call/Raise bar with guarded `occupant` sends |
| `custom-html` | Full custom HTML/CSS/Canvas phone UI via `CouchKit.setPadHTML()` + `CouchPhone` |

## 4. Print Bundled Types from Any Downstream Checkout

If your game imports CouchKit via SwiftPM and an agent wants the exact ambient declarations without hunting through `.build/checkouts/`:

```bash
swift run couchkit-harness --print-types        # couchkit.d.ts (TV runtime)
swift run couchkit-harness --print-types phone  # couchkit-phone.d.ts (phone browser SDK)
```

## 5. The Closed-Loop Verification Gate

Agents produce dramatically better Apple TV UIs when they render keyframes and inspect the PNGs themselves before finishing:

```bash
# 1. Typecheck (strict + erasableSyntaxOnly) & CouchKit TS stripper check
npx tsc --noEmit
swift run couchkit-harness --check-ts Examples/MyGame/game.ts --json

# 2. Headless render, probes, and 60 fps CPU budget gate (structured JSON output)
swift run -c release couchkit-harness \
  --bundle Examples/MyGame/game.ts \
  --probes Examples/MyGame/probes.json \
  --out-dir /tmp/mygame-snaps \
  --budget-avg 12 --budget-max 45 --json
```

When `--json` is passed, `couchkit-harness` always emits valid JSON (`passed`, `exceptions`, per-probe `avgMs`, `maxMs`, `frameHash`, and `snapshotPath`), so an agent can fail fast, inspect the `1280×720` PNG keyframes in `/tmp/mygame-snaps/`, fix layout or budget regressions, and re-run until green.
