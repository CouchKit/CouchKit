import XCTest
import JavaScriptCore
@testable import CouchKit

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

    func testComparisonDirectlyAfterAnyCastIsRejected() {
        let sources = [
            "const x = 2; const a = x! as number < 5, b = 4 > -3; a",
            "const x = 2; [x as number < 5, 4 > -3]",
            "const x = 2; const a = x! as 2 < 5, b = 4 > -3; a",
            "const x = 2; const a = x! as (number) < 5, b = 4 > -3; a",
            "const x: any = () => 7; [x! as number < 5, 4 > (3)]",
            "type N<T> = number; const x = 2; [x as N<1>>= -3][0]",
            "type N<T> = number; const x = 2; x! as N<1>> -3",
            "type N<T> = number; const x = 2; x as N<1>> -3",
        ]
        for src in sources {
            XCTAssertThrowsError(try CouchTypeScriptStripper.strip(src), src)
        }
        XCTAssertEqual(try? evalStripped("const x = 2; [(x as number) < 5, 4 > -3].join()").toString(), "true,true")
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
}
