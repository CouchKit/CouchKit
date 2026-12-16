// A binary glTF (built here, so the run needs no files) with a PNG base-colour texture, loaded through
// GLTFLoader.parse: exercises the loader's image decode path as well as a textured, lit PBR mesh.
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { encodePNG } from './util.js';

export default {
  frames: 4,
  async setup({ THREE, renderer, width, height, warn }) {
    renderer.setClearColor(0x14161c, 1);
    // GLTFLoader reads a .glb's JSON chunk with TextDecoder, which the TV runtime doesn't provide. Polyfill it for
    // this scene so it still checks the render, and say so in the report.
    if (typeof TextDecoder === 'undefined') {
      warn('TextDecoder is not provided by the runtime; polyfilled for GLTFLoader');
      globalThis.TextDecoder = class {
        decode(view) {
          const bytes = view instanceof Uint8Array ? view : new Uint8Array(view.buffer || view, view.byteOffset || 0, view.byteLength);
          let s = '';
          for (let i = 0; i < bytes.length; i += 8192) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 8192));
          return decodeURIComponent(escape(s));
        }
      };
    }
    const glb = buildGLB(THREE);
    const gltf = await new Promise((resolve, reject) => new GLTFLoader().parse(glb, '', resolve, reject));
    const scene = new THREE.Scene();
    const model = gltf.scene;
    model.rotation.set(0.5, 0.7, 0);
    scene.add(model);
    const sun = new THREE.DirectionalLight(0xffffff, 2.5);
    sun.position.set(2, 3, 4);
    scene.add(sun, new THREE.AmbientLight(0xffffff, 0.8));
    const camera = new THREE.PerspectiveCamera(40, width / height, 0.1, 50);
    camera.position.set(0, 0, 4.2);
    let textured = false;
    model.traverse((o) => { if (o.material && o.material.map && o.material.map.image) textured = true; });
    if (!textured) throw new Error('glTF texture image did not load');
    return { render: () => renderer.render(scene, camera) };
  },
};

function checker() {
  const S = 64, px = new Uint8Array(S * S * 4);
  const quad = [[230, 80, 60], [60, 170, 230], [240, 200, 60], [90, 200, 110]];
  for (let y = 0; y < S; y++) for (let x = 0; x < S; x++) {
    const [r, g, b] = quad[(y >= S / 2 ? 2 : 0) + (x >= S / 2 ? 1 : 0)];
    const dark = ((x >> 3) + (y >> 3)) & 1;
    px.set(dark ? [r * 0.45, g * 0.45, b * 0.45, 255] : [r, g, b, 255], (y * S + x) * 4);
  }
  return encodePNG(S, S, px);
}

function buildGLB(THREE) {
  const box = new THREE.BoxGeometry(1.6, 1.6, 1.6);
  const arrays = [box.attributes.position.array, box.attributes.normal.array, box.attributes.uv.array, new Uint16Array(box.index.array)];
  const png = checker();
  const views = [], parts = [];
  let offset = 0;
  for (const a of [...arrays, png]) {
    const bytes = new Uint8Array(a.buffer, a.byteOffset, a.byteLength);
    views.push({ buffer: 0, byteOffset: offset, byteLength: bytes.length });
    parts.push(bytes);
    offset += (bytes.length + 3) & ~3;
  }
  const count = box.attributes.position.count;
  const pos = box.attributes.position.array;
  const json = {
    asset: { version: '2.0' },
    scene: 0, scenes: [{ nodes: [0] }], nodes: [{ mesh: 0 }],
    meshes: [{ primitives: [{ attributes: { POSITION: 0, NORMAL: 1, TEXCOORD_0: 2 }, indices: 3, material: 0 }] }],
    materials: [{ pbrMetallicRoughness: { baseColorTexture: { index: 0 }, metallicFactor: 0, roughnessFactor: 0.8 } }],
    textures: [{ sampler: 0, source: 0 }],
    samplers: [{ magFilter: 9728, minFilter: 9987, wrapS: 10497, wrapT: 10497 }],
    images: [{ bufferView: 4, mimeType: 'image/png' }],
    accessors: [
      { bufferView: 0, componentType: 5126, count, type: 'VEC3', min: [Math.min(...pos), Math.min(...pos), Math.min(...pos)], max: [Math.max(...pos), Math.max(...pos), Math.max(...pos)] },
      { bufferView: 1, componentType: 5126, count, type: 'VEC3' },
      { bufferView: 2, componentType: 5126, count, type: 'VEC2' },
      { bufferView: 3, componentType: 5123, count: box.index.count, type: 'SCALAR' },
    ],
    bufferViews: views,
    buffers: [{ byteLength: offset }],
  };
  // JSON.stringify of this object is ASCII; TextEncoder isn't available on every host (tvOS JavaScriptCore).
  const text = Uint8Array.from(JSON.stringify(json), (c) => c.charCodeAt(0));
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
