// Integer shift conformance in GLSL ES 3.00 against CPU-computed results for every shift amount 0–31 and a
// spread of values: uint and int, scalar and vector, `>>`, `>>=` and `<<`, in fragment and vertex shaders,
// plus float-target bit-test forms that miscompiled on Apple TV HD (A8, #31) without CouchKit's shift-amount
// mask. Renders solid green when every check matches CPU expectations, or red cells for any mismatch.
const VALUES = [0xDEADBEEF, 0xFFFFFFFF, 0x80000000, 0x7FFFFFFF, 0x12345678, 0x00000001, 0x0000FFFF, 0xF0F0F0F0];
const SHIFTS = 32;

const shr = (v, s) => (v >>> s) >>> 0;
const sar = (v, s) => ((v | 0) >> s) >>> 0;
const shl = (v, s) => (v << s) >>> 0;

const fullScreenVS = '#version 300 es\nvoid main() { vec2 p = vec2(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0); gl_Position = vec4(p, 0.0, 1.0); }';
const varyingVS = '#version 300 es\nout float vx;\nvoid main() { vec2 p = vec2(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0); vx = p.x * 0.5 + 0.5; gl_Position = vec4(p, 0.0, 1.0); }';
const head = '#version 300 es\nprecision highp float;\nprecision highp int;\nuniform uint v;\n';

const INT_PASSES = [
  {
    name: 'fs',
    vs: fullScreenVS,
    fs: head + 'out uvec4 o;\nvoid main() { uint s = uint(gl_FragCoord.x); int si = int(s);\n' +
      '  o = uvec4(v >> s, v >> si, uint(int(v) >> si), v << s); }',
    channels: [['uint >> uint', shr], ['uint >> int', shr], ['int >> int', sar], ['uint << uint', shl]],
  },
  {
    name: 'fs-vec',
    vs: fullScreenVS,
    fs: head + 'out uvec4 o;\nvoid main() { uint s = uint(gl_FragCoord.x);\n' +
      '  uvec4 a = uvec4(v) >> uvec4(s); uvec4 b = uvec4(v) >> s; uint c = v; c >>= s; ivec4 d = ivec4(int(v)) >> ivec4(int(s));\n' +
      '  o = uvec4(a.y, b.z, c, uint(d.w)); }',
    channels: [['uvec4 >> uvec4', shr], ['uvec4 >> uint', shr], ['uint >>= uint', shr], ['ivec4 >> ivec4', sar]],
  },
  {
    name: 'fs-expr',
    vs: fullScreenVS,
    fs: head + 'out uvec4 o;\nvoid main() { uint s = uint(gl_FragCoord.x);\n' +
      '  o = uvec4((v >> (31u - s)) & 1u, v >> (31u - s), (v >> s) & 1u, uint(((v >> (31u - s)) & 1u) == 1u)); }',
    channels: [['(v >> (31-s)) & 1', (v, s) => shr(v, 31 - s) & 1], ['v >> (31-s)', (v, s) => shr(v, 31 - s)],
      ['(v >> s) & 1', (v, s) => shr(v, s) & 1], ['bit == 1', (v, s) => shr(v, 31 - s) & 1]],
  },
  {
    name: 'fs-varying',
    vs: varyingVS,
    fs: head + 'in float vx;\nout uvec4 o;\nvoid main() { uint s = uint(floor(vx * 32.0));\n' +
      '  o = uvec4(v >> s, (v >> (31u - s)) & 1u, v >> (31u - s), v << s); }',
    channels: [['v >> s', shr], ['(v >> (31-s)) & 1', (v, s) => shr(v, 31 - s) & 1], ['v >> (31-s)', (v, s) => shr(v, 31 - s)], ['v << s', shl]],
  },
  {
    name: 'vs',
    points: true,
    vs: head + 'uniform float row;\nuniform float rows;\nflat out uvec4 r;\nvoid main() { uint s = uint(gl_VertexID); int si = int(s);\n' +
      '  r = uvec4(v >> s, v >> si, uint(int(v) >> si), v << s);\n' +
      '  gl_Position = vec4((float(gl_VertexID) + 0.5) / 16.0 - 1.0, (row + 0.5) / rows * 2.0 - 1.0, 0.0, 1.0); gl_PointSize = 1.0; }',
    fs: '#version 300 es\nprecision highp int;\nflat in uvec4 r;\nout uvec4 o;\nvoid main() { o = r; }',
    channels: [['uint >> uint', shr], ['uint >> int', shr], ['int >> int', sar], ['uint << uint', shl]],
  },
];

