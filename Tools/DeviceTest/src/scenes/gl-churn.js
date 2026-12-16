// Memory soak: every frame creates, uses and deletes raw GL objects (texture with upload, buffer with data,
// framebuffer + renderbuffer, shader + program link) and every 30th frame a Three.js geometry, material and
// render target that are rendered once and disposed. A leak in any create/delete path shows as a rising footprint.
export default {
  setup({ THREE, renderer, gl, width, height }) {
    renderer.setClearColor(0x101418, 1);
    const scene = new THREE.Scene();
    const camera = new THREE.PerspectiveCamera(50, width / height, 0.1, 50);
    camera.position.set(0, 0, 5);
    scene.add(new THREE.AmbientLight(0xffffff, 1), new THREE.DirectionalLight(0xffffff, 2));
    const texels = new Uint8Array(64 * 64 * 4).fill(127);
    const verts = new Float32Array(3 * 1024);
    const vs = '#version 300 es\nin vec4 p; void main() { gl_Position = p; }';
    const fs = '#version 300 es\nprecision mediump float; out vec4 o; void main() { o = vec4(1.0); }';
    let mesh = null, target = null;
    return {
      render(frame) {
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 64, 64, 0, gl.RGBA, gl.UNSIGNED_BYTE, texels);
        const buf = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, buf);
        gl.bufferData(gl.ARRAY_BUFFER, verts, gl.STATIC_DRAW);
        const rb = gl.createRenderbuffer();
        gl.bindRenderbuffer(gl.RENDERBUFFER, rb);
        gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT16, 64, 64);
        const fb = gl.createFramebuffer();
        gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
        gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, rb);
        gl.checkFramebufferStatus(gl.FRAMEBUFFER);
        const program = gl.createProgram();
        const shaders = [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]].map(([type, src]) => {
          const s = gl.createShader(type);
          gl.shaderSource(s, src);
          gl.compileShader(s);
          gl.attachShader(program, s);
          return s;
        });
        gl.linkProgram(program);
        gl.getProgramParameter(program, gl.LINK_STATUS);
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.bindTexture(gl.TEXTURE_2D, null);
        gl.bindBuffer(gl.ARRAY_BUFFER, null);
        gl.bindRenderbuffer(gl.RENDERBUFFER, null);
        for (const s of shaders) { gl.detachShader(program, s); gl.deleteShader(s); }
        gl.deleteProgram(program);
        gl.deleteFramebuffer(fb);
        gl.deleteRenderbuffer(rb);
        gl.deleteBuffer(buf);
        gl.deleteTexture(tex);
        renderer.resetState();

        if (frame % 30 === 0) {
          if (mesh) { scene.remove(mesh); mesh.geometry.dispose(); mesh.material.dispose(); }
          if (target) target.dispose();
          mesh = new THREE.Mesh(new THREE.TorusKnotGeometry(1, 0.3, 64, 8), new THREE.MeshStandardMaterial({ color: (frame * 2654435761) & 0xffffff }));
          scene.add(mesh);
          target = new THREE.WebGLRenderTarget(256, 256);
          renderer.setRenderTarget(target);
          renderer.render(scene, camera);
          renderer.setRenderTarget(null);
        }
        renderer.render(scene, camera);
      },
    };
  },
};
