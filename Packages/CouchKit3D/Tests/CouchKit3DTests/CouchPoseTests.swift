import XCTest
import JavaScriptCore
@testable import CouchKit3D

/// The native pose kernels against the reference JS loops they replace (hierarchical node compose loop
/// and affine skin palette), compared bit for bit on random rigs.
final class CouchPoseTests: XCTestCase {
    private func makeContext() -> (JSContext, [String]) {
        let ctx = JSContext()!
        var errors: [String] = []
        ctx.exceptionHandler = { _, exc in errors.append(exc?.toString() ?? "?") }
        CouchPose.install(into: ctx)
        return (ctx, errors)
    }

    private static let referenceScript = """
    // Reference glTF node-hierarchy compose loop, verbatim apart from declarations.
    function jsCompose(U, ord, pw, count, W) {
      var a0 = 0, a1 = 0, a2 = 0, a4 = 0, a5 = 0, a6 = 0, a8 = 0, a9 = 0, a10 = 0, a12 = 0, a13 = 0, a14 = 0, last = -1;
      for (var k = 0; k < count; k++) {
        var i = ord[k], o = i * 10, qx = U[o + 3], qy = U[o + 4], qz = U[o + 5], qw = U[o + 6], sx = U[o + 7], sy = U[o + 8], sz = U[o + 9];
        var x2 = qx + qx, y2 = qy + qy, z2 = qz + qz, xx = qx * x2, xy = qx * y2, xz = qx * z2, yy = qy * y2, yz = qy * z2, zz = qz * z2, wx = qw * x2, wy = qw * y2, wz = qw * z2;
        var b0 = (1 - (yy + zz)) * sx, b1 = (xy + wz) * sx, b2 = (xz - wy) * sx;
        var b4 = (xy - wz) * sy, b5 = (1 - (xx + zz)) * sy, b6 = (yz + wx) * sy;
        var b8 = (xz + wy) * sz, b9 = (yz - wx) * sz, b10 = (1 - (xx + yy)) * sz, b12 = U[o], b13 = U[o + 1], b14 = U[o + 2];
        var p = pw[k];
        if (p !== last) {
          a0 = W[p]; a1 = W[p + 1]; a2 = W[p + 2]; a4 = W[p + 4]; a5 = W[p + 5]; a6 = W[p + 6]; a8 = W[p + 8]; a9 = W[p + 9]; a10 = W[p + 10]; a12 = W[p + 12]; a13 = W[p + 13]; a14 = W[p + 14];
        }
        var q = i * 16;
        var w0 = b0 * a0 + b1 * a4 + b2 * a8, w1 = b0 * a1 + b1 * a5 + b2 * a9, w2 = b0 * a2 + b1 * a6 + b2 * a10;
        var w4 = b4 * a0 + b5 * a4 + b6 * a8, w5 = b4 * a1 + b5 * a5 + b6 * a9, w6 = b4 * a2 + b5 * a6 + b6 * a10;
        var w8 = b8 * a0 + b9 * a4 + b10 * a8, w9 = b8 * a1 + b9 * a5 + b10 * a9, w10 = b8 * a2 + b9 * a6 + b10 * a10;
        var w12 = b12 * a0 + b13 * a4 + b14 * a8 + a12, w13 = b12 * a1 + b13 * a5 + b14 * a9 + a13, w14 = b12 * a2 + b13 * a6 + b14 * a10 + a14;
        W[q] = w0; W[q + 1] = w1; W[q + 2] = w2; W[q + 4] = w4; W[q + 5] = w5; W[q + 6] = w6; W[q + 8] = w8; W[q + 9] = w9; W[q + 10] = w10; W[q + 12] = w12; W[q + 13] = w13; W[q + 14] = w14;
        a0 = w0; a1 = w1; a2 = w2; a4 = w4; a5 = w5; a6 = w6; a8 = w8; a9 = w9; a10 = w10; a12 = w12; a13 = w13; a14 = w14; last = q;
      }
    }
    function jsPalette(W, nodes, ib, bd) {
      for (var i = 0; i < nodes.length; i++) {
        var a = W.subarray(nodes[i] * 16, nodes[i] * 16 + 16), q = i * 16, o = i * 12;
        var a0 = a[0], a1 = a[1], a2 = a[2], a4 = a[4], a5 = a[5], a6 = a[6], a8 = a[8], a9 = a[9], a10 = a[10], a12 = a[12], a13 = a[13], a14 = a[14];
        var b0 = ib[q], b1 = ib[q + 1], b2 = ib[q + 2], b4 = ib[q + 4], b5 = ib[q + 5], b6 = ib[q + 6], b8 = ib[q + 8], b9 = ib[q + 9], b10 = ib[q + 10], b12 = ib[q + 12], b13 = ib[q + 13], b14 = ib[q + 14];
        bd[o] = b0 * a0 + b1 * a4 + b2 * a8; bd[o + 1] = b4 * a0 + b5 * a4 + b6 * a8; bd[o + 2] = b8 * a0 + b9 * a4 + b10 * a8; bd[o + 3] = b12 * a0 + b13 * a4 + b14 * a8 + a12;
        bd[o + 4] = b0 * a1 + b1 * a5 + b2 * a9; bd[o + 5] = b4 * a1 + b5 * a5 + b6 * a9; bd[o + 6] = b8 * a1 + b9 * a5 + b10 * a9; bd[o + 7] = b12 * a1 + b13 * a5 + b14 * a9 + a13;
        bd[o + 8] = b0 * a2 + b1 * a6 + b2 * a10; bd[o + 9] = b4 * a2 + b5 * a6 + b6 * a10; bd[o + 10] = b8 * a2 + b9 * a6 + b10 * a10; bd[o + 11] = b12 * a2 + b13 * a6 + b14 * a10 + a14;
      }
    }
    var seed = 12345;
    function rnd() { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed / 0x7fffffff; }
    function firstDiff(a, b) {
      var x = new Uint8Array(a.buffer, a.byteOffset, a.byteLength), y = new Uint8Array(b.buffer, b.byteOffset, b.byteLength);
      if (x.length !== y.length) return 0;
      for (var i = 0; i < x.length; i++) if (x[i] !== y[i]) return i;
      return -1;
    }
    // A random rig: parents precede children, roots point at the root slot n * 16, quaternions are
    // not normalized, scales and translations span magnitudes.
    function rig(n) {
      var parents = [], ord = [], pw = new Int32Array(n);
      for (var i = 0; i < n; i++) { parents.push(i === 0 || rnd() < 0.1 ? -1 : Math.floor(rnd() * i)); ord.push(i); }
      for (var k = 0; k < n; k++) pw[k] = (parents[k] >= 0 ? parents[k] : n) * 16;
      var U = new Float32Array(n * 10);
      for (var j = 0; j < U.length; j++) U[j] = (rnd() * 2 - 1) * (j % 10 < 3 ? 40 : j % 10 < 7 ? 1.3 : 2.5);
      var W = new Float32Array((n + 1) * 16);
      for (var r = 0; r < 16; r++) W[n * 16 + r] = rnd() * 4 - 2;
      for (var i2 = 0; i2 <= n; i2++) W[i2 * 16 + 15] = 1;
      return { n: n, U: U, ord: new Int32Array(ord), pw: pw, W: W };
    }
    """

