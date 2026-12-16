// Shift-heavy fragment microbenchmark for A8 right-shift rewrite (#31): runs 64 variable right shifts
// (`>>` and `>>=`) per fragment across the framebuffer so any overhead from masking shift amounts shows up
// in frame timing on Apple TV HD (A8).
export default {
  setup({ gl, width, height }) {
    const vs = `#version 300 es
void main() {
  vec2 p = vec2(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0);
  gl_Position = vec4(p, 0.0, 1.0);
}`;
    const fs = `#version 300 es
precision highp float;
precision highp int;
uniform uint uSeed;
out vec4 o;
void main() {
  uint x = uint(gl_FragCoord.x) * 2654435761u ^ uint(gl_FragCoord.y) * 2246822519u ^ uSeed;
  uint acc = 0u;
  for (int i = 0; i < 32; i++) {
    uint s = (x + uint(i)) % 31u;
    uint bit = (x >> (31u - s)) & 1u;
    acc += bit;
    uint t = x ^ 0x9E3779B9u;
    t >>= s + 1u;
    x = (x * 1664525u + 1013904223u) ^ t;
  }
  o = vec4(float(acc) / 32.0, float((x >> 8) & 255u) / 255.0, float(x & 255u) / 255.0, 1.0);
}`;
    const program = gl.createProgram();
    for (const [type, src] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) {
      const s = gl.createShader(type);
      gl.shaderSource(s, src);
      gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s) || 'shader compile failed');
      gl.attachShader(program, s);
      gl.deleteShader(s);
    }
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(program) || 'program link failed');
    const vao = gl.createVertexArray();
    const uSeed = gl.getUniformLocation(program, 'uSeed');
    return {
      render(frame) {
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.viewport(0, 0, width, height);
        gl.disable(gl.BLEND);
        gl.disable(gl.DEPTH_TEST);
        gl.useProgram(program);
        gl.bindVertexArray(vao);
        gl.uniform1ui(uSeed, (frame * 747796405) >>> 0);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
      },
    };
  },
};
