// Type check for the standard Web APIs provided by couchkit-shim.js (typed via `/// <reference lib="dom" />` in couchkit.d.ts).

const enc: TextEncoder = new TextEncoder();
const bytes = enc.encode('héllo ✓ 🚀');
const intoRes: TextEncoderEncodeIntoResult = enc.encodeInto('abc', new Uint8Array(4));

const dec: TextDecoder = new TextDecoder('utf-8', { fatal: true, ignoreBOM: false });
const text: string = dec.decode(bytes.subarray(0, 4), { stream: true }) + dec.decode(bytes.subarray(4));

const ac: AbortController = new AbortController();
const sig: AbortSignal = ac.signal;
sig.throwIfAborted();
const preAborted: AbortSignal = AbortSignal.abort('done');
const combined: AbortSignal = AbortSignal.any([sig, preAborted]);

const blob: Blob = new Blob([bytes], { type: 'image/png' });
const url: string = (self.URL || URL).createObjectURL(blob);
const img = document.createElementNS('http://www.w3.org/1999/xhtml', 'img') as HTMLImageElement;
img.src = url;

async function checkAsync(): Promise<ImageBitmap> {
  const res = await fetch(url, { signal: combined });
  const fetched = await res.blob();
  const bmp = await createImageBitmap(fetched, { premultiplyAlpha: 'none', colorSpaceConversion: 'none' });
  URL.revokeObjectURL(url);
  void intoRes;
  void text;
  return bmp;
}

void checkAsync;
