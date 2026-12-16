// A 4× multisampled render target (renderbufferStorageMultisample + blitFramebuffer resolve), shown through a
// fullscreen pass. Thin spokes make the edge coverage visible.
import { fullscreenPass } from './util.js';

export default {
  setup({ THREE, renderer, width, height }) {
    const target = new THREE.WebGLRenderTarget(width, height, { samples: 4 });
    const scene = new THREE.Scene();
    scene.background = new THREE.Color(0x0d1117);
    const camera = new THREE.OrthographicCamera(-width / height, width / height, 1, -1, -1, 1);
    const spokes = 48;
    for (let i = 0; i < spokes; i++) {
      const spoke = new THREE.Mesh(new THREE.PlaneGeometry(1.8, 0.006 + (i % 4) * 0.004), new THREE.MeshBasicMaterial({ color: new THREE.Color().setHSL(i / spokes, 0.8, 0.6) }));
      spoke.rotation.z = (i / spokes) * Math.PI;
      scene.add(spoke);
    }
    const ring = new THREE.Mesh(new THREE.RingGeometry(0.55, 0.57, 96), new THREE.MeshBasicMaterial({ color: 0xffffff }));
    const tri = new THREE.Mesh(new THREE.CircleGeometry(0.3, 3), new THREE.MeshBasicMaterial({ color: 0xff3366 }));
    tri.position.set(1.25, 0.5, 0);
    tri.rotation.z = 0.1;
    scene.add(ring, tri);
    const pass = fullscreenPass(THREE, target.texture);
    return {
      render() {
        renderer.setRenderTarget(target);
        renderer.render(scene, camera);
        renderer.setRenderTarget(null);
        renderer.render(pass.scene, pass.camera);
      },
    };
  },
};