    func testComposeAndPaletteMatchJSBitForBit() throws {
        let (ctx, _) = makeContext()
        ctx.evaluateScript(Self.referenceScript)
        let result = ctx.evaluateScript("""
        (function () {
          var out = [];
          var types = [Float32Array, Float64Array];
          for (var t = 0; t < 400; t++) {
            var UT = types[t & 1], WT = types[(t >> 1) & 1], IT = types[(t >> 2) & 1], OT = types[(t >> 3) & 1];
            var R = rig(1 + Math.floor(rnd() * 70)), U = new UT(R.U), W1 = new WT(R.W), W2 = new WT(R.W);
            // Some rigs are chains (each node parents the next), which take the parent-in-locals path.
            if (t % 5 === 0) for (var c0 = 1; c0 < R.n; c0++) R.pw[c0] = (c0 - 1) * 16;
            var count = t % 7 === 0 ? Math.floor(R.n / 2) : R.n;
            jsCompose(U, R.ord, R.pw, count, W1);
            CouchKit.poseCompose(U, R.ord, R.pw, count, W2);
            var d = firstDiff(W1, W2);
            if (d >= 0) { out.push('compose ' + t + ' @' + d); continue; }
            var m = 1 + Math.floor(rnd() * R.n), nodes = new Int32Array(m), ib = new IT(m * 16);
            for (var i = 0; i < m; i++) nodes[i] = Math.floor(rnd() * (R.n + 1));
            for (var j = 0; j < ib.length; j++) ib[j] = rnd() * 6 - 3;
            var bd1 = new OT(m * 12 + 3), bd2 = new OT(m * 12 + 3);
            jsPalette(W1, nodes, ib, bd1);
            CouchKit.posePalette(W1, nodes, ib, bd2);
            d = firstDiff(bd1, bd2);
            if (d >= 0) out.push('palette ' + t + ' @' + d);
          }
          return out.join('; ');
        })()
        """)
        XCTAssertEqual(result?.toString(), "")
    }

    func testOffsetViewsAndAliasingMatchJS() throws {
        let (ctx, _) = makeContext()
        ctx.evaluateScript(Self.referenceScript)
        let result = ctx.evaluateScript("""
        (function () {
          var R = rig(24), pad = 5;
          // Views with a byteOffset into larger buffers.
          var bufU = new Float32Array(R.U.length + pad); bufU.set(R.U, pad);
          var bufW1 = new Float32Array(R.W.length + pad), bufW2 = new Float32Array(R.W.length + pad);
          bufW1.set(R.W, pad); bufW2.set(R.W, pad);
          var bufO = new Int32Array(R.n + 3); bufO.set(R.ord, 3);
          var U = bufU.subarray(pad), W1 = bufW1.subarray(pad), W2 = bufW2.subarray(pad), ord = bufO.subarray(3);
          jsCompose(U, ord, R.pw, R.n, W1);
          CouchKit.poseCompose(U, ord, R.pw, R.n, W2);
          if (firstDiff(bufW1, bufW2) >= 0) return 'offset views differ';
          // The palette written over the world matrices it reads (out aliases W).
          var nodes = new Int32Array([3, 1, 4, 1, 5, 9, 2, 6]), ib = new Float32Array(nodes.length * 16);
          for (var j = 0; j < ib.length; j++) ib[j] = rnd() * 2 - 1;
          var A1 = new Float32Array(W1), A2 = new Float32Array(W1);
          jsPalette(A1, nodes, ib, A1);
          CouchKit.posePalette(A2, nodes, ib, A2);
          if (firstDiff(A1, A2) >= 0) return 'aliased palette differs';
          return '';
        })()
        """)
        XCTAssertEqual(result?.toString(), "")
    }

    func testNaNStoresMatchJS() throws {
        let (ctx, _) = makeContext()
        ctx.evaluateScript(Self.referenceScript)
        let result = ctx.evaluateScript("""
        (function () {
          var R = rig(6), bits = new Uint32Array(R.W.buffer);
          bits[0] = 0x7fc01234; bits[5] = 0xffc00001; bits[6 * 16 + 1] = 0x7f800001;
          var U = new Uint32Array(R.U.buffer); U[3] = 0x7fc0beef; U[17] = 0xff800002;
          var W1 = new Float32Array(R.W), W2 = new Float32Array(R.W);
          jsCompose(R.U, R.ord, R.pw, R.n, W1); CouchKit.poseCompose(R.U, R.ord, R.pw, R.n, W2);
          if (firstDiff(W1, W2) >= 0) return 'compose NaN bits differ @' + firstDiff(W1, W2);
          var nodes = new Int32Array([0, 1, 6]), ib = new Float32Array(48).fill(1), b1 = new Float32Array(36), b2 = new Float32Array(36);
          var src = new Float32Array(R.W); jsPalette(src, nodes, ib, b1); CouchKit.posePalette(src, nodes, ib, b2);
          if (firstDiff(b1, b2) >= 0) return 'palette NaN bits differ';
          // Float64 storage: payload NaNs in U and W.
          var R64 = rig(6), U64 = new Float64Array(R64.U), Wa = new Float64Array(R64.W);
          var u32 = new Uint32Array(U64.buffer), w32 = new Uint32Array(Wa.buffer);
          u32[7] = 0x7ff81234; u32[6] = 0x5678; w32[1] = 0xfff80000; w32[0] = 1; w32[2 * 16 * 2 + 3] = 0x7ff00000; w32[2 * 16 * 2 + 2] = 9;
          var Wb = new Float64Array(Wa), Wc = new Float64Array(Wa);
          jsCompose(U64, R64.ord, R64.pw, R64.n, Wb); CouchKit.poseCompose(U64, R64.ord, R64.pw, R64.n, Wc);
          if (firstDiff(Wb, Wc) >= 0) return 'Float64 compose NaN bits differ';
          var o1 = new Float64Array(36), o2 = new Float64Array(36), src64 = new Float64Array(Wa);
          jsPalette(src64, nodes, new Float64Array(48).fill(1), o1); CouchKit.posePalette(src64, nodes, new Float64Array(48).fill(1), o2);
          return firstDiff(o1, o2) >= 0 ? 'Float64 palette NaN bits differ' : '';
        })()
        """)
        XCTAssertEqual(result?.toString(), "")
    }

