// A directional light casting PCF shadows from a few shapes onto a floor.
export default {
  setup({ THREE, renderer, width, height }) {
    renderer.setClearColor(0x1a1d24, 1);
    renderer.shadowMap.enabled = true;
    renderer.shadowMap.type = THREE.PCFShadowMap;
    const scene = new THREE.Scene();
    const camera = new THREE.PerspectiveCamera(45, width / height, 0.1, 100);
    camera.position.set(5, 4.5, 7);
    camera.lookAt(0, 0.5, 0);
    const floor = new THREE.Mesh(new THREE.PlaneGeometry(30, 30), new THREE.MeshStandardMaterial({ color: 0xb8b2a6, roughness: 0.9 }));
    floor.rotation.x = -Math.PI / 2;
    floor.receiveShadow = true;
    scene.add(floor);
    const shapes = [
      [new THREE.BoxGeometry(1.5, 1.5, 1.5), 0xd2553a, [-2.2, 0.75, 0]],
      [new THREE.SphereGeometry(1, 32, 16), 0x3a8fd2, [1, 1, -1.5]],
      [new THREE.TorusKnotGeometry(0.7, 0.25, 96, 12), 0x6fbf4a, [1.6, 1.4, 1.6]],
      [new THREE.CylinderGeometry(0.4, 0.4, 3, 24), 0xe0b040, [-0.5, 1.5, 2.4]],
    ];
    for (const [geometry, color, [x, y, z]] of shapes) {
      const mesh = new THREE.Mesh(geometry, new THREE.MeshStandardMaterial({ color, roughness: 0.5 }));
      mesh.position.set(x, y, z);
      mesh.rotation.set(0.3, 0.6, 0);
      mesh.castShadow = mesh.receiveShadow = true;
      scene.add(mesh);
    }
    const sun = new THREE.DirectionalLight(0xfff4e0, 3);
    sun.position.set(-5, 9, 4);
    sun.castShadow = true;
    sun.shadow.mapSize.set(1024, 1024);
    Object.assign(sun.shadow.camera, { left: -6, right: 6, top: 6, bottom: -6, near: 1, far: 25 });
    sun.shadow.bias = -0.0008;
    scene.add(sun, new THREE.HemisphereLight(0xa0b8ff, 0x403020, 0.8));
    return { render: () => renderer.render(scene, camera) };
  },
};
