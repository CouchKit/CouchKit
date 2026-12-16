import XCTest
import CouchGLShim
#if canImport(UIKit) && canImport(CanvasNative)
import JavaScriptCore
import UIKit
@testable import CouchKit3D
#endif

/// Unit tests for the Apple TV HD (A8) GLSL ES 3.00 variable right-shift rewriter (#31).
final class CouchGLShaderRewriteTests: XCTestCase {
    private func rewrite(_ source: String) -> String? {
        guard let ptr = couch_gl_rewrite_a8_shifts(source) else { return nil }
        defer { free(ptr) }
        return String(cString: ptr)
    }

    func testOverrideToggleAndAutoDefault() {
        couch_gl_set_mask_right_shift_override(-1)
        #if os(macOS) || targetEnvironment(simulator)
        XCTAssertFalse(couch_gl_mask_right_shift_active())
        #endif
        couch_gl_set_mask_right_shift_override(1)
        XCTAssertTrue(couch_gl_mask_right_shift_active())
        couch_gl_set_mask_right_shift_override(0)
        XCTAssertFalse(couch_gl_mask_right_shift_active())
        couch_gl_set_mask_right_shift_override(-1)
        #if os(macOS) || targetEnvironment(simulator)
        XCTAssertFalse(couch_gl_mask_right_shift_active())
        #endif
    }

    func testSkipsNonES3AndConstantOnlyShaders() {
        XCTAssertNil(rewrite("precision highp float;\nvoid main() { int a = x >> y; }\n"))
        XCTAssertNil(rewrite("#version 100\nvoid main() { int a = x >> y; }\n"))
        XCTAssertNil(rewrite("#version 300 es\nvoid main() { uint a = v << s; }\n"))
        // Constant expressions: globals, local consts, local array dimensions, array constructors, switch cases.
        XCTAssertNil(rewrite("""
        #version 300 es
        const int K = 1;
        const uint G = 8u >> (uint(K) + 1u);
        void main() {
            const uint X = 8u >> (1u + 1u);
            const uint Y = 8u >> (uint(K) + 1u);
            int a[8 >> K];
            int b[2], c[8 >> K];
            int d[2][8 >> K];
            vec4 v4[8 >> K];
            uint e = (u >> 16) & 255u;
            uint f = (u >> 0x10u) & 255u;
            uint g = (u >> (1u + 1u)) & 255u;
            u >>= 4u;
            switch (int(e)) { case 8 >> K: break; default: break; }
        }
        """))
        XCTAssertNil(rewrite("""
        #version 300 es
        // v >> s
        /* u >> (31u - s) */
        #define MY_SHIFT(a, b) ((a) >> (b))
        #if (1 >> 0)
        void main() {}
        #endif
        """))
    }