    func testBadArgumentsThrowWithoutWriting() throws {
        let (ctx, _) = makeContext()
        ctx.evaluateScript(Self.referenceScript)
        let result = ctx.evaluateScript("""
        (function () {
          var R = rig(8), W = new Float32Array(R.W), snapshot = new Float32Array(W), fails = [];
          function expectThrow(label, fn) {
            try { fn(); fails.push(label + ' did not throw'); } catch (e) { if (!(e instanceof Error)) fails.push(label + ' threw non-Error'); }
            if (firstDiff(W, snapshot) >= 0) fails.push(label + ' wrote');
          }
          expectThrow('plain array U', function () { CouchKit.poseCompose(Array.from(R.U), R.ord, R.pw, 8, W); });
          expectThrow('Int32 W', function () { CouchKit.poseCompose(R.U, R.ord, R.pw, 8, new Int32Array(W.length)); });
          expectThrow('Float16-like Uint16 U', function () { CouchKit.poseCompose(new Uint16Array(80), R.ord, R.pw, 8, W); });
          expectThrow('Uint32 ord', function () { CouchKit.poseCompose(R.U, new Uint32Array(R.ord), R.pw, 8, W); });
          expectThrow('count too big', function () { CouchKit.poseCompose(R.U, R.ord, R.pw, 9, W); });
          expectThrow('count fractional', function () { CouchKit.poseCompose(R.U, R.ord, R.pw, 2.5, W); });
          expectThrow('count string', function () { CouchKit.poseCompose(R.U, R.ord, R.pw, '8', W); });
          expectThrow('count missing', function () { CouchKit.poseCompose(R.U, R.ord, R.pw); });
          var badOrd = new Int32Array(R.ord); badOrd[7] = 8;
          expectThrow('node past U', function () { CouchKit.poseCompose(R.U, badOrd, R.pw, 8, W); });
          badOrd[7] = -1;
          expectThrow('negative node', function () { CouchKit.poseCompose(R.U, badOrd, R.pw, 8, W); });
          var badPw = new Int32Array(R.pw); badPw[7] = W.length - 14;
          expectThrow('parent past W', function () { CouchKit.poseCompose(R.U, R.ord, badPw, 8, W); });
          expectThrow('short W', function () { CouchKit.poseCompose(R.U, R.ord, R.pw, 8, W.subarray(0, 8 * 16)); });
          var out = new Float32Array(12), outSnap = new Float32Array(out), ib = new Float32Array(16);
          expectThrow('palette node past W', function () { CouchKit.posePalette(W, new Int32Array([9]), ib, out); });
          expectThrow('palette short ibm', function () { CouchKit.posePalette(W, new Int32Array([1, 2]), ib, new Float32Array(24)); });
          expectThrow('palette short out', function () { CouchKit.posePalette(W, new Int32Array([1]), ib, new Float32Array(11)); });
          expectThrow('palette wrong type', function () { CouchKit.posePalette(W, [1], ib, out); });
          if (firstDiff(out, outSnap) >= 0) fails.push('palette wrote on error');
          // Outputs sharing bytes with index arrays could rewrite validated indices mid-loop.
          var shared = new ArrayBuffer(64 * 4), sharedW = new Float32Array(shared), sharedOrd = new Int32Array(shared, 0, 2);
          expectThrow('W shares ord', function () { CouchKit.poseCompose(new Float32Array(20), sharedOrd, new Int32Array([32, 32]), 2, sharedW); });
          var sharedOut = new Float32Array(shared, 0, 24), sharedNodes = new Int32Array(shared, 4 * 8, 2);
          expectThrow('out shares nodes', function () { CouchKit.posePalette(W, sharedNodes, new Float32Array(32), sharedOut); });
          CouchKit.poseCompose(R.U, R.ord, R.pw, 0, W);
          CouchKit.posePalette(W, new Int32Array(0), new Float32Array(0), new Float32Array(0));
          if (firstDiff(W, snapshot) >= 0) fails.push('empty calls wrote');
          return fails.join('; ');
        })()
        """)
        XCTAssertEqual(result?.toString(), "")
    }

