// Layered render targets and copies. Each frame draws a spinning shape into every layer of a WebGLArrayRenderTarget
// (framebufferTextureLayer), copies the layers into a WebGL3DRenderTarget (copyTextureToTexture: copyTexSubImage3D),
// copies frame 0's layer 0 into a FramebufferTexture (copyFramebufferToTexture: copyTexSubImage2D), and clears an unsigned
// integer target (clearBufferuiv). The screen shows array layers on the top row, 3D slices in the middle and the
// two 2D copies at the bottom.
const LAYERS = 4;
const SIZE = 128;

export default {
  setup({ THREE, renderer }) {
    const array = new THREE.WebGLArrayRenderTarget(SIZE, SIZE, LAYERS);
    const volume = new THREE.WebGL3DRenderTarget(SIZE, SIZE, LAYERS);
    const copied = new THREE.FramebufferTexture(SIZE, SIZE);
    const uint = new THREE.WebGLRenderTarget(4, 4, { type: THREE.UnsignedIntType, format: THREE.RGBAIntegerFormat, internalFormat: 'RGBA32UI' });
    // Integer textures are incomplete with linear filtering.
    for (const t of [array.texture, volume.texture, uint.texture]) t.minFilter = t.magFilter = THREE.NearestFilter;
    renderer.initRenderTarget(volume);

    const layerScene = new THREE.Scene();
    const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, -1, 1);
    const shape = new THREE.Mesh(new THREE.CircleGeometry(0.7, 3), new THREE.MeshBasicMaterial());
    const dot = new THREE.Mesh(new THREE.CircleGeometry(0.15, 24), new THREE.MeshBasicMaterial({ color: 0xffffff }));
    layerScene.add(shape, dot);
    const backgrounds = [0x1b2a49, 0x3a1c32, 0x16382b, 0x3b3016].map((c) => new THREE.Color(c));
    const shapes = [0xff5a36, 0x36c5ff, 0xb6ff36, 0xd336ff].map((c) => new THREE.Color(c));

    const show = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), new THREE.RawShaderMaterial({
      glslVersion: THREE.GLSL3,
      uniforms: { arr: { value: array.texture }, vol: { value: volume.texture }, copied: { value: copied }, ui: { value: uint.texture } },
      vertexShader: 'in vec3 position; out vec2 uv; void main() { uv = position.xy * 0.5 + 0.5; gl_Position = vec4(position.xy, 0.0, 1.0); }',
      fragmentShader: `precision highp float; precision highp sampler2DArray; precision highp sampler3D; precision highp usampler2D;
        uniform sampler2DArray arr; uniform sampler3D vol; uniform sampler2D copied; uniform usampler2D ui;
        in vec2 uv; out vec4 o;
        void main() {
          vec2 cell = vec2(uv.x * 4.0, (1.0 - uv.y) * 3.0);
          vec2 local = vec2(fract(cell.x), 1.0 - fract(cell.y));
          int col = int(cell.x), row = int(cell.y);
          if (row == 0) o = texture(arr, vec3(local, float(col)));
          else if (row == 1) o = texture(vol, vec3(local, (float(col) + 0.5) / 4.0));
          else if (col == 0) o = texture(copied, local);
          else if (col == 1) o = vec4(texture(ui, local)) * vec4(0.25, 0.5, 0.75, 1.0);
          else o = vec4(0.05, 0.05, 0.06, 1.0);
        }`,
      depthTest: false,
      depthWrite: false,
    }));
    show.frustumCulled = false;
    const showScene = new THREE.Scene();
    showScene.add(show);
    const showCamera = new THREE.Camera();

    return {
      render(frame) {
        for (let layer = 0; layer < LAYERS; layer++) {
          layerScene.background = backgrounds[layer];
          shape.material.color = shapes[layer];
          shape.rotation.z = frame * 0.04 + layer * 0.6;
          dot.position.set(Math.cos(frame * 0.07 + layer) * 0.6, Math.sin(frame * 0.07 + layer) * 0.6, 0);
          renderer.setRenderTarget(array, layer);
          renderer.render(layerScene, camera);
          // Only once: Chrome's reference keeps the first copy into a FramebufferTexture and drops later ones
          // (CouchGLThreeTests checks that a second copy lands on tvOS).
          if (layer === 0 && frame === 0) renderer.copyFramebufferToTexture(copied);
        }
        renderer.copyTextureToTexture(array.texture, volume.texture);
        renderer.setRenderTarget(uint);
        renderer.setClearColor(new THREE.Color(1, 0, 1), 1);
        renderer.clear(true, false, false);
        renderer.setClearColor(0x000000, 1);
        renderer.setRenderTarget(null);
        renderer.render(showScene, showCamera);
      },
    };
  },
};
