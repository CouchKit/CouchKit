// Compressed textures: renders four Three.js CompressedTexture quads (two ETC2 RGB8 4x4 blocks on the top row,
// two ASTC 4x4 LDR void-extent blocks on the bottom row).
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

export default {
  setup({ THREE, renderer }) {
    const scene = new THREE.Scene();
    scene.background = new THREE.Color(0x101218);
    const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);

    const hasEtc = renderer.extensions.has('WEBGL_compressed_texture_etc');
    const hasAstc = renderer.extensions.has('WEBGL_compressed_texture_astc');

    const makeFallback = (rgba) => {
      const tex = new THREE.DataTexture(new Uint8Array(rgba), 1, 1, THREE.RGBAFormat);
      tex.minFilter = tex.magFilter = THREE.NearestFilter;
      tex.generateMipmaps = false;
      tex.needsUpdate = true;
      return tex;
    };

    const makeTex = (supported, data, format, fallbackRGBA) => {
      if (!supported) return makeFallback(fallbackRGBA);
      const tex = new THREE.CompressedTexture([{ data, width: 4, height: 4 }], 4, 4, format);
      tex.minFilter = tex.magFilter = THREE.NearestFilter;
      tex.generateMipmaps = false;
      tex.needsUpdate = true;
      return tex;
    };

    const specs = [
      [-0.5, 0.5, makeTex(hasEtc, ETC2_RED, THREE.RGB_ETC2_Format, [255, 2, 2, 255])],
      [0.5, 0.5, makeTex(hasEtc, ETC2_GREEN, THREE.RGB_ETC2_Format, [2, 255, 2, 255])],
      [-0.5, -0.5, makeTex(hasAstc, astcSolid(255, 0, 255, 255), THREE.RGBA_ASTC_4x4_Format, [255, 0, 255, 255])],
      [0.5, -0.5, makeTex(hasAstc, astcSolid(0, 255, 128, 255), THREE.RGBA_ASTC_4x4_Format, [0, 255, 128, 255])],
    ];

    for (const [x, y, map] of specs) {
      const mesh = new THREE.Mesh(new THREE.PlaneGeometry(0.85, 0.85), new THREE.MeshBasicMaterial({ map }));
      mesh.position.set(x, y, 0);
      scene.add(mesh);
    }

    return {
      render() {
        renderer.render(scene, camera);
      },
    };
  },
};