    private static let clipAndBlendReferenceScript = """
    // Reference JS evalClip, blendVec, blendRot, and renormRot loops, verbatim apart from declarations.
    function jsEvalClip(cc, time, cur, dst, flags, fresh) {
      if (fresh) dst.set(cc.baseU);
      var gt = cc.gTimes, gs = cc.gStart, gStep = cc.gStep, cv = cc.cV, co = cc.cOff, cw = cc.cW, cn = cc.cN, ng = cc.ng;
      for (var g = 0; g < ng; g++) {
        var times = gt[g], last = times.length - 1, c1 = gs[g + 1];
        if (last === 0 || time <= times[0]) {
          for (var c = gs[g]; c < c1; c++) {
            if (flags && !flags[cn[c]]) continue;
            var v = cv[c], o = co[c];
            dst[o] = v[0]; dst[o + 1] = v[1]; dst[o + 2] = v[2];
            if (cw[c] === 4) dst[o + 3] = v[3];
          }
        } else if (time >= times[last]) {
          for (var c = gs[g]; c < c1; c++) {
            if (flags && !flags[cn[c]]) continue;
            var v = cv[c], o = co[c], w = cw[c], a = last * w;
            dst[o] = v[a]; dst[o + 1] = v[a + 1]; dst[o + 2] = v[a + 2];
            if (w === 4) dst[o + 3] = v[a + 3];
          }
        } else {
          var k = cur[g];
          if (k > last - 1) k = last - 1;
          while (k < last - 1 && times[k + 1] <= time) k++;
          while (k > 0 && times[k] > time) k--;
          cur[g] = k;
          var t = gStep[g] ? 0 : (time - times[k]) / (times[k + 1] - times[k]);
          for (var c = gs[g]; c < c1; c++) {
            if (flags && !flags[cn[c]]) continue;
            var v = cv[c], o = co[c];
            if (cw[c] === 3) {
              var a = k * 3, b = a + 3, x = v[a], y = v[a + 1], z = v[a + 2];
              dst[o] = x + (v[b] - x) * t; dst[o + 1] = y + (v[b + 1] - y) * t; dst[o + 2] = z + (v[b + 2] - z) * t;
            } else {
              var a = k * 4, b = a + 4, a0 = v[a], a1 = v[a + 1], a2 = v[a + 2], a3 = v[a + 3], b0 = v[b], b1 = v[b + 1], b2 = v[b + 2], b3 = v[b + 3];
              var sg = a0 * b0 + a1 * b1 + a2 * b2 + a3 * b3 < 0 ? -1 : 1;
              var x0 = a0 + (b0 * sg - a0) * t, x1 = a1 + (b1 * sg - a1) * t, x2 = a2 + (b2 * sg - a2) * t, x3 = a3 + (b3 * sg - a3) * t;
              var il = 1 / (Math.sqrt(x0 * x0 + x1 * x1 + x2 * x2 + x3 * x3) || 1);
              dst[o] = x0 * il; dst[o + 1] = x1 * il; dst[o + 2] = x2 * il; dst[o + 3] = x3 * il;
            }
          }
        }
      }
      if (!fresh && cc.kOff && cc.kOff.length) {
        var ko = cc.kOff, kw = cc.kW, kn = cc.kN, base = cc.baseU;
        for (var c = 0; c < ko.length; c++) {
          if (flags && !flags[kn[c]]) continue;
          var o = ko[c];
          dst[o] = base[o]; dst[o + 1] = base[o + 1]; dst[o + 2] = base[o + 2];
          if (kw[c] === 4) dst[o + 3] = base[o + 3];
        }
      }
    }
    function jsBlendVec(d, s, w, nodes, off, flags) {
      for (var k = 0; k < nodes.length; k++) {
        var i = nodes[k];
        if (flags && !flags[i]) continue;
        var o = i * 10 + off;
        d[o] += (s[o] - d[o]) * w; d[o + 1] += (s[o + 1] - d[o + 1]) * w; d[o + 2] += (s[o + 2] - d[o + 2]) * w;
      }
    }
    function jsBlendRot(d, s, w, list, count) {
      for (var k = 0; k < count; k++) {
        var o = list[k] * 10 + 3;
        var d0 = d[o], d1 = d[o + 1], d2 = d[o + 2], d3 = d[o + 3], s0 = s[o], s1 = s[o + 1], s2 = s[o + 2], s3 = s[o + 3];
        var sg = d0 * s0 + d1 * s1 + d2 * s2 + d3 * s3 < 0 ? -1 : 1;
        var v0 = d0 + (s0 * sg - d0) * w, v1 = d1 + (s1 * sg - d1) * w, v2 = d2 + (s2 * sg - d2) * w, v3 = d3 + (s3 * sg - d3) * w;
        var il = 1 / (Math.sqrt(v0 * v0 + v1 * v1 + v2 * v2 + v3 * v3) || 1);
        d[o] = v0 * il; d[o + 1] = v1 * il; d[o + 2] = v2 * il; d[o + 3] = v3 * il;
      }
    }
    function jsRenormRot(d, list, count) {
      for (var k = 0; k < count; k++) {
        var o = list[k] * 10 + 3, x = d[o], y = d[o + 1], z = d[o + 2], w = d[o + 3];
        var il = 1 / (Math.sqrt(x * x + y * y + z * z + w * w) || 1);
        d[o] = x * il; d[o + 1] = y * il; d[o + 2] = z * il; d[o + 3] = w * il;
      }
    }
    function flattenClip(cc, TT, VT) {
      var totalT = 0, totalV = 0;
      for (var g = 0; g < cc.ng; g++) totalT += cc.gTimes[g].length;
      for (var c = 0; c < cc.cV.length; c++) totalV += cc.cV[c].length;
      var times = new TT(totalT), values = new VT(totalV);
      var groups = new Int32Array(cc.ng * 5), chans = new Int32Array(cc.cV.length * 4);
      var tOff = 0, vOff = 0;
      for (var g = 0; g < cc.ng; g++) {
        var gt = cc.gTimes[g];
        times.set(gt, tOff);
        groups[g * 5] = tOff;
        groups[g * 5 + 1] = gt.length;
        groups[g * 5 + 2] = cc.gStart[g];
        groups[g * 5 + 3] = cc.gStart[g + 1];
        groups[g * 5 + 4] = cc.gStep[g];
        tOff += gt.length;
      }
      for (var c = 0; c < cc.cV.length; c++) {
        var v = cc.cV[c];
        values.set(v, vOff);
        chans[c * 4] = vOff;
        chans[c * 4 + 1] = cc.cOff[c];
        chans[c * 4 + 2] = cc.cW[c];
        chans[c * 4 + 3] = cc.cN[c];
        vOff += v.length;
      }
      var consts = null;
      if (cc.kOff && cc.kOff.length) {
        consts = new Int32Array(cc.kOff.length * 3);
        for (var k = 0; k < cc.kOff.length; k++) {
          consts[k * 3] = cc.kOff[k];
          consts[k * 3 + 1] = cc.kW[k];
          consts[k * 3 + 2] = cc.kN[k];
        }
      }
      return { times: times, values: values, groups: groups, chans: chans, consts: consts };
    }
    function randomClip(nNodes, TT, VT, BT) {
      var ng = Math.floor(rnd() * 5);
      var gTimes = [], gStep = new Uint8Array(ng), gStart = new Int32Array(ng + 1);
      var cV = [], cOff = [], cW = [], cN = [];
      for (var g = 0; g < ng; g++) {
        var nk = (g === 0 && rnd() < 0.1) ? 1 : (2 + Math.floor(rnd() * 14));
        var ts = new TT(nk);
        var tCur = rnd() * 0.2;
        for (var k = 0; k < nk; k++) { ts[k] = tCur; tCur += 0.01 + rnd() * 0.15; }
        gTimes.push(ts);
        gStep[g] = rnd() < 0.25 ? 1 : 0;
        gStart[g] = cV.length;
        var nch = 1 + Math.floor(rnd() * 8);
        for (var c = 0; c < nch; c++) {
          var node = Math.floor(rnd() * nNodes);
          var kind = Math.floor(rnd() * 3);
          var w = kind === 1 ? 4 : 3;
          var pathOff = kind === 0 ? 0 : kind === 1 ? 3 : 7;
          var vals = new VT(nk * w);
          for (var j = 0; j < vals.length; j++) {
            vals[j] = (rnd() * 2 - 1) * (w === 4 ? 1.4 : 25);
          }
          // Occasionally zero a keyframe quaternion to hit the `|| 1` branch.
          if (w === 4 && rnd() < 0.08) {
            var zk = Math.floor(rnd() * nk) * 4;
            vals[zk] = vals[zk + 1] = vals[zk + 2] = vals[zk + 3] = 0;
          }
          cV.push(vals); cOff.push(node * 10 + pathOff); cW.push(w); cN.push(node);
        }
      }
      gStart[ng] = cV.length;
      var baseU = new BT(nNodes * 10);
      for (var i = 0; i < baseU.length; i++) baseU[i] = (rnd() * 2 - 1) * 10;
      var nConst = Math.floor(rnd() * 8), kOff = new Int32Array(nConst), kW = new Uint8Array(nConst), kN = new Int32Array(nConst);
      for (var k = 0; k < nConst; k++) {
        var node = Math.floor(rnd() * nNodes), kind = Math.floor(rnd() * 3);
        kOff[k] = node * 10 + (kind === 0 ? 0 : kind === 1 ? 3 : 7);
        kW[k] = kind === 1 ? 4 : 3;
        kN[k] = node;
      }
      var cc = {
        baseU: baseU, ng: ng, gTimes: gTimes, gStep: gStep, gStart: gStart,
        cV: cV, cOff: new Int32Array(cOff), cW: new Uint8Array(cW), cN: new Int32Array(cN),
        kOff: kOff, kW: kW, kN: kN
      };
      return { cc: cc, flat: flattenClip(cc, TT, VT) };
    }
    """

