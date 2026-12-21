// End-to-end Three.js GLTFLoader check for CouchKit3D simulator tests (CouchGLThreeTests):
// parses a minimal embedded-PNG .glb with stock GLTFLoader (ZERO polyfills), exercising both the default
// ImageBitmapLoader path (TextDecoder -> AbortController -> self.URL.createObjectURL(Blob) -> fetch -> createImageBitmap)
// and the fallback ImageLoader / TextureLoader path (document.createElementNS('...','img') + blob: URL),
// renders each loaded textured mesh with WebGLRenderer, and reads back the rendered texel color.
import * as THREE from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';

const CRC = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();

function encodePNG(width, height, rgba) {
  const row = width * 4 + 1;
  const raw = new Uint8Array(row * height);
  for (let y = 0; y < height; y++) raw.set(rgba.subarray(y * width * 4, (y + 1) * width * 4), y * row + 1);
  const z = new Uint8Array(2 + 5 + raw.length + 4);
  z[0] = 0x78; z[1] = 0x01;
  z[2] = 1; z[3] = raw.length & 255; z[4] = raw.length >>> 8;
  z[5] = ~raw.length & 255; z[6] = (~raw.length >>> 8) & 255;
  z.set(raw, 7);
  let a = 1, b = 0;
  for (let i = 0; i < raw.length; i++) { a = (a + raw[i]) % 65521; b = (b + a) % 65521; }
  new DataView(z.buffer).setUint32(7 + raw.length, ((b << 16) | a) >>> 0);
  const chunk = (type, data) => {
    const out = new Uint8Array(12 + data.length);
    const dv = new DataView(out.buffer);
    dv.setUint32(0, data.length);
    for (let i = 0; i < 4; i++) out[4 + i] = type.charCodeAt(i);
    out.set(data, 8);
    let c = 0xffffffff;
    for (let i = 4; i < 8 + data.length; i++) c = CRC[(c ^ out[i]) & 255] ^ (c >>> 8);
    dv.setUint32(8 + data.length, (c ^ 0xffffffff) >>> 0);
    return out;
  };
  const ihdr = new Uint8Array(13);
  const hv = new DataView(ihdr.buffer);
  hv.setUint32(0, width); hv.setUint32(4, height);
  ihdr.set([8, 6, 0, 0, 0], 8);
  const parts = [new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr), chunk('IDAT', z), chunk('IEND', new Uint8Array(0))];
  const png = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let p = 0;
  for (const part of parts) { png.set(part, p); p += part.length; }
  return png;
}

