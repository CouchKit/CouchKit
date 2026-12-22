import XCTest
import JavaScriptCore
@testable import CouchKitTypeScript

final class CouchTypeScriptStripperTests: XCTestCase {
    private func evalStripped(_ ts: String, file: StaticString = #filePath, line: UInt = #line) throws -> JSValue {
        let url = URL(fileURLWithPath: "/tmp/test-game.ts")
        let js = try CouchTypeScriptStripper.validateAndStrip(source: ts, url: url)
        let ctx = JSContext()!
        var caught: String? = nil
        ctx.exceptionHandler = { _, exc in
            let l = exc?.objectForKeyedSubscript("line")?.toInt32() ?? 0
            caught = "\(exc?.toString() ?? "unknown") at line \(l)"
        }
        let val = ctx.evaluateScript(js, withSourceURL: url)
        if let err = caught {
            XCTFail("JS exception after stripping: \(err)\n--- Stripped JS ---\n\(js)", file: file, line: line)
        }
        return val!
    }

    func testStripsInterfacesTypesAnnotationsAndExecutes() throws {
        let ts = """
        /// <reference path="couchkit.d.ts" />
        export {};

        type Phase =
          | 'lobby'
          | 'play'
          | 'over';

        interface Player {
          readonly id: number;
          name: string;
          x: number;
          y: number;
          meta?: { score: number };
        }

        declare const __UNUSED_AMBIENT__: number;
        import type { Foo } from './types';
        export type { Player };

        const PALETTE = ['#7cf0c8', '#5cb8ff'] as const;
        const cfg = { maxPlayers: 4, phase: 'play' as Phase } satisfies { maxPlayers: number; phase: Phase };

        function add<T extends number>(a: T, b: number = 10, opt?: string): number {
          return a + b + (opt ? opt.length : 0);
        }

        const double = (n: number): number => n * 2;
        const identity = <T,>(x: T): T => x;

        const scores = new Map<string, number>();
        scores.set('ada', add<number>(5, 7));

        const p: Player = { id: 1, name: 'Ada', x: 10, y: 20 };
        const got: number = scores.get('ada')!;
        double(identity<number>(got)) + cfg.maxPlayers + PALETTE.length + p.x;
        """

        let result = try evalStripped(ts)
        XCTAssertEqual(result.toInt32(), 40) // double(12)=24 + 4 + 2 + 10 = 40
    }

    func testPreservesComparisonsTernariesRegexAndTemplates() throws {
        let ts = """
        const a: number = 3;
        const b: number = 9;
        const c: number = 12;
        const d: number = 4;
        const cmp: boolean = a < b && c > (d + 1);
        const tern: string = cmp ? ('A♠') : ('K♥');
        const obj = { type: 'joystick', interface: 7, as: 2, enum: 5 };
        const re = /score:\\s*\\d+/i;
        const msg = `card: ${tern as string} score: ${(obj.interface + obj.as) as number}`;
        const ok = re.test(msg) && (100 / 4 / 5 === 5);
        ok ? msg : 'fail';
        """

        let result = try evalStripped(ts)
        XCTAssertEqual(result.toString(), "card: A♠ score: 9")
    }

    func testStripsClassesOverloadsCatchAndThisParam() throws {
        let ts = """
        interface Drawable {
          value(): number;
        }

        abstract class Base<T> {
          abstract value(): T;
        }

        class Counter extends Base<number> implements Drawable {
          public count: number = 0;
          private readonly step: number = 2;
          declare phantom: string;

          constructor(start: number) {
            super();
            this.count = start;
          }

          public bump(delta?: number): number {
            this.count += delta ?? this.step;
            return this.count;
          }

          override value(): number {
            return this.count;
          }
        }

        function sum(a: number): number;
        function sum(a: number, b: number): number;
        function sum(a: number, b: number = 0): number {
          return a + b;
        }

        function readTag(this: { tag: number }, extra: number): number {
          return this.tag + extra;
        }

        let caughtMsg = '';
        try {
          throw new Error('boom');
        } catch (err: unknown) {
          caughtMsg = (err as Error).message;
        }

        const c = new Counter(10);
        c.bump();
        c.bump(5);
        c.value() + sum(1, 2) + readTag.call({ tag: 4 }, 6) + (caughtMsg === 'boom' ? 1 : 0);
        """

        let result = try evalStripped(ts)
        XCTAssertEqual(result.toInt32(), 31) // 17 + 3 + 10 + 1
    }

    func testPreservesExactLineNumbersOnRuntimeException() throws {
        let ts = """
        interface Config {
          width: number;
          height: number;
        }
        type Mode =
          | 'easy'
          | 'hard';
        const mode: Mode = 'easy';
        function failNow(m: Mode): never {
          throw new Error('boom-' + m);
        }
        failNow(mode);
        """

        let url = URL(fileURLWithPath: "/tmp/line-check.ts")
        let js = try CouchTypeScriptStripper.validateAndStrip(source: ts, url: url)
        XCTAssertEqual(js.split(separator: "\n", omittingEmptySubsequences: false).count,
                       ts.split(separator: "\n", omittingEmptySubsequences: false).count)

        let ctx = JSContext()!
        var reportedLine: Int32 = 0
        ctx.exceptionHandler = { _, exc in
            reportedLine = exc?.objectForKeyedSubscript("line")?.toInt32() ?? 0
        }
        ctx.evaluateScript(js, withSourceURL: url)
        XCTAssertEqual(reportedLine, 10, "Throw on line 10 of game.ts must report exact line 10 in JSContext")
    }