    func testEvalClipMatchesJSBitForBit() throws {
        let (ctx, _) = makeContext()
        ctx.evaluateScript(Self.referenceScript)
        ctx.evaluateScript(Self.clipAndBlendReferenceScript)
        let result = ctx.evaluateScript("""
        (function () {
          var out = [];
          var types = [Float32Array, Float64Array];
          for (var t = 0; t < 320; t++) {
            var TT = types[t & 1], VT = types[(t >> 1) & 1], BT = types[(t >> 2) & 1], DT = types[(t >> 3) & 1];
            var nNodes = 2 + Math.floor(rnd() * 48);
            var built = randomClip(nNodes, TT, VT, BT), cc = built.cc, f = built.flat;
            var fresh = (t % 3) !== 0;
            var useFlags = (t % 2) === 0;
            var flags = null;
            if (useFlags) {
              flags = new Uint8Array(nNodes);
              for (var i = 0; i < nNodes; i++) flags[i] = rnd() < 0.55 ? 1 : 0;
            }
            var initDst = new DT(nNodes * 10);
            for (var i = 0; i < initDst.length; i++) initDst[i] = (rnd() * 2 - 1) * 5;
            var dst1 = new DT(initDst), dst2 = new DT(initDst);
            var cur1 = new Int32Array(Math.max(cc.ng, 4)), cur2 = new Int32Array(cur1.length);
            // Seed cursors with arbitrary non-negative indices (including past last - 1).
            for (var g = 0; g < cc.ng; g++) cur1[g] = cur2[g] = Math.floor(rnd() * 25);
            // Sweep forward, exact keyframe, past-end, rewind to before-start, and interior.
            var probes = [-0.5, 0.0, 0.05, 0.35, 0.8, 2.5, 0.15, 0.02];
            if (cc.ng > 0 && cc.gTimes[0].length > 1) {
              var g0 = cc.gTimes[0];
              probes.push(g0[0], g0[g0.length - 1], g0[Math.floor(g0.length / 2)]);
            }
            for (var p = 0; p < probes.length; p++) {
              var time = probes[p];
              jsEvalClip(cc, time, cur1, dst1, flags, fresh);
              CouchKit.poseEvalClip(f.times, f.values, f.groups, f.chans, time, cur2, dst2,
                flags, cc.baseU, fresh ? null : f.consts, fresh);
              var dd = firstDiff(dst1, dst2), dc = firstDiff(cur1, cur2);
              if (dd >= 0) { out.push('eval dst t=' + t + ' p=' + p + ' @' + dd); break; }
              if (dc >= 0) { out.push('eval cur t=' + t + ' p=' + p + ' @' + dc); break; }
            }
          }
          return out.join('; ');
        })()
        """)
        XCTAssertEqual(result?.toString(), "")
    }

    func testBlendAndRenormMatchJSBitForBit() throws {
        let (ctx, _) = makeContext()
        ctx.evaluateScript(Self.referenceScript)
        ctx.evaluateScript(Self.clipAndBlendReferenceScript)
        let result = ctx.evaluateScript("""
        (function () {
          var out = [];
          var types = [Float32Array, Float64Array];
          for (var t = 0; t < 320; t++) {
            var DT = types[t & 1], ST = types[(t >> 1) & 1];
            var nNodes = 2 + Math.floor(rnd() * 60);
            var d1 = new DT(nNodes * 10), s = new ST(nNodes * 10);
            for (var i = 0; i < d1.length; i++) { d1[i] = (rnd() * 2 - 1) * 15; s[i] = (rnd() * 2 - 1) * 15; }
            if (t % 9 === 0) {
              // Zero quaternion and exact opposite quaternion edge cases.
              d1[3] = d1[4] = d1[5] = d1[6] = 0; s[3] = s[4] = s[5] = s[6] = 0;
              if (nNodes > 1) {
                d1[13] = 0.5; d1[14] = -0.5; d1[15] = 0.5; d1[16] = 0.5;
                s[13] = -0.5; s[14] = 0.5; s[15] = -0.5; s[16] = -0.5;
              }
            }
            var d2 = new DT(d1);
            var nt = Math.floor(rnd() * nNodes), ns = Math.floor(rnd() * nNodes), nr = Math.floor(rnd() * nNodes);
            var tNodes = new Int32Array(nt), sNodes = new Int32Array(ns), rNodes = new Int32Array(nr);
            for (var i = 0; i < nt; i++) tNodes[i] = Math.floor(rnd() * nNodes);
            for (var i = 0; i < ns; i++) sNodes[i] = Math.floor(rnd() * nNodes);
            for (var i = 0; i < nr; i++) rNodes[i] = Math.floor(rnd() * nNodes);
            var rCount = nr > 0 && (t % 5 === 0) ? Math.floor(nr / 2) : nr;
            var flags = (t % 2 === 0) ? new Uint8Array(nNodes) : null;
            if (flags) for (var i = 0; i < nNodes; i++) flags[i] = rnd() < 0.6 ? 1 : 0;
            var w = t % 11 === 0 ? 0 : t % 11 === 1 ? 1 : (rnd() * 1.4 - 0.2);
            jsBlendVec(d1, s, w, tNodes, 0, flags);
            jsBlendVec(d1, s, w, sNodes, 7, flags);
            jsBlendRot(d1, s, w, rNodes, rCount);
            CouchKit.poseBlend(d2, s, w, tNodes, sNodes, rNodes, rCount, flags);
            var dd = firstDiff(d1, d2);
            if (dd >= 0) { out.push('blend t=' + t + ' @' + dd); continue; }
            // Also test renormRot on the same rig.
            var r1 = new DT(d1), r2 = new DT(d1);
            jsRenormRot(r1, rNodes, rCount);
            CouchKit.poseRenormRot(r2, rNodes, rCount);
            dd = firstDiff(r1, r2);
            if (dd >= 0) out.push('renorm t=' + t + ' @' + dd);
          }
          // Partial / null node lists in poseBlend.
          var u1 = new Float64Array(30), u2 = new Float64Array(30), v = new Float64Array(30);
          for (var i = 0; i < 30; i++) { u1[i] = u2[i] = i * 0.3 - 4; v[i] = -i * 0.2 + 1; }
          var tn = new Int32Array([0, 2]);
          jsBlendVec(u1, v, 0.37, tn, 0, null);
          CouchKit.poseBlend(u2, v, 0.37, tn, null, null, 0, null);
          if (firstDiff(u1, u2) >= 0) out.push('partial blend tNodes differs');
          return out.join('; ');
        })()
        """)
        XCTAssertEqual(result?.toString(), "")
    }

