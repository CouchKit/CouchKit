#!/usr/bin/env bash
set -euo pipefail

# Run Script fallback for Xcode targets that cannot use CouchKitTypeScriptPlugin.
# Usage: scripts/bundle-game-script.sh <src.ts|src.js> <dest.js>
#
# Strips .ts with a prebuilt couchkit-harness and copies .js as is. The tvOS runtime only
# evaluates JavaScript, so a missing harness fails the build instead of bundling raw .ts.

SRC="${1:?Usage: bundle-game-script.sh <src.ts|src.js> <dest.js>}"
DST="${2:?Usage: bundle-game-script.sh <src.ts|src.js> <dest.js>}"

# -ef follows symlinks and hard links. Check before anything below removes or overwrites $DST.
if [ "$SRC" -ef "$DST" ]; then
  echo "$SRC:1:1: error: bundle-game-script.sh source and destination are the same file ($DST). Write the generated .js to a different path." >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
mkdir -p "$(dirname "$DST")"

case "$SRC" in
  *.ts|*.mts|*.cts)
    # A failed strip must not leave an older script in the app.
    rm -f "$DST"
    for harness in \
      "$REPO_ROOT/.build/release/couchkit-harness" \
      "$REPO_ROOT/.build/debug/couchkit-harness"; do
      if [ -x "$harness" ]; then
        exec "$harness" --strip-ts "$SRC" --out "$DST"
      fi
    done
    echo "$SRC:1:1: error: couchkit-harness is not built, so TypeScript cannot be stripped. Add CouchKitTypeScriptPlugin to this target, or run: swift build -c release --package-path '$REPO_ROOT' --product couchkit-harness" >&2
    exit 1
    ;;
  *)
    cp -f "$SRC" "$DST"
    ;;
esac