function buildTexturedQuadGLB(rgba) {
  const pos = new Float32Array([-1, -1, 0, 1, -1, 0, 1, 1, 0, -1, 1, 0]);
  const uv = new Float32Array([0, 1, 1, 1, 1, 0, 0, 0]);
  const idx = new Uint16Array([0, 1, 2, 0, 2, 3]);
  const png = encodePNG(2, 2, new Uint8Array(rgba));
  const views = [], parts = [];
  let offset = 0;
  for (const a of [pos, uv, idx, png]) {
    const bytes = new Uint8Array(a.buffer, a.byteOffset, a.byteLength);
    views.push({ buffer: 0, byteOffset: offset, byteLength: bytes.length });
    parts.push(bytes);
    offset += (bytes.length + 3) & ~3;
  }
  const json = {
    asset: { version: '2.0' },
    scene: 0, scenes: [{ nodes: [0] }], nodes: [{ mesh: 0 }],
    meshes: [{ primitives: [{ attributes: { POSITION: 0, TEXCOORD_0: 1 }, indices: 2, material: 0 }] }],
    materials: [{
      extensions: { KHR_materials_unlit: {} },
      pbrMetallicRoughness: { baseColorTexture: { index: 0 } },
    }],
    extensionsUsed: ['KHR_materials_unlit'],
    textures: [{ sampler: 0, source: 0 }],
    samplers: [{ magFilter: 9728, minFilter: 9728, wrapS: 33071, wrapT: 33071 }],
    images: [{ bufferView: 3, mimeType: 'image/png' }],
    accessors: [
      { bufferView: 0, componentType: 5126, count: 4, type: 'VEC3', min: [-1, -1, 0], max: [1, 1, 0] },
      { bufferView: 1, componentType: 5126, count: 4, type: 'VEC2' },
      { bufferView: 2, componentType: 5123, count: 6, type: 'SCALAR' },
    ],
    bufferViews: views,
    buffers: [{ byteLength: offset }],
  };
  const text = new TextEncoder().encode(JSON.stringify(json));
  const jsonLen = (text.length + 3) & ~3;
  const glb = new Uint8Array(12 + 8 + jsonLen + 8 + offset);
  const dv = new DataView(glb.buffer);
  dv.setUint32(0, 0x46546c67, true); dv.setUint32(4, 2, true); dv.setUint32(8, glb.length, true);
  dv.setUint32(12, jsonLen, true); dv.setUint32(16, 0x4e4f534a, true);
  glb.fill(0x20, 20, 20 + jsonLen);
  glb.set(text, 20);
  const bin = 20 + jsonLen;
  dv.setUint32(bin, offset, true); dv.setUint32(bin + 4, 0x004e4942, true);
  let o = bin + 8;
  for (const p of parts) { glb.set(p, o); o += (p.length + 3) & ~3; }
  return glb.buffer;
}

globalThis.runThreeGLTFCheck = function (gl, done) {
  (async function () {
    const renderer = new THREE.WebGLRenderer({ canvas: gl.canvas, context: gl, antialias: false });
    renderer.setSize(gl.drawingBufferWidth, gl.drawingBufferHeight, false);
    const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, -1, 1);

    // 2x2 texture: top-left red, top-right green, bottom-left blue, bottom-right yellow.
    const glb = buildTexturedQuadGLB([
      255, 0, 0, 255,   0, 255, 0, 255,
      0, 0, 255, 255,   255, 255, 0, 255,
    ]);

    async function renderParsed() {
      const gltf = await new Promise((resolve, reject) => new GLTFLoader().parse(glb.slice(0), '', resolve, reject));
      const scene = new THREE.Scene();
      scene.add(gltf.scene);
      let imageKind = null;
      gltf.scene.traverse((o) => {
        if (o.material && o.material.map && o.material.map.image) {
          const img = o.material.map.image;
          imageKind = img instanceof ImageBitmap ? 'ImageBitmap' : img instanceof HTMLImageElement ? 'HTMLImageElement' : typeof img;
        }
      });
      renderer.setClearColor(0x000000, 1);
      renderer.render(scene, camera);
      const w = gl.drawingBufferWidth, h = gl.drawingBufferHeight;
      const at = (x, y) => {
        const px = new Uint8Array(4);
        gl.readPixels(x, y, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);
        return Array.from(px);
      };
      return {
        imageKind,
        topLeft: at(w >> 2, (h * 3) >> 2),
        topRight: at((w * 3) >> 2, (h * 3) >> 2),
        bottomLeft: at(w >> 2, h >> 2),
        bottomRight: at((w * 3) >> 2, h >> 2),
        glError: gl.getError(),
      };
    }

    // 1. Default path: ImageBitmapLoader (createImageBitmap is present).
    const bitmapPath = await renderParsed();

    // 2. Fallback ImageLoader / TextureLoader path (temporarily hide createImageBitmap).
    const savedCIB = globalThis.createImageBitmap;
    globalThis.createImageBitmap = undefined;
    let imagePath;
    try {
      imagePath = await renderParsed();
    } finally {
      globalThis.createImageBitmap = savedCIB;
    }

    done({ bitmapPath, imagePath, revision: THREE.REVISION });
  })().catch((e) => done({ error: String((e && e.message) || e) }));
};