    func testEvalClipAndBlendOffsetViewsAndNaNsMatchJS() throws {
        let (ctx, _) = makeContext()
        ctx.evaluateScript(Self.referenceScript)
        ctx.evaluateScript(Self.clipAndBlendReferenceScript)
        let result = ctx.evaluateScript("""
        (function () {
          // 1. Offset subarray views on every argument.
          var built = randomClip(12, Float32Array, Float32Array, Float64Array), cc = built.cc, f = built.flat;
          function padArr(Ctor, src, pad) {
            var buf = new Ctor(src.length + pad + 2);
            buf.set(src, pad);
            return { buf: buf, view: buf.subarray(pad, pad + src.length) };
          }
          var pT = padArr(Float32Array, f.times, 3), pV = padArr(Float32Array, f.values, 5);
          var pG = padArr(Int32Array, f.groups, 2), pCh = padArr(Int32Array, f.chans, 4);
          var pCur1 = padArr(Int32Array, new Int32Array(Math.max(cc.ng, 1)), 2);
          var pCur2 = padArr(Int32Array, new Int32Array(Math.max(cc.ng, 1)), 2);
          var baseD = new Float64Array(120);
          for (var i = 0; i < 120; i++) baseD[i] = rnd() * 4 - 2;
          var pD1 = padArr(Float64Array, baseD, 7), pD2 = padArr(Float64Array, baseD, 7);
          var fl = new Uint8Array(12); for (var i = 0; i < 12; i++) fl[i] = i & 1;
          var pF = padArr(Uint8Array, fl, 3), pB = padArr(Float64Array, cc.baseU, 6);
          var pK = f.consts ? padArr(Int32Array, f.consts, 2) : null;
          jsEvalClip(cc, 0.25, pCur1.view, pD1.view, pF.view, false);
          CouchKit.poseEvalClip(pT.view, pV.view, pG.view, pCh.view, 0.25, pCur2.view, pD2.view,
            pF.view, pB.view, pK ? pK.view : null, false);
          if (firstDiff(pD1.buf, pD2.buf) >= 0) return 'offset eval dst differs @' + firstDiff(pD1.buf, pD2.buf);
          if (firstDiff(pCur1.buf, pCur2.buf) >= 0) return 'offset eval cur differs';

          // Offset views for poseBlend and poseRenormRot.
          var srcS = new Float32Array(120); for (var i = 0; i < 120; i++) srcS[i] = rnd() * 4 - 2;
          var pSrc = padArr(Float32Array, srcS, 4);
          var pTN = padArr(Int32Array, new Int32Array([1, 3, 5]), 2);
          var pSN = padArr(Int32Array, new Int32Array([2, 4, 6]), 3);
          var pRN = padArr(Int32Array, new Int32Array([0, 1, 2, 7, 11]), 1);
          jsBlendVec(pD1.view, pSrc.view, 0.42, pTN.view, 0, pF.view);
          jsBlendVec(pD1.view, pSrc.view, 0.42, pSN.view, 7, pF.view);
          jsBlendRot(pD1.view, pSrc.view, 0.42, pRN.view, 4);
          CouchKit.poseBlend(pD2.view, pSrc.view, 0.42, pTN.view, pSN.view, pRN.view, 4, pF.view);
          if (firstDiff(pD1.buf, pD2.buf) >= 0) return 'offset blend differs';
          jsRenormRot(pD1.view, pRN.view, 5);
          CouchKit.poseRenormRot(pD2.view, pRN.view, 5);
          if (firstDiff(pD1.buf, pD2.buf) >= 0) return 'offset renorm differs';

          // 2. Payload NaNs (F32 & F64), partial-NaN quaternions, time=NaN, weight=NaN, -0 with STEP.
          for (var f64 = 0; f64 < 2; f64++) {
            var FT = f64 ? Float64Array : Float32Array;
            var ts = new FT([0.1, 0.5, 1.0]);
            var vs3 = new FT([-0.0, 2.0, 3.0,  4.0, 5.0, 6.0,  7.0, 8.0, 9.0]);
            var vs4 = new FT([1.0, 0.0, 0.0, 0.0,  0.5, 0.5, 0.5, 0.5,  0.0, 0.0, 0.0, 1.0]);
            // Inject non-canonical NaN payloads into vs3[1] and vs4[5] (partial-NaN quat!).
            if (f64) {
              var u3 = new Uint32Array(vs3.buffer), u4 = new Uint32Array(vs4.buffer);
              u3[3] = 0x7ff81234; u3[2] = 0x5678;
              u4[11] = 0xfff80001; u4[10] = 0x9999;
            } else {
              var u3 = new Uint32Array(vs3.buffer), u4 = new Uint32Array(vs4.buffer);
              u3[1] = 0x7fc01234;
              u4[5] = 0xffc0beef;
            }
            var base = new FT(20);
            for (var i = 0; i < 20; i++) base[i] = i * 0.25;
            var ccN = {
              baseU: base, ng: 2, gTimes: [ts, ts], gStep: new Uint8Array([0, 1]), gStart: new Int32Array([0, 2, 4]),
              cV: [vs3, vs4, vs3, vs4],
              cOff: new Int32Array([0, 3, 10, 13]), cW: new Uint8Array([3, 4, 3, 4]), cN: new Int32Array([0, 0, 1, 1]),
              kOff: new Int32Array([7]), kW: new Uint8Array([3]), kN: new Int32Array([0])
            };
            var flN = flattenClip(ccN, FT, FT);
            var probes = [0.0, 0.3, 1.5, NaN];
            for (var p = 0; p < probes.length; p++) {
              var a1 = new FT(20), a2 = new FT(20), c1 = new Int32Array(2), c2 = new Int32Array(2);
              jsEvalClip(ccN, probes[p], c1, a1, null, p === 0);
              CouchKit.poseEvalClip(flN.times, flN.values, flN.groups, flN.chans, probes[p], c2, a2,
                null, base, p === 0 ? null : flN.consts, p === 0);
              if (firstDiff(a1, a2) >= 0) return 'NaN eval f64=' + f64 + ' p=' + p + ' @' + firstDiff(a1, a2);
              if (firstDiff(c1, c2) >= 0) return 'NaN cur f64=' + f64 + ' p=' + p;
            }
            // Payload NaN in baseU with fresh=true (same-type and cross-type dst.set(baseU)).
            var baseNaN = new FT(20);
            if (f64) { var ub = new Uint32Array(baseNaN.buffer); ub[1] = 0x7ff8abcd; ub[0] = 0x1234; }
            else { var ub = new Uint32Array(baseNaN.buffer); ub[0] = 0x7fc0abcd; }
            var ccFresh = {
              baseU: baseNaN, ng: 0, gTimes: [], gStep: new Uint8Array(0), gStart: new Int32Array([0]),
              cV: [], cOff: new Int32Array(0), cW: new Uint8Array(0), cN: new Int32Array(0),
              kOff: new Int32Array(0), kW: new Uint8Array(0), kN: new Int32Array(0)
            };
            var flFresh = flattenClip(ccFresh, FT, FT);
            for (var df = 0; df < 2; df++) {
              var DFT = df ? Float64Array : Float32Array;
              var fa1 = new DFT(20), fa2 = new DFT(20);
              jsEvalClip(ccFresh, 0.5, new Int32Array(0), fa1, null, true);
              CouchKit.poseEvalClip(flFresh.times, flFresh.values, flFresh.groups, flFresh.chans, 0.5,
                new Int32Array(0), fa2, null, baseNaN, null, true);
              if (firstDiff(fa1, fa2) >= 0) return 'NaN fresh base copy f64=' + f64 + ' df=' + df + ' @' + firstDiff(fa1, fa2);
            }

            // Blend & renorm with payload NaNs and partial-NaN quaternions.
            var bd1 = new FT(20), bs = new FT(20);
            for (var i = 0; i < 20; i++) { bd1[i] = i + 0.5; bs[i] = -i + 0.25; }
            if (f64) {
              var ud = new Uint32Array(bd1.buffer), us = new Uint32Array(bs.buffer);
              ud[9] = 0x7ff81111; ud[8] = 0x2222; // node 0 quat y = NaN (partial-NaN quat!)
              us[1] = 0xfff83333; us[0] = 0x4444; // node 0 tx = NaN
            } else {
              var ud = new Uint32Array(bd1.buffer), us = new Uint32Array(bs.buffer);
              ud[4] = 0x7fc01111;
              us[0] = 0xffc03333;
            }
            var bd2 = new FT(bd1), nds = new Int32Array([0, 1]);
            for (var wi = 0; wi < 2; wi++) {
              var wv = wi === 0 ? 0.5 : NaN;
              var t1 = new FT(bd1), t2 = new FT(bd1);
              jsBlendVec(t1, bs, wv, nds, 0, null);
              jsBlendVec(t1, bs, wv, nds, 7, null);
              jsBlendRot(t1, bs, wv, nds, 2);
              CouchKit.poseBlend(t2, bs, wv, nds, nds, nds, 2, null);
              if (firstDiff(t1, t2) >= 0) return 'NaN blend f64=' + f64 + ' wi=' + wi + ' @' + firstDiff(t1, t2);
            }
            var rn1 = new FT(bd1), rn2 = new FT(bd1);
            jsRenormRot(rn1, nds, 2);
            CouchKit.poseRenormRot(rn2, nds, 2);
            if (firstDiff(rn1, rn2) >= 0) return 'NaN renorm f64=' + f64 + ' @' + firstDiff(rn1, rn2);
          }
          return '';
        })()
        """)
        XCTAssertEqual(result?.toString(), "")
    }

