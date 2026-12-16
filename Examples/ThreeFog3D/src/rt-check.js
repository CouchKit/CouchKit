// A self-check for CouchKit3D's render-target extras, run by CouchKit3D's simulator tests (CouchGLThreeTests) from the
// bundle `npm run build:check` writes. Three clears each layer of a WebGL3DRenderTarget and a WebGLArrayRenderTarget
// (framebufferTextureLayer), samples one layer back in a shader, copies the layers into a second target
// (copyTextureToTexture: copyTexSubImage3D), copies the canvas into a FramebufferTexture (copyFramebufferToTexture:
// copyTexSubImage2D), and clears signed and unsigned integer targets (clearBufferiv / clearBufferuiv).
import * as THREE from 'three';

const LAYER_COLORS = [[1, 0, 0], [0, 1, 0], [0, 0, 1]];

globalThis.runThreeRenderTargetCheck = function (gl, done) {
  try {
    const renderer = new THREE.WebGLRenderer({ canvas: gl.canvas, context: gl, antialias: false });
    const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);
    const quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2));
    const scene = new THREE.Scene();
    scene.add(quad);
    const errors = [];
    const note = (step) => { for (let e; (e = gl.getError()) !== gl.NO_ERROR;) errors.push(`${step}: ${e}`); };
    const pixel = (rt, layer) => {
      renderer.setRenderTarget(rt, layer);
      const p = new Uint8Array(4);
      renderer.readRenderTargetPixels(rt, 1, 1, 1, 1, p);
      return Array.from(p);
    };
    const toCanvas = () => {
      renderer.setRenderTarget(null);
      // Back on the canvas Three calls drawBuffers([BACK]), which CanvasNative's canvas (itself a framebuffer
      // object) rejects with INVALID_OPERATION: a separate issue, so that error is dropped.
      gl.getError();
    };
    // Samples layer 1 of a 3D or array texture over a 4×4 target.
    const sampleLayer = (texture, is3D) => {
      quad.material = new THREE.ShaderMaterial({
        glslVersion: THREE.GLSL3,
        uniforms: { map: { value: texture } },
        vertexShader: 'void main() { gl_Position = vec4(position.xy, 0.0, 1.0); }',
        fragmentShader: is3D
          ? 'precision highp sampler3D;\nuniform sampler3D map;\nout vec4 fragColor;\nvoid main() { fragColor = texture(map, vec3(0.5, 0.5, 0.5)); }'
          : 'precision highp sampler2DArray;\nuniform sampler2DArray map;\nout vec4 fragColor;\nvoid main() { fragColor = texture(map, vec3(0.5, 0.5, 1.0)); }',
      });
      const out = new THREE.WebGLRenderTarget(4, 4);
      renderer.setRenderTarget(out);
      renderer.render(scene, camera);
      return pixel(out);
    };

    const result = { errors };
    for (const [name, Target] of [['target3D', THREE.WebGL3DRenderTarget], ['arrayTarget', THREE.WebGLArrayRenderTarget]]) {
      const rt = new Target(4, 4, 3);
      LAYER_COLORS.forEach((c, layer) => {
        renderer.setRenderTarget(rt, layer);
        renderer.setClearColor(new THREE.Color(...c), 1);
        renderer.clear();
      });
      note(`${name} clear`);
      const copy = new Target(4, 4, 3);
      renderer.initRenderTarget(copy);
      renderer.copyTextureToTexture(rt.texture, copy.texture);
      note(`${name} copyTextureToTexture`);
      // Rebinding layer 0 after the last clear (layer 2) must make it the copy source.
      renderer.setRenderTarget(rt, 0);
      const layerCopy = new THREE.FramebufferTexture(4, 4);
      renderer.copyFramebufferToTexture(layerCopy);
      note(`${name} copyFramebufferToTexture`);
      const layerCopyTarget = new THREE.WebGLRenderTarget(4, 4);
      quad.material = new THREE.MeshBasicMaterial({ map: layerCopy });
      renderer.setRenderTarget(layerCopyTarget);
      renderer.render(scene, camera);
      const layer0Copy = pixel(layerCopyTarget);
      result[name] = {
        layer0Copy,
        layers: LAYER_COLORS.map((_, layer) => pixel(rt, layer)),
        copied: LAYER_COLORS.map((_, layer) => pixel(copy, layer)),
        sampledLayer1: sampleLayer(rt.texture, name === 'target3D'),
      };
      note(`${name} read`);
    }

    toCanvas();
    renderer.setClearColor(new THREE.Color(1, 0, 1), 1);
    renderer.clear();
    const framebufferTexture = new THREE.FramebufferTexture(4, 4);
    renderer.copyFramebufferToTexture(framebufferTexture);
    note('copyFramebufferToTexture');
    quad.material = new THREE.MeshBasicMaterial({ map: framebufferTexture });
    const shown = new THREE.WebGLRenderTarget(4, 4);
    renderer.setRenderTarget(shown);
    renderer.render(scene, camera);
    result.framebufferTexture = pixel(shown);
    note('framebufferTexture draw');
    // A second copy into the same FramebufferTexture replaces the first.
    toCanvas();
    renderer.setClearColor(new THREE.Color(0, 1, 1), 1);
    renderer.clear();
    renderer.copyFramebufferToTexture(framebufferTexture);
    renderer.setRenderTarget(shown);
    renderer.render(scene, camera);
    result.framebufferTextureAgain = pixel(shown);
    note('framebufferTexture second copy');

    for (const [name, type, internalFormat, View, glType] of [
      ['intTarget', THREE.IntType, 'RGBA32I', Int32Array, gl.INT],
      ['uintTarget', THREE.UnsignedIntType, 'RGBA32UI', Uint32Array, gl.UNSIGNED_INT],
    ]) {
      const rt = new THREE.WebGLRenderTarget(2, 2, { type, format: THREE.RGBAIntegerFormat, internalFormat });
      renderer.setRenderTarget(rt);
      renderer.setClearColor(new THREE.Color(1, 0, 1), 1);
      renderer.clear(true, false, false);
      const p = new View(4);
      gl.readPixels(0, 0, 1, 1, gl.RGBA_INTEGER, glType, p);
      result[name] = Array.from(p);
      note(name);
    }
    toCanvas();
    done(result);
  } catch (e) {
    done({ error: String((e && e.stack) || e) });
  }
};
