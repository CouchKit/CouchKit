#!/usr/bin/env node
// Synchronizes the shared Canvas2D runtime block in Examples/web-play.html from
// Sources/CouchKit/Resources/couchkit-shim.js.
//
// Usage:
//   node scripts/sync-web-play.mjs --check   # exit 0 if in sync, 1 if drifted
//   node scripts/sync-web-play.mjs --write   # regenerate Examples/web-play.html

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const BEGIN_MARKER = '// BEGIN CouchKit shared Canvas2D';
const END_MARKER = '// END CouchKit shared Canvas2D';

const scriptDir = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(scriptDir, '..');
const sourcePath = path.join(repoRoot, 'Sources', 'CouchKit', 'Resources', 'couchkit-shim.js');
const targetPath = path.join(repoRoot, 'Examples', 'web-play.html');

function usage() {
  console.error('Usage: node scripts/sync-web-play.mjs <--check|--write>');
}

function parseArgs(argv) {
  let mode = null;
  for (const arg of argv) {
    if (arg === '--check' || arg === '--write') {
      if (mode && mode !== arg) {
        console.error('Error: pass only one of --check or --write.');
        process.exit(2);
      }
      mode = arg;
    } else if (arg === '-h' || arg === '--help') {
      usage();
      process.exit(0);
    } else {
      console.error(`Unknown argument: ${arg}`);
      usage();
      process.exit(2);
    }
  }
  if (!mode) {
    usage();
    process.exit(2);
  }
  return mode;
}

function normalizeLF(text) {
  return text.replace(/\r\n?/g, '\n');
}

function findBlock(text, label) {
  const normalized = normalizeLF(text);
  const lines = normalized.split('\n');
  const beginIndices = [];
  const endIndices = [];
  for (let i = 0; i < lines.length; i++) {
    const trimmed = lines[i].trim();
    if (trimmed === BEGIN_MARKER) beginIndices.push(i);
    if (trimmed === END_MARKER) endIndices.push(i);
  }
  if (beginIndices.length !== 1 || endIndices.length !== 1) {
    throw new Error(
      `${label}: expected exactly one "${BEGIN_MARKER}" (${beginIndices.length}) and one "${END_MARKER}" (${endIndices.length}).`
    );
  }
  const start = beginIndices[0];
  const end = endIndices[0];
  if (end <= start) {
    throw new Error(`${label}: "${END_MARKER}" (line ${end + 1}) appears before "${BEGIN_MARKER}" (line ${start + 1}).`);
  }
  return { lines, start, end, block: lines.slice(start, end + 1), hasCR: text.includes('\r') };
}

function reportDiff(sourceBlock, targetBlock, targetStartLine) {
  const maxLines = Math.max(sourceBlock.length, targetBlock.length);
  let mismatches = 0;
  const maxReport = 20;
  console.error(
    `Drift detected between Sources/CouchKit/Resources/couchkit-shim.js (${sourceBlock.length} lines) ` +
      `and Examples/web-play.html (${targetBlock.length} lines):`
  );
  for (let i = 0; i < maxLines; i++) {
    const srcLine = sourceBlock[i];
    const dstLine = targetBlock[i];
    if (srcLine === dstLine) continue;
    mismatches++;
    if (mismatches <= maxReport) {
      const htmlLineNo = targetStartLine + i + 1;
      console.error(`  line ${htmlLineNo}:`);
      console.error(`    - web-play.html:   ${dstLine === undefined ? '<missing>' : dstLine}`);
      console.error(`    + couchkit-shim.js: ${srcLine === undefined ? '<missing>' : srcLine}`);
    }
  }
  if (mismatches > maxReport) {
    console.error(`  ... and ${mismatches - maxReport} more differing line(s).`);
  }
  console.error("Run 'node scripts/sync-web-play.mjs --write' to resync Examples/web-play.html.");
}

function writeFileAtomic(destPath, content) {
  const tmpPath = path.join(path.dirname(destPath), `.${path.basename(destPath)}.tmp.${process.pid}`);
  let committed = false;
  try {
    fs.writeFileSync(tmpPath, content, 'utf8');
    fs.renameSync(tmpPath, destPath);
    committed = true;
  } finally {
    if (!committed) {
      try {
        fs.unlinkSync(tmpPath);
      } catch {
        // Ignore cleanup errors if temp file was never created or already removed.
      }
    }
  }
}

const mode = parseArgs(process.argv.slice(2));
const sourceText = fs.readFileSync(sourcePath, 'utf8');
const targetText = fs.readFileSync(targetPath, 'utf8');

const src = findBlock(sourceText, 'Sources/CouchKit/Resources/couchkit-shim.js');
if (src.hasCR) {
  console.error('Error: Sources/CouchKit/Resources/couchkit-shim.js contains CR/CRLF line endings; expected LF only.');
  process.exit(1);
}

const dst = findBlock(targetText, 'Examples/web-play.html');
const linesMatch =
  src.block.length === dst.block.length &&
  src.block.every((line, i) => line === dst.block[i]);
// Preserve exact LF byte-equality required by CouchDrawListTests.testWebPlayEmbedsVerbatimCanvasRuntime.
const inSync = linesMatch && !dst.hasCR;

if (mode === '--check') {
  if (!linesMatch) {
    reportDiff(src.block, dst.block, dst.start);
    process.exit(1);
  }
  if (dst.hasCR) {
    console.error(
      "Line-ending drift detected: Examples/web-play.html contains CR/CRLF endings instead of LF.\n" +
        "Run 'node scripts/sync-web-play.mjs --write' to normalize Examples/web-play.html."
    );
    process.exit(1);
  }
  console.log(`web-play.html Canvas2D block is in sync (${src.block.length} lines).`);
  process.exit(0);
}

if (inSync) {
  console.log(`web-play.html Canvas2D block is already in sync (${src.block.length} lines).`);
  process.exit(0);
}

const nextLines = [
  ...dst.lines.slice(0, dst.start),
  ...src.block,
  ...dst.lines.slice(dst.end + 1),
];
writeFileAtomic(targetPath, nextLines.join('\n'));
console.log(`Synced ${src.block.length} lines into Examples/web-play.html.`);
