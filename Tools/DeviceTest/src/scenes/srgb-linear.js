// Colour management: the same 8-bit ramp uploaded as an sRGB texture, as a linear texture, as material colours
// and as vertex colours. Each row should land where the reference puts it; a missing decode or a double encode
// shows as a brighter or darker row.
export default {
  setup({ THREE, renderer, width, height }) {
    renderer.setClearColor(0x000000, 1);
    renderer.outputColorSpace = THREE.SRGBColorSpace;
    const scene = new THREE.Scene();
    const camera = new THREE.OrthographicCamera(0, 16, 9, 0, -1, 1);
    const steps = 16;
    const ramp = new Uint8Array(steps * 4);
    for (let i = 0; i < steps; i++) ramp.set([i * 17, Math.round(255 * (i / 15) ** 2), 255 - i * 17, 255], i * 4);
    const rampTexture = (colorSpace) => {
      const t = new THREE.DataTexture(ramp, steps, 1);
      t.colorSpace = colorSpace;
      t.magFilter = t.minFilter = THREE.NearestFilter;
      t.needsUpdate = true;
      return t;
    };
    const band = (material, y, geometry = new THREE.PlaneGeometry(16, 1.8)) => {
      const mesh = new THREE.Mesh(geometry, material);
      mesh.position.set(8, y, 0);
      scene.add(mesh);
    };
    band(new THREE.MeshBasicMaterial({ map: rampTexture(THREE.SRGBColorSpace) }), 8);
    band(new THREE.MeshBasicMaterial({ map: rampTexture(THREE.NoColorSpace) }), 6);
    for (let i = 0; i < steps; i++) {
      const swatch = new THREE.Mesh(new THREE.PlaneGeometry(1, 1.8), new THREE.MeshBasicMaterial({ color: new THREE.Color().setRGB(i / 15, (i / 15) ** 2, 1 - i / 15, THREE.SRGBColorSpace) }));
      swatch.position.set(i + 0.5, 4, 0);
      scene.add(swatch);
    }
    const g = new THREE.PlaneGeometry(16, 1.8, 15, 1);
    const pos = g.attributes.position, colors = new Float32Array(pos.count * 3), c = new THREE.Color();
    for (let i = 0; i < pos.count; i++) {
      const t = (pos.getX(i) + 8) / 16;
      c.setRGB(t, t * t, 1 - t, THREE.SRGBColorSpace);
      colors.set([c.r, c.g, c.b], i * 3);
    }
    g.setAttribute('color', new THREE.BufferAttribute(colors, 3));
    band(new THREE.MeshBasicMaterial({ vertexColors: true }), 2, g);
    return { render: () => renderer.render(scene, camera) };
  },
};
