// Plain JS Array perf bench: exercises uniform*v (float, int, matrix) and vertexAttrib4fv with plain JS arrays
// rather than typed arrays, to catch regressions in WebIDL sequence conversion under jitless JSC.
export default {
  setup({ gl, width, height }) {
    const vs = `#version 300 es
layout(location = 0) in vec2 aPos;
layout(location = 1) in vec4 aTint;
uniform mat4 uProj;
uniform vec3 uOffset;
out vec4 vTint;
void main() {
  vTint = aTint;
  gl_Position = uProj * vec4(aPos + uOffset.xy, uOffset.z, 1.0);
}`;
    const fs = `#version 300 es
precision mediump float;
in vec4 vTint;
uniform vec4 uColor;
uniform ivec4 uTag;
out vec4 o;
void main() {
  float k = float((uTag.x + uTag.y + uTag.z + uTag.w) & 255) / 255.0;
  o = vec4((vTint.rgb * uColor.rgb) * (0.5 + 0.5 * k), 1.0);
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
    gl.bindVertexArray(vao);
    const vbo = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, vbo);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([0, 0, 0.14, 0, 0.14, 0.14, 0, 0, 0.14, 0.14, 0, 0.14]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    gl.disableVertexAttribArray(1);

    const uProj = gl.getUniformLocation(program, 'uProj');
    const uOffset = gl.getUniformLocation(program, 'uOffset');
    const uColor = gl.getUniformLocation(program, 'uColor');
    const uTag = gl.getUniformLocation(program, 'uTag');
    const proj = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1];
    const offsets = [], colors = [], tags = [], tints = [];
    const cols = 10, rows = 10;
    for (let i = 0; i < cols * rows; i++) {
      const c = i % cols, r = Math.floor(i / cols);
      offsets.push([-0.92 + c * 0.19, -0.92 + r * 0.19, 0]);
      colors.push([(c + 1) / cols, (r + 1) / rows, 0.6, 1.0]);
      tags.push([c * 17, r * 23, (c + r) * 11, 7]);
      tints.push([0.9, 0.85, 0.8, 1.0]);
    }
    gl.viewport(0, 0, width, height);
    return {
      render(frame) {
        gl.useProgram(program);
        gl.bindVertexArray(vao);
        gl.clearColor(0.08, 0.1, 0.12, 1);
        gl.clear(gl.COLOR_BUFFER_BIT);
        const phase = frame & 31;
        for (let i = 0; i < offsets.length; i++) {
          gl.uniformMatrix4fv(uProj, false, proj);
          gl.uniform3fv(uOffset, offsets[i]);
          gl.uniform4fv(uColor, colors[i]);
          gl.uniform4iv(uTag, tags[(i + phase) % tags.length]);
          gl.vertexAttrib4fv(1, tints[i]);
          gl.drawArrays(gl.TRIANGLES, 0, 6);
        }
      },
    };
  },
};