    func testEvalClipAndBlendBadArgumentsAndAliasingThrowWithoutWriting() throws {
        let (ctx, _) = makeContext()
        ctx.evaluateScript(Self.referenceScript)
        ctx.evaluateScript(Self.clipAndBlendReferenceScript)
        let result = ctx.evaluateScript("""
        (function () {
          var fails = [];
          var times = new Float32Array([0, 1]);
          var values = new Float32Array([1, 2, 3, 4, 5, 6,  0, 0, 0, 1, 0, 1, 0, 0]);
          var groups = new Int32Array([0, 2, 0, 2, 0]);
          var chans = new Int32Array([0, 0, 3, 0,  6, 3, 4, 0]);
          var cur = new Int32Array([0]), curSnap = new Int32Array(cur);
          var dst = new Float64Array(20), dstSnap = new Float64Array(dst);
          for (var i = 0; i < 20; i++) dst[i] = dstSnap[i] = i + 1;
          var base = new Float64Array(20);
          var flags = new Uint8Array([1, 1]);
          var consts = new Int32Array([7, 3, 0]);
          function expectThrow(label, fn) {
            try { fn(); fails.push(label + ' did not throw'); }
            catch (e) { if (!(e instanceof Error)) fails.push(label + ' threw non-Error'); }
            if (firstDiff(dst, dstSnap) >= 0) fails.push(label + ' wrote dst');
            if (firstDiff(cur, curSnap) >= 0) fails.push(label + ' wrote cur');
          }
          // Type / scalar errors for poseEvalClip.
          expectThrow('eval plain times', function () { CouchKit.poseEvalClip([0, 1], values, groups, chans, 0.5, cur, dst); });
          expectThrow('eval Int32 values', function () { CouchKit.poseEvalClip(times, new Int32Array(14), groups, chans, 0.5, cur, dst); });
          expectThrow('eval Uint32 groups', function () { CouchKit.poseEvalClip(times, values, new Uint32Array(groups), chans, 0.5, cur, dst); });
          expectThrow('eval string time', function () { CouchKit.poseEvalClip(times, values, groups, chans, '0.5', cur, dst); });
          expectThrow('eval bad flags', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, cur, dst, new Int8Array(2)); });
          expectThrow('eval bad base', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, cur, dst, flags, new Int32Array(20)); });
          expectThrow('eval bad consts', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, cur, dst, flags, base, [7, 3, 0]); });
          expectThrow('eval bad fresh', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, cur, dst, flags, base, null, 1); });
          expectThrow('eval fresh without base', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, cur, dst, null, null, null, true); });
          expectThrow('eval consts without base', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, cur, dst, null, null, consts, false); });
          // Misaligned / out-of-range indices for poseEvalClip.
          expectThrow('eval misaligned groups', function () { CouchKit.poseEvalClip(times, values, new Int32Array(4), chans, 0.5, cur, dst); });
          expectThrow('eval misaligned chans', function () { CouchKit.poseEvalClip(times, values, groups, new Int32Array(3), 0.5, cur, dst); });
          expectThrow('eval misaligned consts', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, cur, dst, null, base, new Int32Array(2), false); });
          expectThrow('eval short cur', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, new Int32Array(0), dst); });
          expectThrow('eval negative cur', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, new Int32Array([-1]), dst); });
          expectThrow('eval tLen 0', function () { CouchKit.poseEvalClip(times, values, new Int32Array([0, 0, 0, 0, 0]), chans, 0.5, cur, dst); });
          expectThrow('eval tOff past times', function () { CouchKit.poseEvalClip(times, values, new Int32Array([1, 2, 0, 1, 0]), chans, 0.5, cur, dst); });
          expectThrow('eval chanEnd past chans', function () { CouchKit.poseEvalClip(times, values, new Int32Array([0, 2, 0, 3, 0]), chans, 0.5, cur, dst); });
          expectThrow('eval bad width', function () { CouchKit.poseEvalClip(times, values, groups, new Int32Array([0, 0, 2, 0,  6, 3, 4, 0]), 0.5, cur, dst); });
          expectThrow('eval valOff past values', function () { CouchKit.poseEvalClip(times, values, groups, new Int32Array([0, 0, 3, 0,  10, 3, 4, 0]), 0.5, cur, dst); });
          expectThrow('eval dstOff past dst', function () { CouchKit.poseEvalClip(times, values, groups, new Int32Array([0, 18, 3, 0,  6, 3, 4, 0]), 0.5, cur, dst); });
          expectThrow('eval node past flags', function () { CouchKit.poseEvalClip(times, values, groups, new Int32Array([0, 0, 3, 2,  6, 3, 4, 0]), 0.5, cur, dst, flags); });
          expectThrow('eval base longer than dst', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, cur, dst, null, new Float64Array(21), null, true); });
          expectThrow('eval const off past base', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, cur, dst, null, new Float64Array(8), new Int32Array([7, 3, 0]), false); });
          // Aliasing / overlap rejection for poseEvalClip.
          var ab = new ArrayBuffer(256);
          var shDst = new Float32Array(ab, 0, 20), shCur = new Int32Array(ab, 0, 4);
          var shTimes = new Float32Array(ab, 16, 4), shVals = new Float32Array(ab, 32, 16);
          var shGrp = new Int32Array(ab, 0, 5), shCh = new Int32Array(ab, 0, 8);
          var shFlags = new Uint8Array(ab, 0, 4), shBase = new Float32Array(ab, 0, 20), shConsts = new Int32Array(ab, 0, 3);
          shGrp.set([0, 2, 0, 1, 0]);
          expectThrow('eval dst shares cur', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, shCur, shDst); });
          expectThrow('eval dst shares times', function () { CouchKit.poseEvalClip(shTimes, values, groups, chans, 0.5, cur, shDst); });
          expectThrow('eval dst shares values', function () { CouchKit.poseEvalClip(times, shVals, groups, chans, 0.5, cur, shDst); });
          expectThrow('eval dst shares groups', function () { CouchKit.poseEvalClip(times, values, shGrp, chans, 0.5, cur, shDst); });
          expectThrow('eval dst shares chans', function () { CouchKit.poseEvalClip(times, values, groups, shCh, 0.5, cur, shDst); });
          expectThrow('eval dst shares flags', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, cur, shDst, shFlags); });
          expectThrow('eval dst shares base', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, cur, shDst, null, shBase, null, true); });
          expectThrow('eval dst shares consts', function () { CouchKit.poseEvalClip(times, values, groups, chans, 0.5, cur, shDst, null, base, shConsts, false); });
          expectThrow('eval cur shares groups', function () { CouchKit.poseEvalClip(times, values, shGrp, chans, 0.5, shCur, dst); });
          expectThrow('eval cur shares times', function () { CouchKit.poseEvalClip(new Float32Array(ab, 0, 4), values, groups, chans, 0.5, shCur, dst); });

          // Type, index, and overlap errors for poseBlend.
          var src = new Float64Array(20), nds = new Int32Array([0, 1]);
          expectThrow('blend bad dst', function () { CouchKit.poseBlend([0], src, 0.5, nds, nds, nds, 2); });
          expectThrow('blend bad weight', function () { CouchKit.poseBlend(dst, src, '0.5', nds, nds, nds, 2); });
          expectThrow('blend bad rCount', function () { CouchKit.poseBlend(dst, src, 0.5, nds, nds, nds, 3); });
          expectThrow('blend frac rCount', function () { CouchKit.poseBlend(dst, src, 0.5, nds, nds, nds, 1.5); });
          expectThrow('blend rCount without rNodes', function () { CouchKit.poseBlend(dst, src, 0.5, nds, null, null, 1); });
          expectThrow('blend node past dst', function () { CouchKit.poseBlend(dst, src, 0.5, new Int32Array([2]), null, null, 0); });
          expectThrow('blend neg node', function () { CouchKit.poseBlend(dst, src, 0.5, null, new Int32Array([-1]), null, 0); });
          expectThrow('blend node past flags', function () { CouchKit.poseBlend(dst, src, 0.5, new Int32Array([1]), null, null, 0, new Uint8Array(1)); });
          expectThrow('blend dst aliases src', function () { CouchKit.poseBlend(dst, dst, 0.5, nds, null, null, 0); });
          expectThrow('blend dst overlaps tNodes', function () { CouchKit.poseBlend(shDst, src, 0.5, new Int32Array(ab, 0, 2), null, null, 0); });
          expectThrow('blend dst overlaps rNodes', function () { CouchKit.poseBlend(shDst, src, 0.5, null, null, new Int32Array(ab, 0, 2), 2); });
          expectThrow('blend dst overlaps flags', function () { CouchKit.poseBlend(shDst, src, 0.5, nds, null, null, 0, shFlags); });

          // Type, index, and overlap errors for poseRenormRot.
          expectThrow('renorm bad dst', function () { CouchKit.poseRenormRot(new Int32Array(20), nds, 2); });
          expectThrow('renorm bad count', function () { CouchKit.poseRenormRot(dst, nds, 3); });
          expectThrow('renorm node past dst', function () { CouchKit.poseRenormRot(dst, new Int32Array([2]), 1); });
          expectThrow('renorm dst overlaps nodes', function () { CouchKit.poseRenormRot(shDst, new Int32Array(ab, 0, 2), 2); });

          // Empty / zero-count calls must succeed without writing.
          CouchKit.poseEvalClip(new Float32Array(0), new Float32Array(0), new Int32Array(0), new Int32Array(0), 0.5, new Int32Array(0), dst);
          CouchKit.poseBlend(dst, src, 0.5, null, null, null, 0, null);
          CouchKit.poseRenormRot(dst, nds, 0);
          if (firstDiff(dst, dstSnap) >= 0) fails.push('empty new calls wrote dst');
          return fails.join('; ');
        })()
        """)
        XCTAssertEqual(result?.toString(), "")
    }
}