    func testRewritesVariableRightShiftsAndRespectsPrecedence() throws {
        let src = """
        #version 300 es
        precision highp int;
        const int K = 1;
        const uint G = 8u >> (uint(K) + 1u);
        void main() {
            const uint L = 8u >> (1u + 1u), L2 = 8u >> (uint(K) + 1u);
            int localArr[8 >> K];
            int elem = localArr[v >> s];
            uint a = (v >> (31u - s)) & 1u;
            uint b = v >> 31u - s & 1u;
            uint c = v >> a + b * 2u;
            uint d = v >> s1 >> s2 << s3;
            bool e = v >> s < 4u && v >> s == 1u || v >> s != 0u;
            uint f = v >> s ^ 1u | 2u;
            uint g = v >> s ? 1u : 0u;
            uint h = v >> 16u;
            uvec2 uv = uvec2(v, ~v) >> uvec2(31u - s);
            ivec3 iv = ivec3(int(v)) >> (31 - int(s));
        }
        """
        let out = try XCTUnwrap(rewrite(src))
        XCTAssertTrue(out.contains("highp uint ck_sa(highp uint ck_sa_p){return ck_sa_p&31u;}"))
        XCTAssertTrue(out.contains("highp ivec4 ck_sa(highp ivec4 ck_sa_p){return ck_sa_p&31;}"))
        XCTAssertTrue(out.contains("#line 2\n"))
        XCTAssertTrue(out.contains("const uint G = 8u >> (uint(K) + 1u);"))
        XCTAssertTrue(out.contains("const uint L = 8u >> (1u + 1u), L2 = 8u >> (uint(K) + 1u);"))
        XCTAssertTrue(out.contains("int localArr[8 >> K];"), out)
        XCTAssertTrue(out.contains("int elem = localArr[v >> ck_sa(s)];"), out)
        XCTAssertTrue(out.contains("uint a = (v >> ck_sa((31u - s))) & 1u;"))
        XCTAssertTrue(out.contains("uint b = v >> ck_sa(31u - s) & 1u;"))
        XCTAssertTrue(out.contains("uint c = v >> ck_sa(a + b * 2u);"))
        XCTAssertTrue(out.contains("uint d = v >> ck_sa(s1) >> ck_sa(s2) << s3;"))
        XCTAssertTrue(out.contains("bool e = v >> ck_sa(s) < 4u && v >> ck_sa(s) == 1u || v >> ck_sa(s) != 0u;"))
        XCTAssertTrue(out.contains("uint f = v >> ck_sa(s) ^ 1u | 2u;"))
        XCTAssertTrue(out.contains("uint g = v >> ck_sa(s) ? 1u : 0u;"))
        XCTAssertTrue(out.contains("uint h = v >> 16u;"))
        XCTAssertTrue(out.contains("uvec2 uv = uvec2(v, ~v) >> ck_sa(uvec2(31u - s));"))
        XCTAssertTrue(out.contains("ivec3 iv = ivec3(int(v)) >> ck_sa((31 - int(s)));"))
    }

    func testRewritesCompoundAssignNestedShiftsAndConstParam() throws {
        let src = """
        #version 300 es
        uint helper(const uint s) { return 0xFFu >> s; }
        void main() {
            x >>= 31u - s;
            y >>= flag ? a : b;
            uint z = flag ? (x >>= a) : y;
            uint w = a >> (b >> c);
            uint q = a >> foo(b >> c, d >> e);
            x >>= y >>= s;
        }
        """
        let out = try XCTUnwrap(rewrite(src))
        XCTAssertTrue(out.contains("uint helper(const uint s) { return 0xFFu >> ck_sa(s); }"))
        XCTAssertTrue(out.contains("x >>= ck_sa(31u - s);"))
        XCTAssertTrue(out.contains("y >>= ck_sa(flag ? a : b);"))
        XCTAssertTrue(out.contains("uint z = flag ? (x >>= ck_sa(a)) : y;"))
        XCTAssertTrue(out.contains("uint w = a >> ck_sa((b >> ck_sa(c)));"))
        XCTAssertTrue(out.contains("uint q = a >> ck_sa(foo(b >> ck_sa(c), d >> ck_sa(e)));"))
        XCTAssertTrue(out.contains("x >>= ck_sa(y >>= ck_sa(s));"))
    }

