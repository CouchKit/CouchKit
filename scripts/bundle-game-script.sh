#!/usr/bin/env bash
set -euo pipefail

# Build-phase helper for bundling a CouchKit game.ts (or game.js) into a tvOS app bundle.
# Usage: scripts/bundle-game-script.sh <src.ts|src.js> <dest.js>
#
# When given a .ts file:
#   1. Uses couchkit-harness --strip-ts if a built binary exists (statically validates erasable TS
#      + JavaScriptCore syntax and prints Xcode-clickable file:line:col: error: diagnostics).
#   2. Otherwise uses Node 22.6+ module.stripTypeScriptTypes (removing standalone `export {}`).
#   3. Falls back to copying .ts alongside dest (CouchGameViewController strips raw .ts natively).

SRC="${1:?Usage: bundle-game-script.sh <src.ts|src.js> <dest.js>}"
DST="${2:?Usage: bundle-game-script.sh <src.ts|src.js> <dest.js>}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
mkdir -p "$(dirname "$DST")"

case "$SRC" in
  *.ts|*.mts|*.cts)
    HARNESS=""
    for cand in \
      "$REPO_ROOT/.build/release/couchkit-harness" \
      "$REPO_ROOT/.build/debug/couchkit-harness"; do
      if [ -x "$cand" ]; then
        HARNESS="$cand"
        break
      fi
    done

    if [ -n "$HARNESS" ]; then
      "$HARNESS" --strip-ts "$SRC" --out "$DST"
      exit 0
    fi

    # Xcode build phases run with a minimal PATH; check standard Homebrew/local Node locations.
    NODE_BIN=""
    for cand in \
      "$(command -v node 2>/dev/null || true)" \
      "/opt/homebrew/bin/node" \
      "/usr/local/bin/node"; do
      if [ -n "$cand" ] && [ -x "$cand" ]; then
        NODE_BIN="$cand"
        break
      fi
    done

    if [ -n "$NODE_BIN" ]; then
      if "$NODE_BIN" -e '
        const fs = require("node:fs");
        const mod = require("node:module");
        if (typeof mod.stripTypeScriptTypes !== "function") process.exit(42);
        const src = fs.readFileSync(process.argv[1], "utf8");
        const stripped = mod.stripTypeScriptTypes(src, { mode: "strip" })
          .replace(/^\s*export\s*\{\s*\}\s*;?/gm, (m) => " ".repeat(m.length));
        fs.writeFileSync(process.argv[2], stripped, "utf8");
      ' "$SRC" "$DST" 2>/dev/null; then
        exit 0
      fi
    fi

    # Fallback: ship raw .ts (CouchGameViewController strips erasable .ts natively at launch).
    # Remove any stale .js artifact first because CouchGameViewController prefers .js over .ts.
    case "$DST" in
      *.js)
        TS_DST="${DST%.js}.ts"
        rm -f "$DST"
        ;;
      *.ts)
        TS_DST="$DST"
        rm -f "${DST%.ts}.js"
        ;;
      *)
        TS_DST="${DST}.ts"
        rm -f "$DST"
        ;;
    esac
    [ "$SRC" -ef "$TS_DST" ] || cp -f "$SRC" "$TS_DST"
    ;;
  *)
    cp -f "$SRC" "$DST"
    ;;
esac
