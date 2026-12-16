// A self-check for the WebGL calls a Three.js ShaderMaterial reaches, run by CouchKit3D's simulator tests
// (CouchGLThreeTests) from the bundle `npm run build:check` writes:
// - geometry without `uv` or `color`: Three sets their default values with vertexAttrib2fv / vertexAttrib3fv;
// - a `uvec3` uniform: uniform3uiv;
// - a shader that does not compile: Three's error report quotes the source lines around the error (getShaderSource).
import * as THREE from 'three';

globalThis.runThreeShaderCheck = function (gl) {
  const logged = [];
  THREE.setConsoleFunction((level, message, ...rest) => logged.push(level + ': ' + [message, ...rest].map(String).join(' ')));
  try {
    const renderer = new THREE.WebGLRenderer({ canvas: gl.canvas, context: gl, antialias: false });
    const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);
    const geometry = new THREE.BufferGeometry();
    geometry.setAttribute('position', new THREE.Float32BufferAttribute([-1, -1, 0, 3, -1, 0, -1, 3, 0], 3));

    const material = new THREE.ShaderMaterial({
      glslVersion: THREE.GLSL3,
      vertexColors: true,
      uniforms: { ids: { value: [3, 7, 77] } },
      vertexShader: 'out vec2 vUv;\nout vec3 vColor;\nvoid main() { vUv = uv; vColor = color; gl_Position = vec4(position, 1.0); }',
      fragmentShader: 'uniform uvec3 ids;\nin vec2 vUv;\nin vec3 vColor;\nlayout(location = 0) out vec4 fragColor;\n' +
        'void main() { fragColor = vec4(vColor * 0.5 + vec3(vUv, 0.0), float(ids.z) / 255.0); }',
    });
    material.defaultAttributeValues = { color: [1, 0.4, 0.2], uv: [0.25, 0.5], uv1: [0, 0] };
    const scene = new THREE.Scene();
    scene.add(new THREE.Mesh(geometry, material));
    const target = new THREE.WebGLRenderTarget(4, 4);
    renderer.setRenderTarget(target);
    renderer.render(scene, camera);
    const renderError = gl.getError();
    const pixel = new Uint8Array(4);
    renderer.readRenderTargetPixels(target, 1, 1, 1, 1, pixel);

    const broken = new THREE.ShaderMaterial({
      vertexShader: 'void main() { gl_Position = vec4(position, 1.0); }',
      fragmentShader: 'void main() {\n  gl_FragColor = vec4(missingThing);\n}',
    });
    const brokenScene = new THREE.Scene();
    brokenScene.add(new THREE.Mesh(geometry, broken));
    renderer.render(brokenScene, camera);
    renderer.setRenderTarget(null);
    gl.getError();
    return { pixel: Array.from(pixel), renderError, logged };
  } catch (e) {
    return { error: String((e && e.stack) || e), logged };
  } finally {
    THREE.setConsoleFunction(null);
  }
};