    func testRejectsNonErasableConstructsWithExactLineAndHint() {
        let cases: [(name: String, src: String, expectedLine: Int, expectedSubstr: String)] = [
            ("enum", "const x = 1;\nenum Mode { A, B }\n", 2, "`enum`"),
            ("const enum", "const enum Flags { One = 1 }\n", 1, "`const enum`"),
            ("namespace", "\n\nnamespace Helpers { export const a = 1; }\n", 3, "`namespace`"),
            ("param property", "class A {\n  constructor(public x: number) {}\n}\n", 2, "parameter property"),
            ("decorator", "@sealed\nclass B {}\n", 1, "decorators"),
            ("runtime import", "import { foo } from './foo';\n", 1, "`import`"),
            ("value export", "export const x = 1;\n", 1, "`export`"),
        ]

        for tc in cases {
            do {
                _ = try CouchTypeScriptStripper.strip(tc.src, filename: "/tmp/game.ts")
                XCTFail("Expected \(tc.name) to be rejected")
            } catch let err as CouchTypeScriptError {
                guard case let .unsupportedSyntax(file, line, _, _, _) = err else {
                    return XCTFail("Unexpected error case for \(tc.name): \(err)")
                }
                XCTAssertEqual(file, "/tmp/game.ts", tc.name)
                XCTAssertEqual(line, tc.expectedLine, tc.name)
                XCTAssertTrue(err.localizedDescription.contains(tc.expectedSubstr),
                              "Expected '\(tc.expectedSubstr)' in '\(err.localizedDescription)'")
                XCTAssertTrue(err.localizedDescription.contains(":\(tc.expectedLine):"),
                              "Expected Xcode file:line:col prefix in '\(err.localizedDescription)'")
            } catch {
                XCTFail("Unexpected error type for \(tc.name): \(error)")
            }
        }
    }

    func testSyntaxErrorsAreNotReportedAsUnsupportedTypeScript() {
        func failure(_ source: String, _ path: String) -> CouchTypeScriptError? {
            do {
                _ = try CouchTypeScriptStripper.validateAndStrip(source: source, url: URL(fileURLWithPath: path))
                return nil
            } catch {
                return error as? CouchTypeScriptError
            }
        }
        let broken = "const ok = 1;\ndraw(ok;\n"
        guard case let .syntaxError(file, line, column, message, hint)? = failure(broken, "/tmp/game.js") else {
            return XCTFail("expected a syntax error")
        }
        XCTAssertEqual(file, "/tmp/game.js")
        XCTAssertEqual(line, 2)
        XCTAssertNil(column, "JavaScriptCore reports no column here, so none is made up")
        XCTAssertTrue(message.hasPrefix("SyntaxError: Unexpected token ';'"), message)
        XCTAssertNil(hint)
        XCTAssertEqual(failure(broken, "/tmp/game.js")?.errorDescription, "/tmp/game.js:2: error: \(message)")

        let typed = failure(broken, "/tmp/game.ts")?.errorDescription ?? ""
        XCTAssertTrue(typed.hasPrefix("/tmp/game.ts:2: error: \(message) If this line is valid TypeScript"), typed)
    }

    func testPrepareScriptPassesThroughJavaScriptUnchanged() throws {
        let js = "const x = 1 + 2;\n"
        let out = try CouchTypeScriptStripper.prepareScript(source: js, url: URL(fileURLWithPath: "/tmp/game.js"))
        XCTAssertEqual(out, js)
    }