    func testConditionalExtensionsWithPrecisionAndMacroOrderAndIdentityMacro() throws {
        let src = """
        #version 300 es
        #define FOO 1
        #ifdef GL_EXT_color_buffer_float
        #extension GL_EXT_color_buffer_float : enable
        precision highp float;
        #endif
        precision highp int;
        uint earlyFn(uint v, uint N) { return v >> N; }
        #define N s & 1u
        #define M N
        #define ID(x) x
        #define WRAP(x) (x)
        #ifdef COND
        #define C s & 1u
        #endif
        void main() {
            uint a = v >> N;
            uint b = v >> M;
            uint c = v >> C;
            uint d = 8u >> ID(s & 1u);
            uint e = 8u >> ID(s);
            uint f = 8u >> WRAP(s & 1u);
        }
        #undef N
        uint afterUndef(uint v, uint N) { return v >> N; }
        """
        let out = try XCTUnwrap(rewrite(src))
        // Helpers injected AFTER the closing #endif even when `precision` sits inside the #ifdef block.
        let endifRange = try XCTUnwrap(out.range(of: "precision highp float;\n#endif\n"))
        let helperRange = try XCTUnwrap(out.range(of: "highp uint ck_sa(highp uint ck_sa_p)"))
        let lineRange = try XCTUnwrap(out.range(of: "#line 7\nprecision highp int;"))
        XCTAssertTrue(endifRange.upperBound <= helperRange.lowerBound)
        XCTAssertTrue(helperRange.upperBound < lineRange.lowerBound)
        // Earlier function before `#define N` keeps parameter `N` intact.
        XCTAssertTrue(out.contains("uint earlyFn(uint v, uint N) { return v >> ck_sa(N); }"), out)
        // Unambiguous low-precedence macros after `#define N` expand before wrapping.
        XCTAssertTrue(out.contains("uint a = v >> ck_sa(s) & 1u;"), out)
        XCTAssertTrue(out.contains("uint b = v >> ck_sa(s) & 1u;"), out)
        // Conditional low-precedence macro is not wrapped.
        XCTAssertTrue(out.contains("uint c = v >> C;"), out)
        // Unwrapped identity macro with low-prec argument is not wrapped, while safe arg and wrapped macro are.
        XCTAssertTrue(out.contains("uint d = 8u >> ID(s & 1u);"), out)
        XCTAssertTrue(out.contains("uint e = 8u >> ck_sa(ID(s));"), out)
        XCTAssertTrue(out.contains("uint f = 8u >> ck_sa(WRAP(s & 1u));"), out)
        // Function after `#undef N` keeps parameter `N` intact.
        XCTAssertTrue(out.contains("uint afterUndef(uint v, uint N) { return v >> ck_sa(N); }"), out)
    }

    func testPreservesExtensionsLineNumbersCommentsAndAvoidsNameCollision() throws {
        let src = """
        #version 300 es
        // leading comment
        #extension GL_EXT_color_buffer_float : enable
        precision highp int;
        uint ck_sa(uint z) { return z; }
        void main() {
            uint a = v >> s // trailing line comment
                ;
            uint b = v >> /* inline */ (31u - s) /* after */ & 1u;
            uint c = v >>
        #ifdef ALT
                s1
        #else
                s2
        #endif
                ;
        }
        """
        let out = try XCTUnwrap(rewrite(src))
        let extRange = try XCTUnwrap(out.range(of: "#extension GL_EXT_color_buffer_float : enable\n"))
        let helperRange = try XCTUnwrap(out.range(of: "highp uint ck_sa0(highp uint ck_sa0_p)"))
        let lineRange = try XCTUnwrap(out.range(of: "#line 4\nprecision highp int;"))
        XCTAssertTrue(extRange.upperBound <= helperRange.lowerBound)
        XCTAssertTrue(helperRange.upperBound < lineRange.lowerBound)
        XCTAssertTrue(out.contains("uint a = v >> ck_sa0(s) // trailing line comment\n        ;"))
        XCTAssertTrue(out.contains("uint b = v >> /* inline */ ck_sa0((31u - s)) /* after */ & 1u;"))
        XCTAssertTrue(out.contains("uint c = v >>ck_sa0(\n#ifdef ALT\n        s1\n#else\n        s2\n#endif\n)"), out)
    }

