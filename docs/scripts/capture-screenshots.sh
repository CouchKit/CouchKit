#!/usr/bin/env bash
set -euo pipefail

# Regenerates canonical 16:9 documentation screenshots (.webp) using couchkit-harness.
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/docs/public/images"
PAD_URL="${PAD_URL:-http://192.168.1.23:7742/pad}"
mkdir -p "$OUT"

if ! command -v cwebp >/dev/null 2>&1; then
  echo "error: cwebp is required (brew install webp)" >&2
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/couchkit-doc-snaps.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/start-poker.js" <<'JS'
CouchKitHarness.step(20);
CouchKitHarness.dispatchKey('keydown', 'Enter', 'Enter');
CouchKitHarness.step(2);
CouchKitHarness.dispatchKey('keyup', 'Enter', 'Enter');
CouchKitHarness.step(300);
JS

cat > "$TMP/start-words.js" <<'JS'
CouchKitHarness.step(20);
CouchKitHarness.dispatchKey('keydown', 'Enter', 'Enter');
CouchKitHarness.step(2);
CouchKitHarness.dispatchKey('keyup', 'Enter', 'Enter');
CouchKitHarness.step(120);
JS

cat > "$TMP/start-sudoku.js" <<'JS'
CouchKitHarness.step(20);
CouchKitHarness.dispatchKey('keydown', 'Enter', 'Enter');
CouchKitHarness.step(2);
CouchKitHarness.dispatchKey('keyup', 'Enter', 'Enter');
CouchKitHarness.step(30);
CouchKitHarness.dispatchKey('keydown', 'h', 'KeyH');
CouchKitHarness.step(2);
CouchKitHarness.dispatchKey('keyup', 'h', 'KeyH');
CouchKitHarness.step(30);
JS

cd "$ROOT"
swift build -c release --product couchkit-harness

capture() {
  local bundle="$1"
  local name="$2"
  local script="${3:-}"
  local work="$TMP/$name"
  if [ -n "$script" ]; then
    .build/release/couchkit-harness \
      --bundle "$bundle" \
      --pad-url "$PAD_URL" \
      --script "$script" \
      --out-dir "$work" \
      --measure 30
  else
    .build/release/couchkit-harness \
      --bundle "$bundle" \
      --pad-url "$PAD_URL" \
      --out-dir "$work" \
      --frames 120 --measure 30
  fi
  cwebp -quiet -q 90 -metadata none "$work/frame.png" -o "$OUT/$name.webp"
}

capture Examples/CouchPoker/game.ts card-night "$TMP/start-poker.js"
capture Examples/CouchWords/game.ts couch-words "$TMP/start-words.js"
capture Examples/CouchSudoku/game.ts couch-sudoku "$TMP/start-sudoku.js"
capture Examples/CouchShowcase/game.ts couch-showcase

echo "Updated docs screenshots in $OUT"