    func testRealExamplesStripAndValidateCleanly() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CouchKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
        let examplePaths = [
            "Examples/CouchDotsTS/game.ts",
            "Examples/CouchPoker/game.ts",
            "Examples/CouchWords/game.ts",
            "Examples/CouchSudoku/game.ts",
            "Examples/CouchShowcase/game.ts",
        ]
        for rel in examplePaths {
            let url = repoRoot.appendingPathComponent(rel)
            let src = try String(contentsOf: url, encoding: .utf8)
            let stripped = try CouchTypeScriptStripper.strip(src, filename: url.path)
            XCTAssertEqual(
                stripped.split(separator: "\n", omittingEmptySubsequences: false).count,
                src.split(separator: "\n", omittingEmptySubsequences: false).count,
                "Line count must remain 1:1 for \(rel)"
            )
            try CouchTypeScriptStripper.checkJavaScriptSyntax(stripped, url: url)
        }
    }

    func testStripsChainedPostfixTypeOperators() throws {
        let ts = """
        type Foo = { a: number };

        const c1 = { a: 1 } as const satisfies Foo;
        const c2 = {
          a: 2,
        } as const satisfies Foo;
        const c3 = ({ a: 3 } as unknown) as Foo;
        const c4 = { a: 4 } as unknown as Foo;
        const c5 = { a: 5 } as Foo satisfies Foo;
        const src = { a: 6 };
        const c6 = src! as Foo;
        const c7 = src!! as Foo;
        const c8 = src! satisfies Foo;
        const c9 = src as typeof c3 as Foo;
        const c10 = src as Foo satisfies Foo as Foo;
        const member = { as: 1, satisfies: 2 };
        const as = 9;
        c1.a + c2.a + c3.a + c4.a + c5.a + c6.a + c7.a + c8.a + c9.a + c10.a
          + member.as + member.satisfies + as;
        """
        let result = try evalStripped(ts)
        XCTAssertEqual(result.toInt32(), 1 + 2 + 3 + 4 + 5 + 6 + 6 + 6 + 6 + 6 + 1 + 2 + 9)
    }

    func testStripsAsConstBeforeTypedDeclarationOnNextLine() throws {
        let ts = """
        const palette = ['go'] as const
        const count: number = 2;
        const label = 'x' as const satisfies { length: number };
        palette.length + count + label.length;
        """
        let result = try evalStripped(ts)
        XCTAssertEqual(result.toInt32(), 1 + 2 + 1)
    }

    func testBlankedStatementBeforePrefixBangStaysAStatementBoundary() throws {
        let ts = """
        let ran = 0;
        const flag = false;
        { ran += 1; } type Ignored = number; !flag && (ran += 10);
        const p2 = ['ok'] as const
        type AfterAsi = string; !flag && (ran += 100);
        ran + p2.length;
        """
        let result = try evalStripped(ts)
        XCTAssertEqual(result.toInt32(), 111 + 1)
    }

    func testRejectsComparisonDirectlyAfterCast() {
        for src in ["type F = number; const x = 5;\nx! as F < 3;\nconst y = 1;\n", "type F = number; const x = 5;\nx as F < 3;\n"] {
            XCTAssertThrowsError(try CouchTypeScriptStripper.strip(src, filename: "/tmp/game.ts"), src) { err in
                XCTAssertTrue(err.localizedDescription.contains(":2:"), "\(err)")
                XCTAssertTrue(err.localizedDescription.contains("Parenthesize the cast"), "\(err)")
            }
        }
        XCTAssertNoThrow(try CouchTypeScriptStripper.strip("const x = 5;\n(x! as number) < 3;\n"))
    }

    func testControlHeaderParenIsNotAnExpressionEnd() throws {
        let ts = """
        let hits = 0;
        const as = () => ++hits;
        if (true) !as();
        let ran = 0;
        const flag = false;
        if (true) !flag && (ran = 5);
        while (false) !flag;
        hits + ran;
        """
        XCTAssertEqual(try evalStripped(ts).toInt32(), 6)
    }

    func testErasedStatementKeepsTypeScriptStatementBoundary() throws {
        let ts = """
        const x = 1 as const
        type T = number;
        +2;
        const y = 10
        interface I { a: number }
        -3;
        const z = 100
        declare const d: number;
        [1].length;
        x + y + z;
        """
        XCTAssertEqual(try evalStripped(ts).toInt32(), 111)
    }

    func testRejectsCastsThatWouldSwallowOrJoinCode() {
        let sources = [
            "type F = number; const x = 2;\nx! as F < 5 && 4 > -3;\n",
            "type F = number; const x = 2;\nx as F < 5 && 4 > -3;\n",
            "const x = [3];\nconst y = x! as number[]\n[0].length;\n",
            "const x = [3];\nconst y = x as number[]\n[0].length;\n",
        ]
        for src in sources {
            XCTAssertThrowsError(try CouchTypeScriptStripper.strip(src), src)
        }
        XCTAssertEqual(try? evalStripped("const m = new Map<string, Array<{ a: 1; b: -2 }>>();\nconst v = m as Map<string, Array<{ a: 1; b: -2 }>>;\nconst t = v as unknown as { -readonly [K in 'a']-?: number };\n[v.size, typeof t].join()").toString(), "0,object")
    }

    func testComparisonsAndSplitOperatorsAfterCastsMatchTypeScript() throws {
        XCTAssertEqual(try evalStripped("const x = 2; const a = x! as number < 5, b = 4 > -3; [a, b].join()").toString(), "true,true")
        XCTAssertEqual(try evalStripped("const x = 3; [x as number < 5, 4 > -3].join()").toString(), "true,true")
        XCTAssertEqual(try evalStripped("const x = 3; [x satisfies number < 5, 4 > -3].join()").toString(), "true,true")
        XCTAssertEqual(try evalStripped("const x = 2; const a = x! as 2 < 5, b = 4 > -3; a").toBool(), true)
        XCTAssertEqual(try evalStripped("const x = 2; const a = x! as (number) < 5, b = 4 > -3; a").toBool(), true)
        XCTAssertEqual(try evalStripped("const x: any = () => 7; [x! as number < 5, 4 > (3)].join()").toString(), "false,true")
        XCTAssertEqual(try evalStripped("const x = 3; [x as unknown < 5, x as any < 5, x as string | number < 5].join()").toString(), "true,true,true")
        XCTAssertEqual(try evalStripped("const x: any = 3; [x as number[] < 5, x as { a: number } < 5].join()").toString(), "true,true")
        XCTAssertEqual(try evalStripped("type B<T> = number; const x = 2; x as B<1> < 5 && 4 > -3").toBool(), true)
        XCTAssertEqual(try evalStripped("const x = 1; x as number << 2").toInt32(), 4)
        XCTAssertEqual(try evalStripped("type B<T> = number; const x = 1; x as B<1> << 2").toInt32(), 4)
        XCTAssertEqual(try evalStripped("const x = 2; [(x as number) < 5, 4 > -3].join()").toString(), "true,true")

        // Split `>>`, `>>>`, `>=`, `==`, `===` immediately after closing generic type arguments.
        XCTAssertEqual(try evalStripped("type B<T> = number; const x = 8; x as B<B<1>>>>> 1").toInt32(), 4)
        XCTAssertEqual(try evalStripped("type B<T> = number; const x = -8; x as B<B<1>>>>> 1").toDouble(), 2147483644)
        XCTAssertEqual(try evalStripped("type B<T> = number; const x = -8; x satisfies B<B<1>>>>> 1").toDouble(), 2147483644)
        XCTAssertEqual(try evalStripped("type B<T> = number; const x = -8; x as B<B<1>>>> 1").toInt32(), -4)
        XCTAssertEqual(try evalStripped("type B<T> = number; const x = 8; x as B<1>>> 1").toInt32(), 4)
        XCTAssertEqual(try evalStripped("type B<T> = number; const x = -8; x as B<1>>>> 1").toDouble(), 2147483644)
        XCTAssertEqual(try evalStripped("type B<T> = number; const x = -8; x as B<B<B<1>>>>>> 1").toDouble(), 2147483644)
        XCTAssertEqual(try evalStripped("type N<T> = number; const x = 8; x as N<1>> -3").toBool(), true)
        XCTAssertEqual(try evalStripped("type N<T> = number; const x = -8; x as N<1>> -3").toBool(), false)
        XCTAssertEqual(try evalStripped("type N<T> = number; const x = 8; x! as N<1>> -3").toBool(), true)
        XCTAssertEqual(try evalStripped("type N<T> = number; const x = 8; x satisfies N<1>> -3").toBool(), true)
        XCTAssertEqual(try evalStripped("type N<T> = number; const x = 2; [x as N<1>>= -3][0]").toBool(), true)
        XCTAssertEqual(try evalStripped("type N<T> = number; const x = 8; [x as N<N<1>>> 5, x as N<N<1>>>= 8].join()").toString(), "true,true")
        XCTAssertEqual(try evalStripped("type N<T> = number; const x = 8; [x as N<1>== 8, x as N<1>=== 8, x as N<N<1>>=== 8].join()").toString(), "true,true,true")
        XCTAssertEqual(try evalStripped("type N<T> = number; const x: N<1>=2; const y: N<N<1>>=3; const f = (a: N<1>=4) => a; x + y + f()").toInt32(), 9)

        // Invalid or ambiguous cast-followed-by-operator forms must still be rejected loudly.
        let invalidSources = [
            "const x = 3; x as const < 5;",
            "type F = number; const x = 2; [x as F < 5 - 1, 4 > -3]",
            "declare module \"m\" { export const n: number; }\nconst x: any = 3;\nx as typeof import(\"m\") < 5",
            "type N<T> = number; let x = 8; x as N<1>= 5;",
            "type N<T> = number; let x = 8; x as N<1>>>= 1;",
            "type N<T> = number; let x = 8; x as N<1>>>>= 1;",
            "type F = number; const x = 1; x as F << 2;",
            "type F<T> = number; const x = 1, b = 2; x as F << b >> -1;",
        ]
        for src in invalidSources {
            XCTAssertThrowsError(try CouchTypeScriptStripper.strip(src), src)
        }
    }

    func testStatementBlockClosePreservesUnaryBangWhileExpressionsKeepPostfixBang() throws {
        // Statement-ending `}` must never turn a following unary `!` or `as()` call into a postfix TS operator.
        XCTAssertEqual(try evalStripped("let n=0; {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; { n = 1; } !false && ++n; n").toInt32(), 2)
        XCTAssertEqual(try evalStripped("let n=0; if (true) {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; if (false) {} else {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; while (false) {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; do {} while (false) !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; for (let i = 0; i < 0; i++) {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; switch (0) {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; function f() {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; async function f() {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; class C {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; abstract class C {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; try {} catch {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; try {} catch (e: unknown) {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; try {} finally {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; lbl: {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; interface I {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; export {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n=0; const as = () => ++n; {} as(); function f() {} as(); n").toInt32(), 2)
        XCTAssertEqual(try evalStripped("let n=0; n = 1\n{} !false && ++n; n").toInt32(), 2)

        // Expression-ending `}` (object literal, function expression, class expression) keeps postfix `!` and `as`.
        XCTAssertEqual(try evalStripped("const o = {}!; typeof o").toString(), "object")
        XCTAssertEqual(try evalStripped("const o = ({} as any)!; typeof o").toString(), "object")
        XCTAssertEqual(try evalStripped("const o = {}! as { a?: number }; typeof o").toString(), "object")
        XCTAssertEqual(try evalStripped("const o = { m() {} }!; typeof o").toString(), "object")
        XCTAssertEqual(try evalStripped("const f = function() {}!; typeof f").toString(), "function")
        XCTAssertEqual(try evalStripped("const C = class {}!; typeof C").toString(), "function")
        XCTAssertEqual(try evalStripped("let f: any; f = function() {}!; typeof f").toString(), "function")
        XCTAssertEqual(try evalStripped("let C: any; C = class {}!; typeof C").toString(), "function")

        // Newline-separated `!` and inequality operators after postfix `!`.
        XCTAssertEqual(try evalStripped("const a: boolean | null = true; const b = false; let hit = false;\na!\n!b && (hit = true); hit").toBool(), true)
        XCTAssertEqual(try evalStripped("const x: number | null = 1; x! !== 2 && x! != 3 && x!! !== 2 && x!! != 3").toBool(), true)
    }

    func testNestedGenericFunctionTypesWithDoubleOpenAngleAndShifts() throws {
        let ts = """
        type Box<T> = T;
        type F = Box<<T, U>(a: T) => U>;
        const id: Box<<T>(v: T) => T> = (v) => v;
        const nested: Box<Box<<T>(v: T) => T>> = (v) => v;
        const higher: Box<<T>(v: T) => Box<<U>(u: U) => U>> = (_) => (u) => u;
        const constrained: Box<<T extends Array<number>>(v: T) => T> = (v) => v;
        const castId = ((v: any) => v) as Box<<T>(v: T) => T>;
        const tight: Box<<T>(v: T) => T>=(v) => v;
        const run = <Fn>(fn: Fn) => fn;
        const fromCall = run<<T>(v: T) => T>((v) => v);
        const fromDefault = run<<T = number>(v: T) => T>((v) => v);
        const shift = (1 << 2) + ((3 << 1) >> 1);
        id(1) + nested(2) + higher(0)(3) + constrained([4])[0] + castId(5) + tight(6) + fromCall(7) + fromDefault(8) + shift;
        """
        XCTAssertEqual(try evalStripped(ts).toInt32(), 1 + 2 + 3 + 4 + 5 + 6 + 7 + 8 + 7)
    }

    func testGenericCallAfterNonNullAssertionPreservesComparisons() throws {
        let ts = """
        type Box<T> = T;
        const f: (<T>(x: T) => T) | null = (x) => x;
        const obj: { f?: <T, U>(a: T, b: U) => [T, U] } = { f: (a, b) => [a, b] };
        const arr: Array<(<T>(x: T) => T) | null> = [(x) => x];
        class Holder<T> {
          v: T;
          constructor(v: T) { this.v = v; }
        }
        const Ctor: (typeof Holder) | null = Holder;
        const tag: (<T>(s: TemplateStringsArray, v: T) => string) | null = (s, v) => s[0] + v;

        const r1 = f!<number>(10);
        const r2 = f!!<number>(20);
        const r3 = obj.f!<number, string>(1, 'ok');
        const r4 = new Ctor!<number>(7).v;
        const r5 = arr[0]!<number>(9);
        const r6 = (f as any)!<number>(13);
        const r7 = f!<Box<Array<number>>>([1, 2, 3]).length;
        const r8 = f!<<T>(v: T) => T>((v) => v)(5);
        const r9 = tag!<number>`v=${9}`;
        const r10 = f?.<number>(4);
        const r11 = f!<number>?.(6);
        const r12 = f!<-1>(-1);

        const x: number | null = 3;
        const y = 5;
        const a: number | null = 1;
        const b = 2, c = 4, d = 3, e = 9;
        const cmp1 = x! < y;
        const cmp2 = x! < (y);
        const cmp3 = a! < b && c > d;
        const cmp4 = a! < b && c > (d);
        const cmp5 = [a! < 5 - 1, 4 > (3)];
        const cmp6 = a! < b ? c > (d) : e;
        const cmp7 = [a! < !false, 4 > (3)];

        JSON.stringify([
          r1, r2, r3, r4, r5, r6, r7, r8, r9, r10, r11, r12,
          cmp1, cmp2, cmp3, cmp4, cmp5, cmp6, cmp7
        ]);
        """
        XCTAssertEqual(
            try evalStripped(ts).toString(),
            #"[10,20,[1,"ok"],7,9,13,3,5,"v=9",4,6,-1,true,true,true,true,[true,true],true,[false,true]]"#
        )
    }

    func testTypeQueriesAndObjectLiteralAssertionsStayAccepted() throws {
        XCTAssertEqual(try evalStripped("const v = {}!; typeof v").toString(), "object")
        XCTAssertEqual(try evalStripped("const v = {} as { [+1]: number, [-1]: string }; typeof v").toString(), "object")
        XCTAssertEqual(try evalStripped("const v = [] as Array<Array<number>>; const w = [] as Array<Array<Array<number>>>; v.length + w.length").toInt32(), 0)
        XCTAssertEqual(try evalStripped("function number<T>(x: T) { return x }\nconst f = number as typeof number<string>; f('a')").toString(), "a")
        XCTAssertEqual(try evalStripped("const v = {} as { f: <A extends Array<number>=[]>(a: A) => A }; typeof v").toString(), "object")
        XCTAssertEqual(try evalStripped("const x = 1; const g = x as unknown as <A extends Array<number>=[]>(a: A) => A, b = 2; b").toInt32(), 2)
    }

    func testImportTypeQueriesPostfixUpdatesAndComputedKeysInCasts() throws {
        let module = "declare module \"m\" { export const n: number; }\nconst x: any = () => 42;\n"
        XCTAssertEqual(try evalStripped(module + "typeof (x! as typeof import(\"m\"))").toString(), "function")
        XCTAssertEqual(try evalStripped(module + "typeof (x as typeof import(\"m\").n)").toString(), "function")
        XCTAssertEqual(try evalStripped("let x = 1; x++ as number satisfies number\n[42][0]").toInt32(), 42)
        XCTAssertEqual(try evalStripped("let x = 1; x-- as number\n(7)").toInt32(), 7)
        XCTAssertEqual(try evalStripped("const v = {} as ({ [1!]: x }: any) => typeof x; typeof v").toString(), "object")
        XCTAssertEqual(try evalStripped("const v = {} as { [`k` + 1]: number }; typeof v").toString(), "object")
    }

    func testBlockCloseAndMemberKeywordsKeepPrefixAndCasts() throws {
        XCTAssertEqual(try evalStripped("let n = 0; const as = () => ++n; {} !as(); interface I {} !as(); n").toInt32(), 2)
        XCTAssertEqual(try evalStripped("const o = { if: () => 1, while: () => 2 }; (o.if() as number) + (o?.while() as number)").toInt32(), 3)
        XCTAssertEqual(try evalStripped("type Box<T> = T;\nconst v = {} as { id: Box<<T>(x: T) => T> }; typeof v").toString(), "object")
        XCTAssertEqual(try evalStripped("const x = 1 as const\nexport {};\n+2; x").toInt32(), 1)
    }

    func testStripsSwitchCaseBlocksAndBareCatch() throws {
        let ts = """
        function pick(k: 'a' | 'b', ok: boolean): number {
          let out: number = 0;
          switch (k) {
            case 'a': {
              const n: number = 7;
              out = ok ? ({ v: n } as { v: number }).v : ({ v: 0 } as { v: number }).v;
              break;
            }
            default: {
              try {
                throw new Error('x');
              } catch {
                const fallback: number = 3;
                out = fallback;
              }
            }
          }
          return out;
        }
        pick('a', true) + pick('b', false);
        """
        let result = try evalStripped(ts)
        XCTAssertEqual(result.toInt32(), 10)
    }

    func testGenericCallTypeValidationPreservesParenthesizedExpressionsAndShifts() throws {
        // Parenthesized / bracketed / braced runtime expressions inside `< ... >` must stay comparisons.
        XCTAssertEqual(try evalStripped("const a: any = () => 7; JSON.stringify([a! < (1 + 1), 4 > (3)])").toString(), "[false,true]")
        XCTAssertEqual(try evalStripped("const a: any = () => 7; JSON.stringify([a < (1 + 1), 4 > (3)])").toString(), "[false,true]")
        XCTAssertEqual(try evalStripped("const a: any = () => 7; const g = () => 1; JSON.stringify([a! < (g()), 4 > (3)])").toString(), "[false,true]")
        XCTAssertEqual(try evalStripped("const a: any = () => 7; JSON.stringify([a! < (true ? 1 : 2), 4 > (3)])").toString(), "[false,true]")
        XCTAssertEqual(try evalStripped("const a: any = () => 7; JSON.stringify([a! < [1 + 1], 4 > (3)])").toString(), "[true,true]")
        XCTAssertEqual(try evalStripped("const a: any = () => 7; JSON.stringify([a! < { x: 1 + 1 }, 4 > (3)])").toString(), "[true,true]")

        // Bitwise left-shifts followed by `> (1)` must not be mistaken for `run<<T>(v: T) => T>(fn)`.
        XCTAssertEqual(try evalStripped("const a: any = () => 7; JSON.stringify([a << (1 + 1) > (1), 4 > (3)])").toString(), "[false,true]")
        XCTAssertEqual(try evalStripped("const a: any = () => 7; JSON.stringify([a! << (1 + 1) > (1), 4 > (3)])").toString(), "[false,true]")
        XCTAssertEqual(try evalStripped("const a: any = () => 7; JSON.stringify([a << (1 << 1) > (1), 4 > (3)])").toString(), "[false,true]")

        // Valid parenthesized / function / generic-function type arguments in calls still strip cleanly.
        let valid = """
        type Box<T> = T;
        const f = <T,>(x: T) => x;
        const run = <Fn>(fn: Fn) => fn;
        const r1 = f<(number | string)>(7);
        const r2 = f<(a: number) => number>((a) => a)(8);
        const r3 = run<<T>(v: T) => T>((v) => v)(9);
        const r4 = run<<T extends Array<number>=[]>(v: T) => T>((v) => v)([10])[0];
        const r5 = run<Box<<T>(v: T) => T>>((v) => v)(11);
        r1 + r2 + r3 + r4 + r5;
        """
        XCTAssertEqual(try evalStripped(valid).toInt32(), 7 + 8 + 9 + 10 + 11)
    }

    func testMultilineGenericCallsAndComparisonsMatchTypeScript() throws {
        let base = "const f = <T,>(x: T) => x;\ntype T = number;\nconst T = 1;\n"
        XCTAssertEqual(try evalStripped(base + "f!<T>\n(7)").toInt32(), 7)
        XCTAssertEqual(try evalStripped(base + "f!\n<T>(7)").toInt32(), 7)
        XCTAssertEqual(try evalStripped(base + "f!\n<T>\n(7)").toInt32(), 7)
        XCTAssertEqual(try evalStripped(base + "f<T>\n(7)").toInt32(), 7)
        XCTAssertEqual(try evalStripped(base + "f\n<T>(7)").toInt32(), 7)
        XCTAssertEqual(try evalStripped(base + "const r = f!<T>\n(7); r").toInt32(), 7)
        XCTAssertEqual(try evalStripped(base + "const r = f!\n<T>(7); r").toInt32(), 7)
        XCTAssertEqual(try evalStripped(base + "f!<T>\n?.(7)").toInt32(), 7)
        XCTAssertEqual(
            try evalStripped("const tag = <T,>(s: TemplateStringsArray) => s[0]; type T = number; const T = 1; tag!<T>\n`ok`").toString(),
            "ok"
        )

        // Real comparisons across newlines must stay comparisons.
        XCTAssertEqual(try evalStripped("const x: number | null = 1, y = 2; x!\n< y").toBool(), true)
        XCTAssertEqual(try evalStripped("const a = 1, b = 2, c = 3; a < b\n> c").toBool(), false)
        XCTAssertEqual(try evalStripped("const x: number | null = 1, y = 2; x!\n< (y)").toBool(), true)
    }

    func testASIStatementBoundariesPreserveUnaryBangAfterExpressionsAndArrowBlocks() throws {
        // Unterminated expression followed by newline + label / statement.
        XCTAssertEqual(try evalStripped("let n = 0; 0\nlbl: {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; 0\nlbl1: lbl2: {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; 0\nfunction g() {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; 0\nclass C {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; 0\n{} !false && ++n; n").toInt32(), 1)

        // Arrow function block body followed by newline + function / class / block / label / unary `!`.
        XCTAssertEqual(try evalStripped("let n = 0; const f = () => {}\nfunction g() {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; const f = () => {}\nclass C {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; const f = () => {}\n{} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; const f = () => {}\nlbl: {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; const f = () => {}\n!false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; const f = x => {}\nfunction g() {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; const f = x => {}\nlbl: {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; () => {}\nfunction g() {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; () => {}\nlbl: {} !false && ++n; n").toInt32(), 1)

        // Multiline ternary `cond ?\nlbl : fallback` must not be misread as a label.
        XCTAssertEqual(try evalStripped("let r = 0; const c = true; const lbl = 5; c ?\nlbl : (r = 9); r").toInt32(), 0)
    }

    func testInPlaceClosingAngleSplittingPreservesArrowReturnIndicesAndLinearPerformance() throws {
        // Splitting `>=` / `>>=` / `>>>=` inside arrow parameter lists must never invalidate saved return/arrow indices.
        XCTAssertEqual(try evalStripped("type N<T> = number; const f = (x: N<1>=1): number => x; f()").toInt32(), 1)
        XCTAssertEqual(try evalStripped("type N<T> = number; const f = (x: N<N<1>>=2): number => x; f()").toInt32(), 2)
        XCTAssertEqual(try evalStripped("type N<T> = number; const f = (x: N<N<N<1>>>=3): number => x; f()").toInt32(), 3)
        XCTAssertEqual(try evalStripped("type N<T> = number; const f = (x: N<1>=1, y: N<N<1>>=2): N<1> => x + y; f()").toInt32(), 3)
        XCTAssertEqual(try evalStripped("type N<T> = number; const f = (x: N<1>=1): N<1>=> x; f()").toInt32(), 1)
        XCTAssertEqual(try evalStripped("type N<T> = number; const f = <T>(x: N<T>=4): N<T> => x; f()").toInt32(), 4)
        XCTAssertEqual(
            try evalStripped("type N<T> = number; const f = (x: N<1> = ((y: N<1>=5): number => y)()): N<1> => x; f()").toInt32(),
            5
        )
        // Speculative arrow lookahead on ternary must roll back any token split cleanly.
        XCTAssertEqual(try evalStripped("const cond = false, a = 8, b = 1, c = 1; cond ? (a) : a < b >> c").toBool(), false)

        // Linear-time benchmark: 500 tight-angle arrow declarations must strip cleanly in milliseconds.
        var lines = ["type N<T> = number;"]
        lines.reserveCapacity(502)
        for i in 0..<500 {
            lines.append("const f\(i) = (x: N<1>=\(i)): number => x;")
        }
        lines.append("f0() + f499();")
        let src = lines.joined(separator: "\n")
        let start = CFAbsoluteTimeGetCurrent()
        let result = try evalStripped(src)
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertEqual(result.toInt32(), 499)
        XCTAssertLessThan(elapsed, 2.0, "500 tight-angle declarations took \(elapsed)s; expected linear-time stripping")
    }

    func testReservedKeywordTypesDepthLimitMemoMemberKeywordsAndChainedTernaries() throws {
        // 1. Standalone reserved keyword types (`this`, `true`, `false`, `null`, `void`)
        // never accept `.member` qualification or `<...>` type arguments.
        XCTAssertEqual(
            try evalStripped("const o = { x: 2, test() { const a: any = () => 7; return JSON.stringify([a! < this.x, 4 > (3)]); } }; o.test()").toString(),
            "[false,true]"
        )
        XCTAssertEqual(
            try evalStripped("const o = { test() { const a: any = () => 7; const f: any = () => 9; const number = 2; return JSON.stringify([a! < f<this<number>>(3), 4 > (3)]); } }; o.test()").toString(),
            "[false,true]"
        )
        XCTAssertEqual(
            try evalStripped("const a: any = () => 7; JSON.stringify([a! < true.toString, 4 > (3)])").toString(),
            "[true,true]"
        )
        XCTAssertEqual(
            try evalStripped("const a: any = () => 7; JSON.stringify([a! < void 0, 4 > (3)])").toString(),
            "[false,true]"
        )
        XCTAssertEqual(
            try evalStripped("const a: any = () => 7; JSON.stringify([a! < this, 4 > (3)])").toString(),
            "[7]"
        )
        // Standalone `this`, `this[K]`, and `typeof this.x` remain valid generic call type arguments.
        XCTAssertEqual(
            try evalStripped("const o = { x: 2, test() { const f = <T,>(v: number) => v; return f<this>(1) + f<this['x']>(2) + f<typeof this.x>(3) + f<void>(4); } }; o.test()").toInt32(),
            10
        )

        // 2. Depth-limit exhaustion in an outer `<` probe must not poison `failedAngleListStarts` for an inner `<`.
        XCTAssertEqual(
            try evalStripped("const f = <T,>(x: number) => x; const a = 1; a < f<((((((((((((((2))))))))))))))>(7)").toBool(),
            true
        )
        XCTAssertEqual(
            try evalStripped("const f = <T,>(x: number) => x; const a = 1; a < f<(((((((((((((2)))))))))))))>(7)").toBool(),
            true
        )

        // 3. Member property names after `.` / `?.` count as expression-ending even for reserved/contextual keywords.
        XCTAssertEqual(try evalStripped("JSON.stringify(Array.of<number>(7))").toString(), "[7]")
        XCTAssertEqual(try evalStripped("let n = 0; Array.of\nlbl: {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("const obj = { from: <T,>(x: T) => x }; obj.from<number>(7)").toInt32(), 7)
        XCTAssertEqual(try evalStripped("const obj = { delete: <T,>(x: T) => x }; obj.delete<number>(7)").toInt32(), 7)
        XCTAssertEqual(try evalStripped("const obj = { in: <T,>(x: T) => x, return: <T,>(x: T) => x }; obj.in<number>(3) + obj.return<number>(4)").toInt32(), 7)
        XCTAssertEqual(try evalStripped("const obj = { of: <T,>(x: T) => x }; obj?.of<number>(9)").toInt32(), 9)
        XCTAssertEqual(try evalStripped("let n = 0; const obj = { in: 1 }; obj.in\nlbl: {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("let n = 0; const obj = { return: 1 }; obj.return\nlbl: {} !false && ++n; n").toInt32(), 1)
        XCTAssertEqual(try evalStripped("const obj = { in: 8, of: 4 }; obj.in / obj.of!").toInt32(), 2)

        // 4. Real arrow functions inside ternary branches still strip cleanly.
        let ternaryArrows = """
        type Box<T> = T;
        const cond1 = true;
        const cond2 = false;
        const f1 = cond1 ? (a): number => a + 1 : (b): number => b + 2;
        const f2 = cond2 ? (a): number => a + 1 : (b): number => b + 2;
        const f3 = cond1 ? (a): Box<1> => a : (b: number) => b;
        const f4 = cond2 ? (a): Box<1> => a : 9;
        const f5 = cond1 ? (a): Box<1 extends number ? number : string> => a : (b: number) => b;
        const f6 = cond1 ? (a): Box<1>=> a : (b: number) => b;
        f1(10) + f2(10) + f3(1) + (f4 as number) + f5(5) + f6(2);
        """
        XCTAssertEqual(try evalStripped(ternaryArrows).toInt32(), 11 + 12 + 1 + 9 + 5 + 2)

        // 4b. Chained ternaries with `<` comparisons must strip in linear O(N) time, not O(N^2).
        let chainedCount = 2_000
        let chainedBody = Array(repeating: "? (a) : b < c ", count: chainedCount).joined()
        let chainedSrc = "const a = 0, b = 1, c = 2; true \(chainedBody)? (a) : 42;"
        let t0 = CFAbsoluteTimeGetCurrent()
        let strippedChained = try CouchTypeScriptStripper.strip(chainedSrc, filename: "/tmp/ternary-scale.ts")
        let chainedElapsed = CFAbsoluteTimeGetCurrent() - t0
        XCTAssertLessThan(chainedElapsed, 1.0, "2,000 chained ternaries took \(chainedElapsed)s; expected O(N) well under 1s")
        XCTAssertTrue(strippedChained.contains("b < c"))

        // Also test balanced `<` then `>` across chained ternaries and nested parenthesized ternaries.
        let balancedCount = 1_000
        let balancedSrc = "const a = 0, b = 1, c = 2; true "
            + Array(repeating: "? (a) : b < c ", count: balancedCount).joined()
            + Array(repeating: "? (a) : b > c ", count: balancedCount).joined()
            + "? (a) : 7;"
        let t1 = CFAbsoluteTimeGetCurrent()
        _ = try CouchTypeScriptStripper.strip(balancedSrc, filename: "/tmp/ternary-balanced.ts")
        let balancedElapsed = CFAbsoluteTimeGetCurrent() - t1
        XCTAssertLessThan(balancedElapsed, 1.0, "2,000 mixed </> ternaries took \(balancedElapsed)s; expected O(N) well under 1s")

        let nestedCount = 200
        let nestedSrc = "const a = 0; "
            + Array(repeating: "true ? (a) : (", count: nestedCount).joined()
            + "1"
            + String(repeating: ")", count: nestedCount) + ";"
        let t2 = CFAbsoluteTimeGetCurrent()
        _ = try CouchTypeScriptStripper.strip(nestedSrc, filename: "/tmp/ternary-nested.ts")
        let nestedElapsed = CFAbsoluteTimeGetCurrent() - t2
        XCTAssertLessThan(nestedElapsed, 1.0, "200 nested parens ternaries took \(nestedElapsed)s; expected O(N) well under 1s")
    }

    func testUnclosedAngleCacheProgressAndClassExpressionTernaryLinearScaling() throws {
        // 1. Non-speculative `as F < 3` after speculative `unclosedAngleEnds` cache hit must not hang
        // and must emit the expected unsupported-cast diagnostic.
        let unclosedCastSrc = """
        type F = number;
        const x = 1;
        false ? (0) : x < 2 && x as F < 3;
        """
        XCTAssertThrowsError(try CouchTypeScriptStripper.strip(unclosedCastSrc, filename: "/tmp/unclosed-cast.ts")) { error in
            let msg = "\(error)"
            XCTAssertTrue(
                msg.contains("comparison or operator directly after `as Type`"),
                "Unexpected error: \(msg)"
            )
        }

        // 2. 1,000 repeated `? (a) : b < class extends C {}` chained ternaries must complete in < 500ms (O(N))
        // and preserve JS semantics matching TypeScript 5.9.3 output.
        let classChainSmall = """
        class C {}
        const b: any = 1, a = 0, c = 2;
        true ? (a) : b < class extends C {}
             ? (a) : b < class extends C {}
             ? (a) : b < c ? (a) : 0;
        """
        XCTAssertEqual(try evalStripped(classChainSmall).toInt32(), 0)

        let classChainCount = 1_000
        let classChainBody = Array(repeating: "? (a) : b < class extends C {} ", count: classChainCount).joined()
        let classChainSrc = "class C {}\nconst b: any = 1, a = 0, c = 2;\ntrue \(classChainBody)? (a) : b < c ? (a) : 0;"
        let t0 = CFAbsoluteTimeGetCurrent()
        let strippedClassChain = try CouchTypeScriptStripper.strip(classChainSrc, filename: "/tmp/ternary-class-scale.ts")
        let classChainElapsed = CFAbsoluteTimeGetCurrent() - t0
        XCTAssertLessThan(classChainElapsed, 0.5, "1,000 class-extends ternaries took \(classChainElapsed)s; expected O(N) under 500ms")
        XCTAssertTrue(strippedClassChain.contains("b < class extends C {}"))
        XCTAssertFalse(strippedClassChain.contains(": any"))

        // 3. Valid object types with keyword property names still parse and strip cleanly.
        let keywordPropSrc = """
        type O = { class: string; extends: number; return(): void };
        const f = (x: O): { class: string } => ({ class: x.class });
        f({ class: "a", extends: 1, return() {} }).class;
        """
        XCTAssertEqual(try evalStripped(keywordPropSrc).toString(), "a")

        let arrowKeywordPropSrc = """
        const g = (x): { class: string } => ({ class: "a" });
        g(1).class;
        """
        XCTAssertEqual(try evalStripped(arrowKeywordPropSrc).toString(), "a")

        // 4. Contextual keyword `let` is a valid TypeScript type alias name (TS 5.9.3)
        // and must not be rejected in speculative arrow return types or type arguments.
        let letTypeAliasSrc = """
        type let = number;
        const f = (): Array<let> => [1];
        const g = (): let => 1;
        f()[0] + g();
        """
        let strippedLetType = try CouchTypeScriptStripper.strip(letTypeAliasSrc, filename: "/tmp/let-type-alias.ts")
        XCTAssertFalse(strippedLetType.contains("Array<let>"))
        XCTAssertFalse(strippedLetType.contains(": let"))
        XCTAssertEqual(try evalStripped(letTypeAliasSrc).toInt32(), 2)
    }
}
