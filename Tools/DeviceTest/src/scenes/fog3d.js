// Volumetric fog raymarched through a 64³ R8 Data3DTexture (texStorage3D + texSubImage3D, LINEAR, REPEAT on all
// three axes) over a pillared hall, at a fixed time with no jitter so every platform renders the same frame.
import { rng } from './util.js';

const N = 64, STEPS = 20, TIME = 6;

export default {
  setup({ THREE, renderer, width, height }) {
    renderer.setClearColor(0x0b0f14, 1);
    const voxels = new Uint8Array(N * N * N);
    fillNoise(voxels);
    const volume = new THREE.Data3DTexture(voxels, N, N, N);
    volume.format = THREE.RedFormat;
    volume.minFilter = volume.magFilter = THREE.LinearFilter;
    volume.wrapS = volume.wrapT = volume.wrapR = THREE.RepeatWrapping;
    volume.unpackAlignment = 1;
    volume.needsUpdate = true;
    const uniforms = {
      fogVolume: { value: volume },
      fogTime: { value: TIME },
      lanternPos: { value: [new THREE.Vector3(-1.4, 1.3, -5), new THREE.Vector3(1.8, 2.5, -10)] },
      lanternColor: { value: [new THREE.Color(1.6, 0.85, 0.35), new THREE.Color(0.3, 0.9, 1.1)] },
    };
    const withFog = (material) => {
      material.onBeforeCompile = (shader) => {
        Object.assign(shader.uniforms, uniforms);
        shader.vertexShader = 'varying vec3 vFogWorld;\n' + shader.vertexShader.replace('#include <project_vertex>', `#include <project_vertex>
          { vec4 w = vec4(transformed, 1.0);
            #ifdef USE_INSTANCING
              w = instanceMatrix * w;
            #endif
            vFogWorld = (modelMatrix * w).xyz; }`);
        shader.fragmentShader = FOG + shader.fragmentShader.replace('#include <fog_fragment>', 'gl_FragColor = applyVolumeFog(gl_FragColor);');
      };
      return material;
    };
    const scene = new THREE.Scene();
    const camera = new THREE.PerspectiveCamera(62, width / height, 0.1, 200);
    camera.position.set(0.3, 1.7, 0);
    camera.lookAt(0.1, 1.6, -6);
    const floor = new THREE.Mesh(new THREE.PlaneGeometry(14, 80), withFog(new THREE.MeshLambertMaterial({ color: 0x3b3a40 })));
    floor.rotation.x = -Math.PI / 2;
    floor.position.z = -30;
    const columns = 16;
    const pillars = new THREE.InstancedMesh(new THREE.BoxGeometry(0.8, 5.5, 0.8), withFog(new THREE.MeshLambertMaterial({ color: 0x77716a })), columns * 2);
    const m = new THREE.Matrix4();
    for (let i = 0; i < columns; i++) {
      pillars.setMatrixAt(i * 2, m.makeTranslation(-3.1, 2.75, 2 - i * 4));
      pillars.setMatrixAt(i * 2 + 1, m.makeTranslation(3.1, 2.75, 2 - i * 4));
    }
    const sky = new THREE.Mesh(new THREE.SphereGeometry(60, 24, 12), withFog(new THREE.MeshBasicMaterial({ color: 0x0b0f14, side: THREE.BackSide })));
    sky.position.copy(camera.position);
    scene.add(floor, pillars, sky, new THREE.AmbientLight(0x8a94a8, 1.1));
    uniforms.lanternColor.value.forEach((color, i) => {
      const light = new THREE.PointLight(color.clone().multiplyScalar(0.6), 9, 0, 1.5);
      light.position.copy(uniforms.lanternPos.value[i]);
      light.add(new THREE.Mesh(new THREE.SphereGeometry(0.12, 12, 8), withFog(new THREE.MeshBasicMaterial({ color: color.clone() }))));
      scene.add(light);
    });
    return { render: () => renderer.render(scene, camera) };
  },
};

const FOG = `
uniform highp sampler3D fogVolume;
uniform float fogTime;
uniform vec3 lanternPos[2];
uniform vec3 lanternColor[2];
varying vec3 vFogWorld;
vec4 applyVolumeFog(vec4 color) {
  const float RANGE = 16.0;
  vec3 seg = vFogWorld - cameraPosition;
  float dist = length(seg);
  vec3 rd = seg / max(dist, 1e-4);
  float dt = min(dist, RANGE) / ${STEPS}.0;
  float trans = 1.0;
  vec3 acc = vec3(0.0);
  for (int i = 0; i < ${STEPS}; i++) {
    vec3 p = cameraPosition + rd * (dt * (float(i) + 0.5));
    float n = texture(fogVolume, p * 0.125 + vec3(fogTime * 0.013, 0.0, fogTime * 0.021)).r;
    float dens = smoothstep(0.42, 0.74, n) * exp(-max(p.y, 0.0) * 0.45) * 0.85 + 0.008;
    vec3 light = vec3(0.07, 0.08, 0.1);
    for (int k = 0; k < 2; k++) { vec3 d = lanternPos[k] - p; light += lanternColor[k] * 0.55 / (1.0 + dot(d, d) * 1.4); }
    float a = 1.0 - exp(-dens * dt);
    acc += trans * a * light;
    trans *= 1.0 - a;
  }
  float haze = 1.0 - exp(-max(dist - RANGE, 0.0) * 0.06);
  vec3 col = color.rgb * trans + acc;
  return vec4(mix(col, vec3(0.05, 0.06, 0.08), haze * trans), color.a);
}
`;

// Tileable two-octave value noise on the N³ grid.
function fillNoise(out) {
  const r = rng(1337);
  const acc = new Float32Array(N * N * N);
  let amp = 0.65;
  for (const size of [8, 16]) {
    const v = Float32Array.from({ length: size ** 3 }, r);
    const cell = N / size;
    const at = (k) => { const f = k / cell, f0 = Math.floor(f), t = f - f0; return [f0 % size, (f0 + 1) % size, t * t * (3 - 2 * t)]; };
    for (let z = 0, i = 0; z < N; z++) {
      const [z0, z1, tz] = at(z);
      for (let y = 0; y < N; y++) {
        const [y0, y1, ty] = at(y);
        for (let x = 0; x < N; x++, i++) {
          const [x0, x1, tx] = at(x);
          const s = (zz, yy) => v[(zz * size + yy) * size + x0] + (v[(zz * size + yy) * size + x1] - v[(zz * size + yy) * size + x0]) * tx;
          const c0 = s(z0, y0) + (s(z0, y1) - s(z0, y0)) * ty, c1 = s(z1, y0) + (s(z1, y1) - s(z1, y0)) * ty;
          acc[i] += amp * (c0 + (c1 - c0) * tz);
        }
      }
    }
    amp = 0.35;
  }
  for (let i = 0; i < acc.length; i++) out[i] = Math.min(255, Math.round(acc[i] * 255));
}