// Float-output bit-test forms that trigger the A8 miscompilation when unmasked (every form must give bit 31 - s).
const BIT_FORMS = [
  ['uint >> uint', 'uint(floor(vx * 32.0))', 'uint x = (v >> (31u - s)) & 1u; o.r = x == 1u ? 1.0 : 0.0;'],
  ['uint >> int', 'uint(floor(vx * 32.0))', 'uint x = (v >> (31 - int(s))) & 1u; o.r = x == 1u ? 1.0 : 0.0;'],
  ['int >> int', 'uint(floor(vx * 32.0))', 'int x = (int(v) >> (31 - int(s))) & 1; o.r = x == 1 ? 1.0 : 0.0;'],
  ['uint >>=', 'uint(floor(vx * 32.0))', 'uint x = v; x >>= 31u - s; x &= 1u; o.r = x == 1u ? 1.0 : 0.0;'],
  ['uvec2 >> uvec2', 'uint(floor(vx * 32.0))', 'uvec2 x = (uvec2(v, ~v) >> uvec2(31u - s)) & 1u; o.r = x.x == 1u && x.y == 0u ? 1.0 : 0.0;'],
  ['ivec3 >> int', 'uint(floor(vx * 32.0))', 'ivec3 x = (ivec3(int(v)) >> (31 - int(s))) & 1; o.r = x.z == 1 ? 1.0 : 0.0;'],
  ['uniform s', 'sU', 'bool on = ((v >> (31u - s)) & 1u) != 0u; o.r = on ? 1.0 : 0.0;'],
  ['fragCoord s', 'uint(gl_FragCoord.x)', 'uint x = (v >> (31u - s)) & 1u; o.r = x > 0u ? 1.0 : 0.0;'],
];

function program(gl, vs, fs) {
  const p = gl.createProgram();
  for (const [type, src] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) {
    const s = gl.createShader(type);
    gl.shaderSource(s, src);
    if (gl.getShaderSource(s) !== src) throw new Error('getShaderSource modified original shader text');
    gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error('shader: ' + gl.getShaderInfoLog(s));
    gl.attachShader(p, s);
    gl.deleteShader(s);
  }
  gl.linkProgram(p);
  if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error('link: ' + gl.getProgramInfoLog(p));
  return p;
}

const hex = (n) => '0x' + (n >>> 0).toString(16).toUpperCase().padStart(8, '0');

function runIntPasses(gl, failures, rowOffset) {
  const rows = INT_PASSES.length * VALUES.length;
  const tex = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D, tex);
  gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA32UI, SHIFTS, rows);
  const fb = gl.createFramebuffer();
  gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
  gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
  INT_PASSES.forEach((pass, pi) => {
    const p = program(gl, pass.vs, pass.fs);
    gl.useProgram(p);
    VALUES.forEach((value, vi) => {
      const row = pi * VALUES.length + vi;
      gl.uniform1ui(gl.getUniformLocation(p, 'v'), value);
      if (pass.points) {
        gl.viewport(0, 0, SHIFTS, rows);
        gl.uniform1f(gl.getUniformLocation(p, 'row'), row);
        gl.uniform1f(gl.getUniformLocation(p, 'rows'), rows);
        gl.drawArrays(gl.POINTS, 0, SHIFTS);
      } else {
        gl.viewport(0, row, SHIFTS, 1);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
      }
    });
    gl.deleteProgram(p);
  });
  const out = new Uint32Array(SHIFTS * rows * 4);
  gl.readPixels(0, 0, SHIFTS, rows, gl.RGBA_INTEGER, gl.UNSIGNED_INT, out);
  gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  gl.deleteFramebuffer(fb);
  gl.deleteTexture(tex);
  INT_PASSES.forEach((pass, pi) => VALUES.forEach((value, vi) => pass.channels.forEach(([channel, f], ci) => {
    const row = pi * VALUES.length + vi, wrong = [];
    for (let s = 0; s < SHIFTS; s++) {
      const got = out[(row * SHIFTS + s) * 4 + ci], want = f(value, s);
      if (got !== want) wrong.push({ s, got, want });
    }
    if (wrong.length) failures.push({ pass: pass.name, channel, ci, row: rowOffset + row, value, wrong });
  })));
  return rowOffset + rows;
}

