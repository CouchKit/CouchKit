// 240 InstancedMesh boxes with per-instance matrices and colours, Lambert-lit.
import { rng } from './util.js';

export default {
  setup({ THREE, renderer, width, height }) {
    renderer.setClearColor(0x101820, 1);
    const scene = new THREE.Scene();
    const camera = new THREE.PerspectiveCamera(50, width / height, 0.1, 100);
    camera.position.set(0, 6, 16);
    camera.lookAt(0, 0, 0);
    const cols = 20, rows = 12;
    const mesh = new THREE.InstancedMesh(new THREE.BoxGeometry(0.6, 0.6, 0.6), new THREE.MeshLambertMaterial(), cols * rows);
    const r = rng(7), m = new THREE.Matrix4(), q = new THREE.Quaternion(), e = new THREE.Euler(), c = new THREE.Color();
    for (let i = 0; i < cols * rows; i++) {
      const x = (i % cols) - (cols - 1) / 2, z = Math.floor(i / cols) - (rows - 1) / 2;
      q.setFromEuler(e.set(r() * Math.PI, r() * Math.PI, 0));
      const s = 0.6 + r() * 0.8;
      m.compose(new THREE.Vector3(x * 0.9, Math.sin(x * 0.7) * Math.cos(z * 0.9) * 1.2, z * 0.9), q, new THREE.Vector3(s, s, s));
      mesh.setMatrixAt(i, m);
      mesh.setColorAt(i, c.setHSL(i / (cols * rows), 0.7, 0.55));
    }
    scene.add(mesh);
    const sun = new THREE.DirectionalLight(0xffffff, 2.2);
    sun.position.set(4, 10, 6);
    scene.add(sun, new THREE.AmbientLight(0x8090a0, 0.7));
    return { render: () => renderer.render(scene, camera) };
  },
};
