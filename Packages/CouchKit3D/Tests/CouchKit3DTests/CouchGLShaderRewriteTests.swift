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

    func testCommaSeparatedConstDeclarationsAndShadowing() throws {
        // 1. Constant-only shader using comma-separated `const` declarators needs no rewrite.
        XCTAssertNil(rewrite("""
        #version 300 es
        precision highp float;
        precision highp int;
        uniform sampler2D tex;
        in vec2 uv;
        out vec4 o;
        const int GA = 1, GB = 2, GC = 4 >> GB;
        const ivec2 GV1 = ivec2(1, 2), GV2 = ivec2(1, 2);
        void main() {
            const int LA = 1, LB = 2, LC = 3;
            vec4 a = textureOffset(tex, uv, ivec2(4 >> GB, 8 >> GA));
            vec4 b = textureOffset(tex, uv, ivec2(4 >> LB, 8 >> LC));
            vec4 c = textureOffset(tex, uv, ivec2(8, 16) >> GV2);
            o = a + b + c;
        }
        """))

        // 2. Mixed constant shifts (comma-separated consts, 3+ declarators, constructor commas,
        //    array-sized const declarators) alongside runtime shifts and non-const comma declarations.
        let src = """
        #version 300 es
        precision highp float;
        precision highp int;
        uniform sampler2D tex;
        uniform int ux, uy;
        const int A = 1, B = 2, C = 3;
        const ivec2 V1 = ivec2(1, 2), V2 = ivec2(3, 4);
        const int ARR_A = 1, ARR_B[2] = int[2](1, 2), ARR_C = 3;
        const int[2] TARR1 = int[2](1, 2), TARR2 = int[2](3, 4);
        const int DIM_A = 1, DIM_B[8 >> DIM_A] = int[4](1, 2, 3, 4), DIM_C = 2;
        const int REL_A[1 <= 2 ? 2 : 1] = int[2](1, 2), REL_B = 1;
        uint paramShadow(int B, const int C) { return (v >> B) + (v >> C) + uint(4 >> A); }
        void main() {
            const int LA = 1, LB = 2, LC = 4 >> LB, LD = 8 >> int(1.0);
            const int[2] LTARR1 = int[2](1, 2), LTARR2 = int[2](4 >> int(1.0), 8 >> LB);
            const ivec2 LV1 = ivec2(max(1, 2), min(3, 4)), LV2 = ivec2(1, 2);
            vec4 t1 = textureOffset(tex, uv, ivec2(4 >> B, 8 >> A));
            vec4 t2 = textureOffset(tex, uv, ivec2(4 >> C, 8 >> LC));
            vec4 t3 = textureOffset(tex, uv, ivec2(16, 32) >> V2);
            vec4 t4 = textureOffset(tex, uv, ivec2(16, 32) >> LV2);
            vec4 t5 = textureOffset(tex, uv, ivec2(4 >> ARR_C, 8 >> DIM_C));
            vec4 t6 = textureOffset(tex, uv, ivec2(4 >> REL_B, 8 >> LB));
            int a = 1, b = 2;
            int r1 = x >> a;
            int r2 = x >> b;
            int c = x >> s1, d = y >> s2;
            int r3 = x >> d;
            a = 1, b = 2;
            int r4 = x >> b;
            {
                int A = 1, B = 2;
                int sA = x >> A;
                int sB = x >> B;
            }
            vec4 tAfter = textureOffset(tex, uv, ivec2(4 >> B, 8 >> A));
            int rUx = x >> ux;
            int rUy = x >> uy;
            {
                const int ux = 1, uy = 2;
                vec4 tConstShadow = textureOffset(tex, uv, ivec2(4 >> uy, 8 >> ux));
            }
            int rUyAfter = x >> uy;
        }
        """
        let out = try XCTUnwrap(rewrite(src))
        // Function parameters shadow outer comma-declared consts (`B`, `C`), while unshadowed `A` stays const.
        XCTAssertTrue(out.contains("uint paramShadow(int B, const int C) { return (v >> ck_sa(B)) + (v >> ck_sa(C)) + uint(4 >> A); }"), out)
        // Comma-declared consts (2-var, 3-var, constructor commas, array declarators, relational array dim) are never wrapped.
        XCTAssertTrue(out.contains("const int LA = 1, LB = 2, LC = 4 >> LB, LD = 8 >> int(1.0);"), out)
        XCTAssertTrue(out.contains("const int[2] LTARR1 = int[2](1, 2), LTARR2 = int[2](4 >> int(1.0), 8 >> LB);"), out)
        XCTAssertTrue(out.contains("vec4 t1 = textureOffset(tex, uv, ivec2(4 >> B, 8 >> A));"), out)
        XCTAssertTrue(out.contains("vec4 t2 = textureOffset(tex, uv, ivec2(4 >> C, 8 >> LC));"), out)
        XCTAssertTrue(out.contains("vec4 t3 = textureOffset(tex, uv, ivec2(16, 32) >> V2);"), out)
        XCTAssertTrue(out.contains("vec4 t4 = textureOffset(tex, uv, ivec2(16, 32) >> LV2);"), out)
        XCTAssertTrue(out.contains("vec4 t5 = textureOffset(tex, uv, ivec2(4 >> ARR_C, 8 >> DIM_C));"), out)
        XCTAssertTrue(out.contains("vec4 t6 = textureOffset(tex, uv, ivec2(4 >> REL_B, 8 >> LB));"), out)
        // Non-const comma declarations and comma expressions MUST still be rewritten.
        XCTAssertTrue(out.contains("int r1 = x >> ck_sa(a);"), out)
        XCTAssertTrue(out.contains("int r2 = x >> ck_sa(b);"), out)
        XCTAssertTrue(out.contains("int c = x >> ck_sa(s1), d = y >> ck_sa(s2);"), out)
        XCTAssertTrue(out.contains("int r3 = x >> ck_sa(d);"), out)
        XCTAssertTrue(out.contains("int r4 = x >> ck_sa(b);"), out)
        // Local non-const comma declaration shadows outer comma-declared const only inside the inner block.
        XCTAssertTrue(out.contains("int sA = x >> ck_sa(A);"), out)
        XCTAssertTrue(out.contains("int sB = x >> ck_sa(B);"), out)
        XCTAssertTrue(out.contains("vec4 tAfter = textureOffset(tex, uv, ivec2(4 >> B, 8 >> A));"), out)
        // Local comma-declared const shadows outer non-const only inside the inner block.
        XCTAssertTrue(out.contains("int rUx = x >> ck_sa(ux);"), out)
        XCTAssertTrue(out.contains("int rUy = x >> ck_sa(uy);"), out)
        XCTAssertTrue(out.contains("vec4 tConstShadow = textureOffset(tex, uv, ivec2(4 >> uy, 8 >> ux));"), out)
        XCTAssertTrue(out.contains("int rUyAfter = x >> ck_sa(uy);"), out)
    }

    func testForLoopScopingCommentsBeforeFuncParenParenArrayDimsAndInlineStructs() throws {
        // 1. Constant-only shader with parenthesized type-level array dims and inline const struct needs no rewrite.
        XCTAssertNil(rewrite("""
        #version 300 es
        precision highp int;
        const int[(2)] GA = int[2](1, 2), GB = int[2](8 >> int(1.0), 4);
        const int[((1 + 1))] GC = int[2](1, 2), GD = int[2](8 >> int(1.0), 4);
        const struct GS { int a; } gs1 = GS(1), gs2 = GS(8 >> int(1.0));
        void main() {
            const int[(2)] LA = int[2](1, 2), LB = int[2](8 >> int(1.0), 4);
            const int[((1 + 1))] LC = int[2](1, 2), LD = int[2](8 >> int(1.0), 4);
            const struct LS { int a; } ls1 = LS(1), ls2 = LS(8 >> int(1.0));
            const struct LT { int a; }[(2)] lt1 = LT[2](LT(1), LT(2)), lt2 = LT[2](LT(8 >> int(1.0)), LT(4));
            int s = GA[0] + GB[0] + GC[0] + GD[0] + LA[0] + LB[0] + LC[0] + LD[0] + gs2.a + ls2.a + lt2[0].a;
        }
        """))

        // 2. For-loop scoping (braced, single-statement, empty, nested, if/else, non-const shadowing outer const).
        let forSrc = """
        #version 300 es
        precision highp int;
        uniform int B, uA, uB, cond;
        const int OK = 1, OB = 2;
        void main() {
            int x = 0;
            for (const int A = 1, B = 2; false;) {
                int inBraced = 8 >> B;
            }
            int afterBraced = 8 >> B;

            for (const int A = 1, B = 2; false;)
                x = 8 >> B;
            int afterSingle = 8 >> B;

            for (const int A = 1, B = 2; false;);
            int afterEmpty = 8 >> B;

            for (const int B = 2; false;)
                (x = 8 >> B);
            int afterParenStmt = 8 >> B;

            for (const int uA = 1; false;)
                for (const int uB = 2; false;)
                    x = (8 >> uA) + (8 >> uB);
            int afterNestedSingle = (8 >> uA) + (8 >> uB);

            for (const int uA = 1; false;) {
                for (const int uB = 2; false;) {
                    x = (8 >> uA) + (8 >> uB);
                }
                int midNested = (8 >> uA) + (8 >> uB);
            }
            int afterNestedBraced = (8 >> uA) + (8 >> uB);

            for (const int uA = 1; false;)
                for (const int uB = 2; false;) {
                    x = (8 >> uA) + (8 >> uB);
                }
            int afterBracedInUnbraced = (8 >> uA) + (8 >> uB);

            for (const int B = 2; false;)
                if (cond != 0)
                    x = 8 >> B;
                else
                    x = 16 >> B;
            int afterIfElse = 8 >> B;

            for (int OB = 0, OK = 1; (8 >> OB) > 0; OB++) {
                int shadowBraced = (8 >> OB) + (8 >> OK);
            }
            int afterNonConstBraced = (8 >> OB) + (8 >> OK);

            for (int OB = 0; false;)
                x = 8 >> OB;
            int afterNonConstSingle = 8 >> OB;
        }
        """
        let forOut = try XCTUnwrap(rewrite(forSrc))
        XCTAssertTrue(forOut.contains("int inBraced = 8 >> B;"), forOut)
        XCTAssertTrue(forOut.contains("int afterBraced = 8 >> ck_sa(B);"), forOut)
        XCTAssertTrue(forOut.contains("x = 8 >> B;\n    int afterSingle = 8 >> ck_sa(B);"), forOut)
        XCTAssertTrue(forOut.contains("int afterEmpty = 8 >> ck_sa(B);"), forOut)
        XCTAssertTrue(forOut.contains("(x = 8 >> B);\n    int afterParenStmt = 8 >> ck_sa(B);"), forOut)
        XCTAssertTrue(forOut.contains("x = (8 >> uA) + (8 >> uB);\n    int afterNestedSingle = (8 >> ck_sa(uA)) + (8 >> ck_sa(uB));"), forOut)
        XCTAssertTrue(forOut.contains("int midNested = (8 >> uA) + (8 >> ck_sa(uB));"), forOut)
        XCTAssertTrue(forOut.contains("int afterNestedBraced = (8 >> ck_sa(uA)) + (8 >> ck_sa(uB));"), forOut)
        XCTAssertTrue(forOut.contains("int afterBracedInUnbraced = (8 >> ck_sa(uA)) + (8 >> ck_sa(uB));"), forOut)
        XCTAssertTrue(forOut.contains("if (cond != 0)\n            x = 8 >> B;\n        else\n            x = 16 >> B;\n    int afterIfElse = 8 >> ck_sa(B);"), forOut)
        XCTAssertTrue(forOut.contains("for (int OB = 0, OK = 1; (8 >> ck_sa(OB)) > 0; OB++)"), forOut)
        XCTAssertTrue(forOut.contains("int shadowBraced = (8 >> ck_sa(OB)) + (8 >> ck_sa(OK));"), forOut)
        XCTAssertTrue(forOut.contains("int afterNonConstBraced = (8 >> OB) + (8 >> OK);"), forOut)
        XCTAssertTrue(forOut.contains("x = 8 >> ck_sa(OB);\n    int afterNonConstSingle = 8 >> OB;"), forOut)

        // 3. Comments and newlines before a function's opening `(` still shadow outer consts.
        let funcSrc = """
        #version 300 es
        precision highp int;
        const int A = 1, B = 2;
        int f /* comment */ (int B) { return (8 >> B) + (8 >> A); }
        int g // line comment
        (int B) { return (8 >> B) + (8 >> A); }
        int h /* a */ // b
          /* c */
          (const int A, int B) { return (8 >> A) + (8 >> B); }
        void main() {
            int keepConst = (8 >> A) + (8 >> B);
            int r = f(1) + g(1) + h(1, 2) + keepConst;
        }
        """
        let funcOut = try XCTUnwrap(rewrite(funcSrc))
        XCTAssertTrue(funcOut.contains("int f /* comment */ (int B) { return (8 >> ck_sa(B)) + (8 >> A); }"), funcOut)
        XCTAssertTrue(funcOut.contains("int g // line comment\n(int B) { return (8 >> ck_sa(B)) + (8 >> A); }"), funcOut)
        XCTAssertTrue(funcOut.contains("(const int A, int B) { return (8 >> ck_sa(A)) + (8 >> ck_sa(B)); }"), funcOut)
        XCTAssertTrue(funcOut.contains("int keepConst = (8 >> A) + (8 >> B);"), funcOut)

        // 4. Parenthesized type-level array dimensions & inline struct definitions (const, non-const, anonymous, standalone).
        let declSrc = """
        #version 300 es
        precision highp int;
        uniform int ux, uy;
        const int K = 1, F = 2;
        const int[(2)] GA = int[2](1, 2),
                       GB = int[2](8 >> int(1.0), 4);
        const int[((1 + 1))] GC = int[2](1, 2),
                             GD = int[2](8 >> int(1.0), 4);
        void main() {
            const int[(2)] A = int[2](1, 2),
                           B = int[2](8 >> int(1.0), 4);
            const int[((1 + 1))] C = int[2](1, 2),
                                 D = int[2](8 >> int(1.0), 4);
            const struct S { int F; } s1 = S(1), s2 = S(8 >> int(1.0));
            const struct { int F; } a1 = s1, a2 = S(8 >> int(1.0));
            struct T { int F; } t1 = T(8 >> ux), t2 = T(8 >> uy);
            struct U { int F; int arr[8 >> K]; };
            int keepF = 8 >> F;
            int rt = ux >> uy;
        }
        """
        let declOut = try XCTUnwrap(rewrite(declSrc))
        XCTAssertTrue(declOut.contains("B = int[2](8 >> int(1.0), 4);"), declOut)
        XCTAssertTrue(declOut.contains("D = int[2](8 >> int(1.0), 4);"), declOut)
        XCTAssertTrue(declOut.contains("const struct S { int F; } s1 = S(1), s2 = S(8 >> int(1.0));"), declOut)
        XCTAssertTrue(declOut.contains("const struct { int F; } a1 = s1, a2 = S(8 >> int(1.0));"), declOut)
        XCTAssertTrue(declOut.contains("struct T { int F; } t1 = T(8 >> ck_sa(ux)), t2 = T(8 >> ck_sa(uy));"), declOut)
        XCTAssertTrue(declOut.contains("struct U { int F; int arr[8 >> K]; };"), declOut)
        XCTAssertTrue(declOut.contains("int keepF = 8 >> F;"), declOut)
        XCTAssertTrue(declOut.contains("int rt = ux >> ck_sa(uy);"), declOut)
    }

    func testUnbracedIfElseDoScopingStmtStackOverflowBailoutAndPreprocessorBeforeElse() throws {
        // 1. Unbraced if/else/do/while bodies get their own scopeDepth (GLSL ES 3.00 §6.3) so const
        //    declarations inside a single-statement body cannot leak into sibling branches, the
        //    `do ... while` condition, or subsequent statements; braced forms still work identically.
        let unbracedSrc = """
        #version 300 es
        precision highp int;
        uniform int B, c;
        const int K = 1;
        void main() {
            int x = 0;
            for (;;)
                if (c != 0) const int B = 1;
                else x = 8 >> B;

            if (c != 0) const int B = 1;
            else x = 16 >> B;

            if (c != 0) const int B = 1;
            int afterIfOnly = 8 >> B;

            if (c != 0) x = 1;
            else const int B = 1;
            int afterElseOnly = 8 >> B;

            do const int B = 1; while ((8 >> B) > 0);
            int afterDo = 8 >> B;

            while (c != 0) const int B = 1;
            int afterWhile = 8 >> B;

            if (c != 0) int K = 2;
            else x = 8 >> K;

            for (const int A = 1; false;)
                if (c != 0) const int B = 2;
                else x = (8 >> A) + (8 >> B);
            int afterForIf = (8 >> B);

            if (c != 0) { const int B = 1; } else { x = 32 >> B; }
            do { const int B = 1; } while ((64 >> B) > 0);
            int afterBraced = 8 >> B;
        }
        """
        let unbracedOut = try XCTUnwrap(rewrite(unbracedSrc))
        XCTAssertTrue(unbracedOut.contains("if (c != 0) const int B = 1;\n        else x = 8 >> ck_sa(B);"), unbracedOut)
        XCTAssertTrue(unbracedOut.contains("if (c != 0) const int B = 1;\n    else x = 16 >> ck_sa(B);"), unbracedOut)
        XCTAssertTrue(unbracedOut.contains("int afterIfOnly = 8 >> ck_sa(B);"), unbracedOut)
        XCTAssertTrue(unbracedOut.contains("int afterElseOnly = 8 >> ck_sa(B);"), unbracedOut)
        XCTAssertTrue(unbracedOut.contains("do const int B = 1; while ((8 >> ck_sa(B)) > 0);"), unbracedOut)
        XCTAssertTrue(unbracedOut.contains("int afterDo = 8 >> ck_sa(B);"), unbracedOut)
        XCTAssertTrue(unbracedOut.contains("int afterWhile = 8 >> ck_sa(B);"), unbracedOut)
        // Non-const `int K = 2;` in unbraced `then` branch must not shadow outer `const int K` in `else`.
        XCTAssertTrue(unbracedOut.contains("if (c != 0) int K = 2;\n    else x = 8 >> K;"), unbracedOut)
        // Outer `for (const int A = 1; ...)` stays const in `else`, while `then`'s `const int B = 2` is popped.
        XCTAssertTrue(unbracedOut.contains("else x = (8 >> A) + (8 >> ck_sa(B));"), unbracedOut)
        XCTAssertTrue(unbracedOut.contains("int afterForIf = (8 >> ck_sa(B));"), unbracedOut)
        // Braced `if`/`else` and `do ... while` remain intact without double-popping or leaking.
        XCTAssertTrue(unbracedOut.contains("if (c != 0) { const int B = 1; } else { x = 32 >> ck_sa(B); }"), unbracedOut)
        XCTAssertTrue(unbracedOut.contains("do { const int B = 1; } while ((64 >> ck_sa(B)) > 0);"), unbracedOut)
        XCTAssertTrue(unbracedOut.contains("int afterBraced = 8 >> ck_sa(B);"), unbracedOut)

        // 2. Statement-stack exhaustion (>64 deeply nested unbraced control-flow statements) bails out
        //    conservatively to NULL instead of silently corrupting scope tracking or crashing, even
        //    when an earlier shift was already rewritten; exact limit (64) still rewrites cleanly.
        let exactLimitSrc = """
        #version 300 es
        precision highp int;
        uniform int B, c;
        void main() {
            int x = 0;
            \(String(repeating: "if (c != 0) ", count: 64))x = 8 >> B;
        }
        """
        let exactLimitOut = try XCTUnwrap(rewrite(exactLimitSrc))
        XCTAssertTrue(exactLimitOut.contains("x = 8 >> ck_sa(B);"), exactLimitOut)

        let deepForIf = String(repeating: "for (const int A = 1; false;) ", count: 35) +
            String(repeating: "if (c != 0) ", count: 35) +
            "x = 8 >> B;"
        let deepSrc = """
        #version 300 es
        precision highp int;
        uniform int B, c;
        void main() {
            int x = 8 >> B;
            \(deepForIf)
            int after = 8 >> B;
        }
        """
        XCTAssertNil(rewrite(deepSrc))

        let exactOverflowSrc = """
        #version 300 es
        precision highp int;
        uniform int B, c;
        void main() {
            int x = 8 >> B;
            \(String(repeating: "if (c != 0) ", count: 65))x = 8 >> B;
        }
        """
        XCTAssertNil(rewrite(exactOverflowSrc))

        // Flat >64-branch `else if` chains reuse the tail `else` frame and still rewrite cleanly.
        var elseIfChain = "if (c == 0) x = 8 >> B;\n"
        for idx in 1...70 {
            elseIfChain += "    else if (c == \(idx)) x = 8 >> B;\n"
        }
        elseIfChain += "    else x = 16 >> B;"
        let flatChainSrc = """
        #version 300 es
        precision highp int;
        uniform int B, c;
        void main() {
            int x = 0;
            \(elseIfChain)
        }
        """
        let flatChainOut = try XCTUnwrap(rewrite(flatChainSrc))
        XCTAssertTrue(flatChainOut.contains("else if (c == 70) x = 8 >> ck_sa(B);"), flatChainOut)
        XCTAssertTrue(flatChainOut.contains("else x = 16 >> ck_sa(B);"), flatChainOut)

        // 3. Preprocessor directives (including `#line` and backslash-continued `#define`) between
        //    `then` branch and `else` do not prematurely close an enclosing `for`.
        let ppElseSrc = """
        #version 300 es
        precision highp int;
        uniform int B, c;
        void main() {
            int x = 0;
            for (const int B = 2; false;)
                if (c != 0) x = 1;
        #line 10
                else x = 8 >> B;
            int afterLineElse = 8 >> B;

            for (const int B = 2; false;)
                if (c != 0) { x = 1; }
        #define PP_CONT \\
            1
        #line 20
                else x = 16 >> B;
            int afterContElse = 8 >> B;

            if (c != 0) const int B = 1;
        #line 30
            else x = 32 >> B;
        }
        """
        let ppElseOut = try XCTUnwrap(rewrite(ppElseSrc))
        XCTAssertTrue(ppElseOut.contains("#line 10\n        else x = 8 >> B;\n    int afterLineElse = 8 >> ck_sa(B);"), ppElseOut)
        XCTAssertTrue(ppElseOut.contains("#line 20\n        else x = 16 >> B;\n    int afterContElse = 8 >> ck_sa(B);"), ppElseOut)
        XCTAssertTrue(ppElseOut.contains("#line 30\n    else x = 32 >> ck_sa(B);"), ppElseOut)

        // 4. Conditional preprocessor directives (`#if`/`#ifdef`/`#ifndef`/`#elif`/`#else`/`#endif`,
        //    including with intervening block comments like `#/**/if 0`) must stop `else` lookahead so
        //    a disabled `else` never swallows the following `const` decl, while allowlisted
        //    non-conditional directives like `#/**/line 10` still allow `else` lookahead.
        let condPpElseSrc = """
        #version 300 es
        precision highp float;
        precision highp int;
        uniform sampler2D tex;
        uniform vec2 uv;
        uniform int r, B, c;
        out vec4 o;
        void main() {
            int rt = 8 >> r;
            if (true) {}
        #if 0
            else
        #endif
            const int K = 1;
            vec4 t = textureOffset(tex, uv, ivec2(8 >> K));
            if (true) {}
        #/**/if 0
            else
        #endif
            const int K2 = 1;
            vec4 t2 = textureOffset(tex, uv, ivec2(8 >> K2));
            int x = 0;
            for (const int B = 2; false;)
                if (c != 0) x = 1;
        #/**/line 10
                else x = 8 >> B;
            int afterCommentLineElse = 8 >> B;
            o = t + t2 + vec4(float(rt + x + afterCommentLineElse));
        }
        """
        let condPpElseOut = try XCTUnwrap(rewrite(condPpElseSrc))
        XCTAssertTrue(condPpElseOut.contains("int rt = 8 >> ck_sa(r);"), condPpElseOut)
        XCTAssertTrue(condPpElseOut.contains("vec4 t = textureOffset(tex, uv, ivec2(8 >> K));"), condPpElseOut)
        XCTAssertTrue(condPpElseOut.contains("vec4 t2 = textureOffset(tex, uv, ivec2(8 >> K2));"), condPpElseOut)
        XCTAssertTrue(condPpElseOut.contains("#/**/line 10\n        else x = 8 >> B;\n    int afterCommentLineElse = 8 >> ck_sa(B);"), condPpElseOut)

        // 5. Form-feed (`\f`) and vertical-tab (`\v`) whitespace between `if (c)` and `{}`
        //    must not enter `STMT_BODY_SIMPLE` and swallow the following `const` declaration.
        let wsControlSrc = "#version 300 es\nprecision highp int;\nuniform int c, r;\nvoid main() {\n    int rt = 8 >> r;\n    if (c != 0)\u{000C}{}\n    const int K = 1;\n    int a = 8 >> K;\n    if (c != 0)\u{000B}{}\n    const int M = 2;\n    int b = 8 >> M;\n}\n"
        let wsControlOut = try XCTUnwrap(rewrite(wsControlSrc))
        XCTAssertTrue(wsControlOut.contains("int rt = 8 >> ck_sa(r);"), wsControlOut)
        XCTAssertTrue(wsControlOut.contains("int a = 8 >> K;"), wsControlOut)
        XCTAssertTrue(wsControlOut.contains("int b = 8 >> M;"), wsControlOut)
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
        const int CA = 1, CB = 2, CC = 4 >> CB;
        const ivec2 CV1 = ivec2(1, 2), CV2 = ivec2(0, 1);
        const uint CG = 8u >> (uint(K) + 1u);
        uint beforeMacro(uint x, uint N) { return x >> N; }
        int commentParen /* c */ (int CB) { return 8 >> CB; }
        int newlineParen // c
        (int CB) { return 8 >> CB; }
        #define N s & 1u
        #define ID(x) x
        uniform sampler2D uTex;
        uniform uint v;
        uniform uint s;
        out vec4 o;
        void main() {
          const uint CL = 8u >> (1u + 1u);
          const int[(2)] PA = int[2](1, 2), PB = int[2](8 >> int(1.0), 4);
          const struct S { int a; } s1 = S(1), s2 = S(8 >> int(1.0));
          int loopSum = 0;
          for (const int LA = 1, LB = 2; false;) { loopSum += 8 >> LB; }
          for (const int LA = 1, LB = 2; false;) loopSum += 8 >> LB;
          int unbracedRes = 0;
          if (s > 100u) const uint s = 1u; else unbracedRes += int(8u >> s);
          do const uint s = 1u; while ((8u >> s) > 100u);
          for (const int LB = 2; false;)
            if (s > 100u) unbracedRes += 1;
        #line 100
            else unbracedRes += 8 >> LB;
          int arr[8 >> K];
          arr[0] = int(beforeMacro(v, 31u - s) & 1u);
          uint a = (v >> (31u - s)) & 1u;
          uint b = v; b >>= 31u - s; b &= 1u;
          uvec2 c = (uvec2(v, ~v) >> uvec2(31u - s)) & 1u;
          ivec3 d = (ivec3(int(v)) >> (31 - int(s))) & 1;
          uint m1 = 8u >> N;            // (8u >> s) & 1u -> 0u for s=0,2
          uint m2 = 8u >> ID(s & 1u);   // (8u >> s) & 1u -> 0u for s=0,2
          vec4 to1 = textureOffset(uTex, vec2(0.5), ivec2(4 >> CB, 8 >> CC));
          vec4 to2 = textureOffset(uTex, vec2(0.5), ivec2(4, 4) >> CV2);
          bool extraOk = (PA[1] == 2 && PB[0] == 4 && s1.a == 1 && s2.a == 4 && loopSum == 0 && unbracedRes == 2 && commentParen(1) == 4 && newlineParen(1) == 4);
          bool macroOk = (extraOk && m1 == 0u && m2 == 0u && CG == 2u && CL == 2u && arr[0] == int(a) && to1.a >= 0.0 && to2.a >= 0.0);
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