function runBitForms(gl, failures, rowOffset) {
  const tex = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D, tex);
  gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA8, SHIFTS, VALUES.length);
  const fb = gl.createFramebuffer();
  gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
  gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
  BIT_FORMS.forEach(([name, sExpr, body], fi) => {
    const fs = head + 'uniform uint sU;\nin float vx;\nout vec4 o;\n' +
      'void main() { uint s = ' + sExpr + '; o = vec4(0.0, 0.0, 0.0, 1.0); ' + body + ' }';
    const p = program(gl, varyingVS, fs);
    gl.useProgram(p);
    const uniformS = sExpr === 'sU';
    VALUES.forEach((value, row) => {
      gl.uniform1ui(gl.getUniformLocation(p, 'v'), value);
      if (uniformS) {
        for (let s = 0; s < SHIFTS; s++) {
          gl.uniform1ui(gl.getUniformLocation(p, 'sU'), s);
          gl.viewport(s, row, 1, 1);
          gl.drawArrays(gl.TRIANGLES, 0, 3);
        }
      } else {
        gl.viewport(0, row, SHIFTS, 1);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
      }
    });
    const out = new Uint8Array(SHIFTS * VALUES.length * 4);
    gl.readPixels(0, 0, SHIFTS, VALUES.length, gl.RGBA, gl.UNSIGNED_BYTE, out);
    gl.deleteProgram(p);
    VALUES.forEach((value, vi) => {
      const wrong = [];
      for (let s = 0; s < SHIFTS; s++) {
        const want = (shr(value, 31 - s) & 1) * 255;
        const got = out[(vi * SHIFTS + s) * 4];
        if (Math.abs(got - want) > 1) wrong.push({ s, got, want });
      }
      if (wrong.length) {
        failures.push({ pass: 'bit', channel: name, ci: fi % 4, row: rowOffset + Math.floor(fi / 4) * VALUES.length + vi, value, wrong });
      }
    });
  });
  gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  gl.deleteFramebuffer(fb);
  gl.deleteTexture(tex);
  return rowOffset + Math.ceil(BIT_FORMS.length / 4) * VALUES.length;
}

// Verifies `#line` keeps compile-error line numbers aligned with the user's original source after rewriting.
function checkLineNumbers(gl, warn) {
  const bad = [
    '#version 300 es',
    'precision highp float; precision highp int;',
    'uniform uint v; uniform uint s;',
    'out vec4 o;',
    'void main() { uint x = v >> s;',
    '  o = vec4(missingThing);',
    '}',
  ].join('\n');
  const sh = gl.createShader(gl.FRAGMENT_SHADER);
  gl.shaderSource(sh, bad);
  gl.compileShader(sh);
  const ok = gl.getShaderParameter(sh, gl.COMPILE_STATUS);
  const log = gl.getShaderInfoLog(sh) || '';
  const same = gl.getShaderSource(sh) === bad;
  gl.deleteShader(sh);
  if (ok || !same || !(log.includes(':6:') || log.includes(': 6'))) {
    warn(`line-check mismatch: ok=${ok} same=${same} log=${log.trim().slice(0, 160)}`);
    return false;
  }
  return true;
}

export default {
  setup({ renderer, gl, width, height, warn }) {
    gl.disable(gl.BLEND); gl.disable(gl.DEPTH_TEST); gl.disable(gl.SCISSOR_TEST); gl.disable(gl.CULL_FACE);
    const vao = gl.createVertexArray();
    gl.bindVertexArray(vao);

    const failures = [];
    let totalRows = runIntPasses(gl, failures, 0);
    totalRows = runBitForms(gl, failures, totalRows);
    const lineOk = checkLineNumbers(gl, warn);
    for (const f of failures) {
      warn(`${f.pass} ${f.channel} v=${hex(f.value)}: ${f.wrong.length} wrong (${f.wrong.slice(0, 4).map((w) => `s=${w.s}:${hex(w.got)}!=${hex(w.want)}`).join(' ')})`);
    }
    gl.deleteVertexArray(vao);
    renderer.resetState();

    const cols = SHIFTS * 4;
    const cw = Math.max(1, Math.floor(width / cols)), ch = Math.max(1, Math.floor(height / totalRows));
    return {
      render() {
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.viewport(0, 0, width, height);
        gl.disable(gl.SCISSOR_TEST);
        gl.clearColor(lineOk ? 0.1 : 0.85, lineOk ? 0.55 : 0.1, lineOk ? 0.25 : 0.1, 1);
        gl.clear(gl.COLOR_BUFFER_BIT);
        if (failures.length) {
          gl.enable(gl.SCISSOR_TEST);
          gl.clearColor(0.85, 0.1, 0.1, 1);
          for (const f of failures) for (const w of f.wrong) {
            gl.scissor((f.ci * SHIFTS + w.s) * cw, f.row * ch, cw, ch);
            gl.clear(gl.COLOR_BUFFER_BIT);
          }
          gl.disable(gl.SCISSOR_TEST);
        }
        renderer.resetState();
      },
    };
  },
};
