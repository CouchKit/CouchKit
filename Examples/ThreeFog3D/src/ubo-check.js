// A self-check for CouchKit3D's WebGL 2 uniform buffers and asynchronous readback, run by CouchKit3D's simulator
// tests (CouchGLThreeTests) from the bundle `npm run build:check` writes. A UniformsGroup ShaderMaterial draws into
// a render target, the group's color changes (a uniform-buffer update), and readRenderTargetPixelsAsync reads the
// target back through a PIXEL_PACK_BUFFER, a fence and getBufferSubData.
import * as THREE from 'three';

globalThis.runThreeUBOCheck = function (gl, done) {
  try {
    const renderer = new THREE.WebGLRenderer({ canvas: gl.canvas, context: gl, antialias: false });
    const tint = new THREE.UniformsGroup();
    tint.setName('Tint');
    tint.add(new THREE.Uniform(new THREE.Vector4(0, 1, 0, 1)));
    const material = new THREE.ShaderMaterial({
      glslVersion: THREE.GLSL3,
      vertexShader: 'void main() { gl_Position = vec4(position.xy, 0.0, 1.0); }',
      fragmentShader: 'uniform Tint { vec4 color; };\nlayout(location = 0) out vec4 fragColor;\nvoid main() { fragColor = color; }',
    });
    material.uniformsGroups = [tint];
    const scene = new THREE.Scene();
    scene.add(new THREE.Mesh(new THREE.PlaneGeometry(2, 2), material));
    const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);
    const target = new THREE.WebGLRenderTarget(4, 4);
    renderer.setRenderTarget(target);
    renderer.render(scene, camera);
    tint.uniforms[0].value.set(0.2, 0.4, 1, 1);
    renderer.render(scene, camera);
    const renderError = gl.getError();
    renderer.setRenderTarget(null);
    // Back on the canvas, Three calls drawBuffers([BACK]); CanvasNative's canvas is itself a framebuffer object, so
    // that raises INVALID_OPERATION, a separate issue. Only the render above and the readback below are checked.
    gl.getError();
    const pixels = new Uint8Array(4 * 4 * 4);
    renderer.readRenderTargetPixelsAsync(target, 0, 0, 4, 4, pixels).then(
      () => done({ first: Array.from(pixels.slice(0, 4)), last: Array.from(pixels.slice(60, 64)), renderError, readbackError: gl.getError() }),
      (e) => done({ error: String((e && e.message) || e) }));
  } catch (e) {
    done({ error: String((e && e.stack) || e) });
  }
};
