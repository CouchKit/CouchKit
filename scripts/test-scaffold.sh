#!/usr/bin/env bash
set -euo pipefail

# Smoke-test all scripts/new-game.sh templates (including special characters in --name)
# against tsc --noEmit and couchkit-harness --check-ts.
#
# Usage:
#   ./scripts/test-scaffold.sh [--harness /path/to/couchkit-harness]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

HARNESS_BIN="${HARNESS_BIN:-}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --harness)
      [[ $# -ge 2 ]] || { echo "Missing value for --harness" >&2; exit 2; }
      HARNESS_BIN="$2"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

if [[ -z "$HARNESS_BIN" ]]; then
  if [[ -x "$REPO_ROOT/.build/release/couchkit-harness" ]]; then
    HARNESS_BIN="$REPO_ROOT/.build/release/couchkit-harness"
  elif [[ -x "$REPO_ROOT/.build/debug/couchkit-harness" ]]; then
    HARNESS_BIN="$REPO_ROOT/.build/debug/couchkit-harness"
  else
    swift build --package-path "$REPO_ROOT" --product couchkit-harness --quiet
    HARNESS_BIN="$REPO_ROOT/.build/debug/couchkit-harness"
  fi
fi

if [[ -x "$REPO_ROOT/node_modules/.bin/tsc" ]]; then
  TSC_BIN="$REPO_ROOT/node_modules/.bin/tsc"
else
  TSC_BIN="tsc"
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/couchkit-scaffold-test.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

check_case() {
  local dir_name="$1"
  local template="$2"
  local game_name="$3"
  local dest="$TMP_DIR/$dir_name"

  "$REPO_ROOT/scripts/new-game.sh" "$dest" --name "$game_name" --template "$template" >/dev/null

  for required in game.ts couchkit.d.ts tsconfig.json probes.json AGENTS.md; do
    if [[ ! -f "$dest/$required" ]]; then
      echo "FAIL [$dir_name/$template]: missing $required" >&2
      exit 1
    fi
  done

  if grep -q '<Game Name>' "$dest/AGENTS.md"; then
    echo "FAIL [$dir_name/$template]: unreplaced <Game Name> in AGENTS.md" >&2
    exit 1
  fi

  if ! grep -Fq "$game_name" "$dest/AGENTS.md"; then
    echo "FAIL [$dir_name/$template]: expected literal name in AGENTS.md" >&2
    exit 1
  fi

  # The game folder must work without the CouchKit clone that created it.
  if grep -rnF "$REPO_ROOT" "$dest" || grep -nF '../' "$dest/tsconfig.json"; then
    echo "FAIL [$dir_name/$template]: generated files point back into the CouchKit clone" >&2
    exit 1
  fi
  if grep -nE 'Copy this template|deploy-tvos|Packages/CouchKit|tvos-probes|githooks' "$dest/AGENTS.md"; then
    echo "FAIL [$dir_name/$template]: AGENTS.md mentions files the scaffold does not create" >&2
    exit 1
  fi

  if grep -nE "phone\.haptic|onStatus|playFoley\('(click|chip|cardFlip|buzz|win)'\)" "$dest/game.ts"; then
    echo "FAIL [$dir_name/$template]: invalid API call in generated game.ts" >&2
    exit 1
  fi

  node -e 'JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8"))' "$dest/tsconfig.json"
  "$TSC_BIN" --project "$dest/tsconfig.json" --noEmit
  "$HARNESS_BIN" --check-ts "$dest/game.ts" --json >/dev/null

  if [[ "$template" == "custom-html" ]]; then
    # Verify embedded HTML template literal evaluates cleanly, escapes <title>, and parses as JS
    node -e '
      const fs = require("node:fs");
      const src = fs.readFileSync(process.argv[1], "utf8");
      const expectedRaw = process.argv[2];
      const m = src.match(/CouchKit\.setPadHTML\((`[\s\S]*?`)\);/);
      if (!m) throw new Error("Could not locate CouchKit.setPadHTML template literal");
      const html = new Function("return " + m[1])();
      const titleMatch = html.match(/<title>([\s\S]*?)<\/title>/);
      if (!titleMatch) throw new Error("Missing <title> in setPadHTML output");
      const expectedTitle = expectedRaw
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;")
        .replace(/"/g, "&quot;")
        .replace(/\x27/g, "&#39;");
      if (titleMatch[1] !== expectedTitle) {
        throw new Error(`Unexpected <title>: got ${JSON.stringify(titleMatch[1])}, expected ${JSON.stringify(expectedTitle)}`);
      }
      const scriptMatch = html.match(/<script>\s*([\s\S]*?)<\/script>/);
      if (!scriptMatch) throw new Error("Missing inline <script> in setPadHTML output");
      new Function(scriptMatch[1]);
      if (!scriptMatch[1].includes("CouchPhone.haptic(")) {
        throw new Error("Expected CouchPhone.haptic(...) in custom-html script");
      }
    ' "$dest/game.ts" "$game_name"
  fi

  echo "PASS [$template] --name \"$game_name\""
}

for tmpl in arcade dual-stick cards custom-html; do
  check_case "basic-$tmpl" "$tmpl" "O'Brien / Test"
done

check_case "escape-arcade" "arcade" "O'Brien / Test & <Co> \\slash"
check_case "escape-custom-html" "custom-html" 'O'\''Brien / Test & <Tag> `tick` ${expr} \slash'

echo "All scaffold smoke tests passed."
