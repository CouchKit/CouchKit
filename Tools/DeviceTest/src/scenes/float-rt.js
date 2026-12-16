// An HDR scene rendered into a HalfFloat render target (values well above 1.0), then tone-mapped to the screen
// by a fullscreen pass. Needs a colour-renderable half-float format (EXT_color_buffer_float / _half_float).
import { fullscreenPass } from './util.js';

export default {
  setup({ THREE, renderer, width, height, warn }) {
    const target = new THREE.WebGLRenderTarget(width, height, { type: THREE.HalfFloatType });
    const scene = new THREE.Scene();
    scene.background = new THREE.Color(0.02, 0.02, 0.03);
    const camera = new THREE.PerspectiveCamera(45, width / height, 0.1, 50);
    camera.position.set(0, 0, 9);
    const hdr = new THREE.ShaderMaterial({
      uniforms: { gain: { value: 1 } },
      vertexShader: 'varying vec2 vUv; void main() { vUv = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }',
      fragmentShader: `uniform float gain; varying vec2 vUv;
        void main() { float r = length(vUv - 0.5) * 2.0; gl_FragColor = vec4(vec3(1.0, 0.55, 0.2) * gain * max(0.0, 1.0 - r) * 2.0, 1.0); }`,
    });
    for (let i = 0; i < 5; i++) {
      const m = hdr.clone();
      m.uniforms.gain.value = 0.25 * 2 ** i;
      const orb = new THREE.Mesh(new THREE.PlaneGeometry(2.2, 2.2), m);
      orb.position.set((i - 2) * 2.4, 0, 0);
      scene.add(orb);
    }
    // ACES-style curve in the pass, so values above 1.0 survive only if the target really stored them.
    const pass = fullscreenPass(THREE, target.texture,
      'vec3 x = c.rgb; vec3 m = clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0); o = vec4(pow(m, vec3(1.0 / 2.2)), 1.0);');
    return {
      render() {
        renderer.setRenderTarget(target);
        renderer.render(scene, camera);
        const g = renderer.getContext();
        const status = g.checkFramebufferStatus(g.FRAMEBUFFER);
        if (status !== g.FRAMEBUFFER_COMPLETE) warn('half-float target incomplete: 0x' + status.toString(16));
        renderer.setRenderTarget(null);
        renderer.render(pass.scene, pass.camera);
      },
    };
  },
};
