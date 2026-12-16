// A self-check for CouchKit3D's compressed texture support, run by CouchKit3D's simulator tests (CouchGLThreeTests)
// from the bundle `npm run build:check` writes. Three's WebGLRenderer enables WEBGL_compressed_texture_etc (and
// WEBGL_compressed_texture_astc when advertised) through getExtension and uploads CompressedTexture mipmaps through
// compressedTexImage2D.
import * as THREE from 'three';

const ETC2_RED = new Uint8Array([0xff, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
const ETC2_GREEN = new Uint8Array([0x00, 0xff, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);

function astcSolid(r, g, b, a = 255) {
  const b16 = (c) => (c << 8) | c;
  const R = b16(r), G = b16(g), B = b16(b), A = b16(a);
  return new Uint8Array([
    0xfc, 0xfd, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    R & 0xff, R >> 8, G & 0xff, G >> 8, B & 0xff, B >> 8, A & 0xff, A >> 8,
  ]);
}

globalThis.runThreeCompressedTextureCheck = function (gl, done) {
  try {
    const renderer = new THREE.WebGLRenderer({ canvas: gl.canvas, context: gl, antialias: false });
    const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);
    const quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2));
    const scene = new THREE.Scene();
    scene.add(quad);
    const rt = new THREE.WebGLRenderTarget(8, 8);
    const errors = [];
    const note = (step) => { for (let e; (e = gl.getError()) !== gl.NO_ERROR;) errors.push(`${step}: ${e}`); };
    const renderTex = (tex, label) => {
      tex.minFilter = tex.magFilter = THREE.NearestFilter;
      tex.generateMipmaps = false;
      tex.needsUpdate = true;
      quad.material = new THREE.MeshBasicMaterial({ map: tex });
      renderer.setRenderTarget(rt);
      renderer.render(scene, camera);
      const p = new Uint8Array(4);
      renderer.readRenderTargetPixels(rt, 4, 4, 1, 1, p);
      note(label);
      return Array.from(p);
    };

    const etcRed = new THREE.CompressedTexture([{ data: ETC2_RED, width: 4, height: 4 }], 4, 4, THREE.RGB_ETC2_Format);
    const etcGreen = new THREE.CompressedTexture([{ data: ETC2_GREEN, width: 4, height: 4 }], 4, 4, THREE.RGB_ETC2_Format);
    const result = {
      errors,
      etcRed: renderTex(etcRed, 'etcRed'),
      etcGreen: renderTex(etcGreen, 'etcGreen'),
      astcSupported: Boolean(renderer.extensions.has('WEBGL_compressed_texture_astc')),
    };
    if (result.astcSupported) {
      const astcMag = new THREE.CompressedTexture(
        [{ data: astcSolid(255, 0, 255, 255), width: 4, height: 4 }], 4, 4, THREE.RGBA_ASTC_4x4_Format,
      );
      result.astcMagenta = renderTex(astcMag, 'astcMagenta');
    }
    renderer.setRenderTarget(null);
    gl.getError();
    done(result);
  } catch (e) {
    done({ error: String((e && e.stack) || e) });
  }
};
