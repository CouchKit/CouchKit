// ShaderMaterial paths that set GL state Three's built-in materials don't:
// - top row: geometry without `uv` or `color`, so its colour comes from the material's default attribute values
//   (vertexAttrib2fv / vertexAttrib3fv);
// - middle row: the 32 bits of a `uint` uniform (uniform1ui), lit bars for set bits, then uvec2 / uvec3 / uvec4
//   (uniform2uiv / 3uiv / 4uiv);
// - bottom row: a `uint[8]` palette of packed 0xRRGGBB colours (uniform1uiv with every element).
export default {
  setup({ THREE, renderer, width, height }) {
    renderer.setClearColor(0x101010, 1);
    const scene = new THREE.Scene();
    const camera = new THREE.OrthographicCamera(0, 16, 9, 0, -1, 1);
    const quad = (x, y, w, h, material) => {
      const g = new THREE.BufferGeometry();
      g.setAttribute('position', new THREE.Float32BufferAttribute([0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 0, 0, 1, 1, 0, 0, 1, 0], 3));
      const mesh = new THREE.Mesh(g, material);
      mesh.position.set(x, y, 0);
      mesh.scale.set(w, h, 1);
      scene.add(mesh);
    };
    const glsl3 = (vertexShader, fragmentShader, uniforms = {}) =>
      new THREE.ShaderMaterial({ glslVersion: THREE.GLSL3, vertexColors: true, vertexShader, fragmentShader, uniforms });
    const project = 'gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);';
    // The uniform rows read neither `uv` nor `color`, so Three leaves the attribute constants to the top row.
    const uniformQuad = (x, w, body, uniforms) => quad(x, 3.4, w, 2.2, glsl3('out vec2 vPos;\nvoid main() { vPos = position.xy; ' + project + ' }',
      'in vec2 vPos;\nlayout(location = 0) out vec4 fragColor;\n' + body, uniforms));

    // One material only: the values are context state, and Three sets them when it builds a mesh's vertex array,
    // so after the first frame several such materials would all show whichever set them last (in browsers too).
    const defaults = glsl3('out vec2 vUv;\nout vec3 vColor;\nvoid main() { vUv = uv; vColor = color; ' + project + ' }',
      'in vec2 vUv;\nin vec3 vColor;\nlayout(location = 0) out vec4 fragColor;\n' +
      'void main() { fragColor = vec4(vColor * 0.6 + vec3(vUv, 0.0) * 0.4, 1.0); }');
    defaults.defaultAttributeValues = { color: [0.9, 0.35, 0.6], uv: [0.25, 0.8], uv1: [0, 0] };
    quad(0.5, 6.2, 15, 2.2, defaults);

    uniformQuad(0.5, 8,
      // A left shift: the Apple TV HD (A8) GPU gets a uint right shift by a non-constant amount wrong.
      'uniform uint bits;\nvoid main() { uint b = uint(floor(vPos.x * 32.0)); bool on = ((bits << b) & 0x80000000u) != 0u;\n' +
      '  fragColor = on ? vec4(1.0, 0.85, 0.3, 1.0) : vec4(0.15, 0.15, 0.2, 1.0); }',
      { bits: { value: 0xDEADBEEF } });
    uniformQuad(9, 2, 'uniform uvec2 v;\nvoid main() { fragColor = vec4(vec2(v) / 255.0, 0.5, 1.0); }', { v: { value: [200, 60] } });
    uniformQuad(11.3, 2, 'uniform uvec3 v;\nvoid main() { fragColor = vec4(vec3(v) / 255.0, 1.0); }', { v: { value: [40, 180, 220] } });
    uniformQuad(13.6, 2, 'uniform uvec4 v;\nvoid main() { fragColor = vec4(vec3(v.xyz) / 255.0 * (float(v.w) / 255.0), 1.0); }',
      { v: { value: [250, 120, 30, 200] } });

    const palette = [0xe63946, 0xf1a208, 0x2a9d8f, 0x264653, 0x8338ec, 0xff006e, 0x3a86ff, 0xfefae0];
    const paletteQuad = glsl3('out vec2 vPos;\nvoid main() { vPos = position.xy; ' + project + ' }',
      'in vec2 vPos;\nlayout(location = 0) out vec4 fragColor;\nuniform uint palette[8];\n' +
      'void main() { uint c = palette[min(uint(floor(vPos.x * 8.0)), 7u)];\n' +
      '  fragColor = vec4(float((c >> 16) & 255u), float((c >> 8) & 255u), float(c & 255u), 255.0) / 255.0; }',
      { palette: { value: palette } });
    quad(0.5, 0.6, 15, 2.2, paletteQuad);

    return { render: () => renderer.render(scene, camera) };
  },
};