    func testRound3EdgesTextureOffsetLateAliasCommentMacroParamCollisionAndDeepNesting() throws {
        // 1. Late-bound alias `#define M N` before `#define N s & 1u`, comment before `ID/**/(s & 1u)`,
        //    `#define n 1` before `#extension`, and `textureOffset` with `const int K = 1`.
        let src = """
        #version 300 es
        #define n 1
        #extension GL_EXT_color_buffer_float : enable
        #define M N
        #define N s & 1u
        #define ID(x) x
        precision highp float;
        precision highp int;
        const int K = 1;
        uint shadowed(int K) { return v >> K; }
        void main() {
            vec4 t = textureOffset(tex, uv, ivec2(4 >> K));
            uint a = 8u >> M;
            uint b = 8u >> ID/**/(s & 1u);
        }
        """
        let out = try XCTUnwrap(rewrite(src))
        // Parameter uses `ck_sa_p` so `#define n 1` cannot corrupt helper signatures.
        XCTAssertTrue(out.contains("highp uint ck_sa(highp uint ck_sa_p){return ck_sa_p&31u;}"), out)
        // `const int K` keeps textureOffset constant; shadowed parameter `int K` still gets rewritten.
        XCTAssertTrue(out.contains("vec4 t = textureOffset(tex, uv, ivec2(4 >> K));"), out)
        XCTAssertTrue(out.contains("uint shadowed(int K) { return v >> ck_sa(K); }"), out)
        // Late-bound macro alias `M -> N -> s & 1u` expands before wrapping.
        XCTAssertTrue(out.contains("uint a = 8u >> ck_sa(s) & 1u;"), out)
        // Comment between `ID` and `(` still catches the low-precedence argument.
        XCTAssertTrue(out.contains("uint b = 8u >> ID/**/(s & 1u);"), out)

        // 2. Deeply nested `ID(ID(...))` exceeds classify recursion cap cleanly without stack overflow.
        let nested = String(repeating: "ID(", count: 80) + "s" + String(repeating: ")", count: 80)
        let deepSrc = "#version 300 es\n#define ID(x) x\nvoid main() { uint r = v >> \(nested); }\n"
        XCTAssertNil(rewrite(deepSrc))
    }
}

#if canImport(UIKit) && canImport(CanvasNative)
@MainActor
final class CouchGLShaderRewriteNativeTests: XCTestCase {
    override func tearDown() {
        couch_gl_set_mask_right_shift_override(-1)
        super.tearDown()
    }

