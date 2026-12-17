// A self-check for CouchKit3D's WebGL extension & Three.js capabilities reporting, run by CouchGLThreeTests
// from `npm run build:check`. Verifies Three's WebGLRenderer probes float color buffers, anisotropy (actually
// setting TEXTURE_MAX_ANISOTROPY_EXT on a mipmapped linear texture), float linear filtering, ASTC/ETC, and
// async WEBGL_lose_context without GL errors.
import * as THREE from 'three';

globalThis.runThreeExtensionCheck = function (gl, done) {
  try {
    const renderer = new THREE.WebGLRenderer({ canvas: gl.canvas, context: gl, antialias: false });
    const supported = gl.getSupportedExtensions() || [];
    const maxAnisotropy = renderer.capabilities.getMaxAnisotropy();
    const hasColorBufferFloat = renderer.extensions.has('EXT_color_buffer_float');
    const hasColorBufferHalfFloat = renderer.extensions.has('EXT_color_buffer_half_float');
    const hasFloatLinear = renderer.extensions.has('OES_texture_float_linear');
    const hasAnisotropy = renderer.extensions.has('EXT_texture_filter_anisotropic');
    const hasAstc = renderer.extensions.has('WEBGL_compressed_texture_astc');
    const hasEtc = renderer.extensions.has('WEBGL_compressed_texture_etc');
    const hasLoseContext = renderer.extensions.has('WEBGL_lose_context');

    // Use a 4x4 mipmapped linear DataTexture so Three.js actually invokes texParameterf(TEXTURE_MAX_ANISOTROPY_EXT).
    const texels = new Uint8Array(4 * 4 * 4);
    for (let i = 0; i < texels.length; i += 4) { texels[i] = 255; texels[i + 1] = 64; texels[i + 2] = 32; texels[i + 3] = 255; }
    const tex = new THREE.DataTexture(texels, 4, 4);
    tex.minFilter = THREE.LinearMipmapLinearFilter;
    tex.magFilter = THREE.LinearFilter;
    tex.generateMipmaps = true;
    const wantAniso = hasAnisotropy ? Math.min(4, maxAnisotropy) : 1;
    tex.anisotropy = wantAniso;
    tex.needsUpdate = true;

    const rt = new THREE.WebGLRenderTarget(8, 8, { type: THREE.HalfFloatType });
    const scene = new THREE.Scene();
    const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);
    scene.add(new THREE.Mesh(new THREE.PlaneGeometry(2, 2), new THREE.MeshBasicMaterial({ map: tex })));
    renderer.setRenderTarget(rt);
    renderer.render(scene, camera);
    const fboComplete = gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE;
    let appliedAniso = 0;
    if (hasAnisotropy) {
      const anisoExt = renderer.extensions.get('EXT_texture_filter_anisotropic');
      appliedAniso = gl.getTexParameter(gl.TEXTURE_2D, anisoExt.TEXTURE_MAX_ANISOTROPY_EXT);
    }
    renderer.setRenderTarget(null);
    const errors = [];
    for (let err; (err = gl.getError()) !== gl.NO_ERROR;) errors.push(err);

    // Exercise async forceContextLoss -> webglcontextlost (Three calls preventDefault) -> forceContextRestore.
    let sawLost = false, sawRestored = false;
    gl.canvas.addEventListener('webglcontextlost', () => {
      sawLost = true;
      setTimeout(() => renderer.forceContextRestore(), 0);
    });
    gl.canvas.addEventListener('webglcontextrestored', () => {
      sawRestored = true;
      for (let err; (err = gl.getError()) !== gl.NO_ERROR;) errors.push(err);
      rt.dispose();
      tex.dispose();
      renderer.dispose();
      done({
        supported,
        maxAnisotropy,
        wantAniso,
        appliedAniso,
        hasColorBufferFloat,
        hasColorBufferHalfFloat,
        hasFloatLinear,
        hasAnisotropy,
        hasAstc,
        hasEtc,
        hasLoseContext,
        fboComplete,
        sawLost,
        sawRestored,
        restored: !gl.isContextLost(),
        errors,
      });
    });
    renderer.forceContextLoss();
  } catch (e) {
    done({ error: String((e && e.stack) || e) });
  }
};