    /// With the A8 rewrite forced on, rewritten shaders compile and compute exact shift results
    /// (including const expressions, local array dimensions, conditional #extension + precision blocks,
    /// macro ordering, and identity macros), `getShaderSource` returns the original source unchanged,
    /// and compile errors still report the original source line number via `#line`.
    func testRewrittenShaderCompilesPreservesGetShaderSourceAndLineNumbers() throws {
        let surface = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false))
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        surface.mount(in: host)
        let ctx = JSContext()!
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, exc in exceptions.append(exc?.toString() ?? "unknown") }
        surface.install(into: ctx)
        try XCTSkipIf(surface.activeVersion != .webgl2, "CanvasNative could not create a WebGL2 context here")

        #if targetEnvironment(simulator)
        XCTAssertFalse(couch_gl_mask_right_shift_active())
        #endif

        couch_gl_set_mask_right_shift_override(1)
        XCTAssertTrue(couch_gl_mask_right_shift_active())

        let got = try XCTUnwrap(ctx.evaluateScript("""
        (function() {
          const vs = `#version 300 es
        void main() {
          vec2 p = vec2(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0);
          gl_Position = vec4(p, 0.0, 1.0);
        }`;
          const fs = `#version 300 es
        #ifdef NONEXISTENT_EXT
        #extension NONEXISTENT_EXT : warn
        precision highp float;
        #endif
        precision highp float;
        precision highp int;
        const int K = 1;
        const uint CG = 8u >> (uint(K) + 1u);
        uint beforeMacro(uint x, uint N) { return x >> N; }
        #define N s & 1u
        #define ID(x) x
        uniform uint v;
        uniform uint s;
        out vec4 o;
        void main() {
          const uint CL = 8u >> (1u + 1u);
          int arr[8 >> K];
          arr[0] = int(beforeMacro(v, 31u - s) & 1u);
          uint a = (v >> (31u - s)) & 1u;
          uint b = v; b >>= 31u - s; b &= 1u;
          uvec2 c = (uvec2(v, ~v) >> uvec2(31u - s)) & 1u;
          ivec3 d = (ivec3(int(v)) >> (31 - int(s))) & 1;
          uint m1 = 8u >> N;            // (8u >> s) & 1u -> 0u for s=0,2
          uint m2 = 8u >> ID(s & 1u);   // (8u >> s) & 1u -> 0u for s=0,2
          bool macroOk = (m1 == 0u && m2 == 0u && CG == 2u && CL == 2u && arr[0] == int(a));
          o = vec4(a == 1u ? 1.0 : (macroOk ? 0.5 : 0.0),
                   b == 1u ? 1.0 : 0.0,
                   c.x == 1u && c.y == 0u ? 1.0 : 0.0,
                   d.z == 1 ? 1.0 : 0.0);
        }`;
          const p = gl.createProgram();
          const vsh = gl.createShader(gl.VERTEX_SHADER);
          gl.shaderSource(vsh, vs); gl.compileShader(vsh);
          const fsh = gl.createShader(gl.FRAGMENT_SHADER);
          gl.shaderSource(fsh, fs); gl.compileShader(fsh);
          const fsOk = gl.getShaderParameter(fsh, gl.COMPILE_STATUS);
          const fsLog = gl.getShaderInfoLog(fsh) || '';
          const roundTripSame = gl.getShaderSource(fsh) === fs;
          gl.attachShader(p, vsh); gl.attachShader(p, fsh); gl.linkProgram(p);
          const linkOk = gl.getProgramParameter(p, gl.LINK_STATUS);
          gl.useProgram(p);
          gl.bindVertexArray(gl.createVertexArray());
          gl.viewport(0, 0, 16, 16);
          gl.uniform1ui(gl.getUniformLocation(p, 'v'), 0xDEADBEEF);
          gl.uniform1ui(gl.getUniformLocation(p, 's'), 0); // bit 31 = 1, d.z = 1
          gl.drawArrays(gl.TRIANGLES, 0, 3);
          const px1 = new Uint8Array(4);
          gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px1);
          gl.uniform1ui(gl.getUniformLocation(p, 's'), 2); // bit 29 = 0, d.z = 0, macroOk = true -> r = 128
          gl.drawArrays(gl.TRIANGLES, 0, 3);
          const px0 = new Uint8Array(4);
          gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px0);

          // Line-number check: error on line 6 after a variable right shift on line 5.
          const bad = `#version 300 es
        precision highp float; precision highp int;
        uniform uint v; uniform uint s;
        out vec4 o;
        void main() { uint x = v >> s;
          o = vec4(missingThing);
        }`;
          const bsh = gl.createShader(gl.FRAGMENT_SHADER);
          gl.shaderSource(bsh, bad); gl.compileShader(bsh);
          const badOk = gl.getShaderParameter(bsh, gl.COMPILE_STATUS);
          const badLog = gl.getShaderInfoLog(bsh) || '';
          const badSame = gl.getShaderSource(bsh) === bad;

          return JSON.stringify({
            fsOk, fsLog, roundTripSame, linkOk,
            px1: Array.from(px1), px0: Array.from(px0),
            badOk, badLog, badSame, err: gl.getError()
          });
        })()
        """)?.toString())
        XCTAssertEqual(exceptions, [])
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(got.utf8)) as? [String: Any], got)
        XCTAssertEqual(data["fsOk"] as? Bool, true, got)
        XCTAssertEqual(data["linkOk"] as? Bool, true, got)
        XCTAssertEqual(data["roundTripSame"] as? Bool, true, got)
        XCTAssertEqual(data["px1"] as? [Int], [255, 255, 255, 255], got)
        XCTAssertEqual(data["px0"] as? [Int], [128, 0, 0, 0], got)
        XCTAssertEqual(data["badOk"] as? Bool, false, got)
        XCTAssertEqual(data["badSame"] as? Bool, true, got)
        XCTAssertEqual(data["err"] as? Int, 0, got)
        let badLog = (data["badLog"] as? String) ?? ""
        XCTAssertTrue(badLog.contains(":6:") || badLog.contains(": 6"), "expected error on line 6, got: \(badLog)")
        withExtendedLifetime((surface, host)) {}
    }
}
#endif
