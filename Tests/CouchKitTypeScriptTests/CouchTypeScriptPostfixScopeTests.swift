import JavaScriptCore
import XCTest
@testable import CouchKitTypeScript

/// Scope of the no-build stripper's postfix `as` / `satisfies` / `!` support.
/// Expected values come from TypeScript's own `transpileModule` output. Rejected
/// cases are outside the supported scope and must fail loudly, never miscompile.
final class CouchTypeScriptPostfixScopeTests: XCTestCase {
    private func run(_ ts: String) throws -> String? {
        let js = try CouchTypeScriptStripper.validateAndStrip(source: ts, url: URL(fileURLWithPath: "/tmp/scope.ts"))
        let ctx = JSContext()!
        var failure: String?
        ctx.exceptionHandler = { _, exc in failure = exc?.toString() ?? "unknown" }
        let value = ctx.evaluateScript(js)
        if let failure { throw NSError(domain: "scope", code: 1, userInfo: [NSLocalizedDescriptionKey: failure]) }
        return ctx.objectForKeyedSubscript("JSON").invokeMethod("stringify", withArguments: [value as Any]).toString()
    }

    func testSupportedPostfixOperatorsMatchTypeScript() {
        let cases: [(String, String, String)] = [
            ("chain as const satisfies", #"""
            type Foo={a:number}; const c = { a: 1 } as const satisfies Foo; c.a
            """#, "1"),
            ("chain multiline object", #"""
            type Foo={a:number}; const c = {
             a: 2,
            } as const satisfies Foo; c.a
            """#, "2"),
            ("as unknown as", #"""
            type Foo={a:number}; ({ a: 4 } as unknown as Foo).a
            """#, "4"),
            ("x! as T", #"""
            const src={a:6}; (src! as {a:number}).a
            """#, "6"),
            ("x!! as T", #"""
            const src={a:6}; (src!! as {a:number}).a
            """#, "6"),
            ("x! satisfies", #"""
            const src={a:6}; (src! satisfies {a:number}).a
            """#, "6"),
            ("as typeof as", #"""
            const src={a:6}; (src as typeof src as {a:number}).a
            """#, "6"),
            ("member .as/.satisfies", #"""
            const m={as:1,satisfies:2}; m.as + m.satisfies
            """#, "3"),
            ("ident as", #"""
            const as = 9; as
            """#, "9"),
            ("as const then typed decl", #"""
            const palette = ['go'] as const
            const count: number = 2;
            palette.length + count
            """#, "3"),
            ("block then type then !", #"""
            let ran=0; const flag=false;
            { ran += 1; } type Ignored = number; !flag && (ran += 10);
            ran
            """#, "11"),
            ("as const ASI then type then !", #"""
            let ran=0; const flag=false;
            const p2 = ['ok'] as const
            type AfterAsi = string; !flag && (ran += 100);
            ran
            """#, "100"),
            ("union then satisfies", #"""
            type Foo={a:number}; type Bar={a:number;b?:number}; ({ a: 1 } as Foo | Bar satisfies Foo).a
            """#, "1"),
            ("readonly array chain", #"""
            (['x'] as readonly string[] satisfies readonly string[]).length
            """#, "1"),
            ("multiline type literal chain", #"""
            type Foo={a:number}; ({ a: 2 } as {
             a: number;
            } satisfies Foo).a
            """#, "2"),
            ("fn expr as", #"""
            type Fn=(x:number)=>number; let f: Fn;
            f = function (x: number): number { return x + 1; } as Fn;
            f(1)
            """#, "2"),
            ("class expr as", #"""
            type Ctor = new () => { x: number }; let C: Ctor;
            C = class { x: number = 2; } as Ctor;
            new C().x
            """#, "2"),
            ("! then comparison", #"""
            const a = 2; [a! < 5 - 1, 4 > (3)]
            """#, "[true,true]"),
            ("as then comparison", #"""
            const x = 5; (x as number) < 3
            """#, "false"),
            ("!= not postfix", #"""
            const x = 5; x != 3
            """#, "true"),
            ("!== not postfix", #"""
            const x = 5; x !== 3
            """#, "true"),
            ("prefix !", #"""
            const x = 0; !x
            """#, "true"),
            ("newline before as is ident", #"""
            const as = 1; let y = 2
            as
            y
            """#, "2"),
            ("x! / division", #"""
            const x = 8; x! / 2;
            """#, "4"),
            ("x as number / division", #"""
            const x = 8; (x as number) / 2 / 2;
            """#, "2"),
            ("x as T / division", #"""
            const x = 8; x as number / 2;
            """#, "4"),
            ("as const / division", #"""
            const x = 8; [x as const][0] / 2;
            """#, "4"),
            ("regex .test as", #"""
            /as!/.test('as!') as boolean
            """#, "true"),
            ("template as const satisfies", #"""
            const first = `one\ntwo` as const satisfies string;
            first.length
            """#, "7"),
            ("template literal chain 2", #"""
            const f = `a`; const s = `${f}\nb` as const satisfies string;
            s.length
            """#, "3"),
            ("non-null in call args", #"""
            const o: {n?: number} = {n: 3}; Math.max(o.n!, 1)
            """#, "3"),
            ("non-null member chain", #"""
            const o: {p?: {q: number}} = {p: {q: 4}}; o.p!.q
            """#, "4"),
            ("non-null index", #"""
            const a: (number|undefined)[] = [5]; a[0]! + 1
            """#, "6"),
            ("as in arrow body", #"""
            const f = (v: unknown) => v as number; f(3)
            """#, "3"),
            ("as in ternary", #"""
            const b = true; b ? 1 as number : 2 as number
            """#, "1"),
            ("satisfies in array", #"""
            [1 satisfies number, 2 as number].length
            """#, "2"),
            ("as in default param", #"""
            function f(x: number = 3 as number): number { return x } f()
            """#, "3"),
            ("as const in return", #"""
            function f() { return ['a', 'b'] as const } f().length
            """#, "2"),
            ("generic call (main supported)", #"""
            const id = <T,>(x: T): T => x; id<number>(4)
            """#, "4"),
            ("generic call after non-null bang", #"""
            const id: (<T>(x: T) => T) | null = (x) => x; id!<number>(4)
            """#, "4"),
            ("x! as number < 3", #"""
            const x = 5;
            x! as number < 3;
            """#, "false"),
            ("comparison after non-generic cast", #"""
            const x = 3; [x as number < 5, 4 > -3]
            """#, "[true,true]"),
            ("split >> after generic cast", #"""
            type N<T> = number; const x = 8; x as N<1>> -3
            """#, "true"),
            ("split >>> after nested generic cast", #"""
            type B<T> = number; const x = -8; x as B<B<1>>>>> 1
            """#, "2147483644"),
            ("postfix ! then ?.", #"""
            const o: {a?: {b: number}} | null = {a: {b: 2}}; o!.a?.b
            """#, "2"),
            ("bang comparison paren arith", #"""
            const a: any = () => 7; [a! < (1 + 1), 4 > (3)]
            """#, "[false,true]"),
            ("double angle shift", #"""
            const a: any = () => 7; [a << (1 + 1) > (1), 4 > (3)]
            """#, "[false,true]"),
            ("multiline generic call before paren", #"""
            const f = <T,>(x: T) => x; type T = number; const T = 1; f!<T>
            (7)
            """#, "7"),
            ("multiline generic call before angle", #"""
            const f = <T,>(x: T) => x; type T = number; const T = 1; f!
            <T>(7)
            """#, "7"),
            ("ASI expr then label unary !", #"""
            let n = 0; 0
            lbl: {} !false && ++n; n
            """#, "1"),
            ("ASI arrow block then fn unary !", #"""
            let n = 0; const f = () => {}
            function g() {} !false && ++n; n
            """#, "1"),
            ("arrow default >= with return type", #"""
            type N<T> = number; const f = (x: N<1>=1): number => x; f()
            """#, "1"),
            ("this.x comparison not type ref", #"""
            const o = { x: 2, test() { const a: any = () => 7; return [a! < this.x, 4 > (3)]; } }; o.test()
            """#, "[false,true]"),
            ("depth exhaustion does not poison angle memo", #"""
            const f = <T,>(x: number) => x; const a = 1; a < f<((((((((((((((2))))))))))))))>(7)
            """#, "true"),
            ("Array.of generic call", #"""
            Array.of<number>(7)
            """#, "[7]"),
            ("Array.of ASI label unary !", #"""
            let n = 0; Array.of
            lbl: {} !false && ++n; n
            """#, "1"),
            ("obj.in ASI label unary !", #"""
            let n = 0; const obj = { in: 1 }; obj.in
            lbl: {} !false && ++n; n
            """#, "1"),
            ("obj.return ASI label unary !", #"""
            let n = 0; const obj = { return: 1 }; obj.return
            lbl: {} !false && ++n; n
            """#, "1"),
            ("obj.delete and obj.from generic calls", #"""
            const obj = { delete: <T,>(x: T) => x, from: <T,>(x: T) => x }; [obj.delete<number>(7), obj.from<number>(8)]
            """#, "[7,8]"),
            ("obj.as as", #"""
            const obj={as:3}; obj.as as number
            """#, "3"),
            ("obj.satisfies satisfies", #"""
            const obj={satisfies:4}; obj.satisfies satisfies number
            """#, "4"),
            ("obj?.as as", #"""
            const obj={as:3}; obj?.as as number
            """#, "3"),
            ("obj.as ASI then typed", #"""
            const obj={as:3};
            const m = obj.as
            const nextTyped: number = 6;
            m + nextTyped
            """#, "9"),
            ("kw member in for header", #"""
            const kw={const:1}; let s=0; for (let k = 0; k < (kw.const as number); k++) { s += 1; } s
            """#, "1"),
            ("ternary arrow return types", #"""
            type Box<T> = T; const cond = true;
            const r1 = (cond ? (a): number => a : (b): number => b)(7);
            const r2 = (cond ? (a): Box<1> => a : 0 as any)(1);
            [r1, r2]
            """#, "[7,1]"),
        ]
        for (name, source, expected) in cases {
            XCTAssertEqual(try run(source), expected, name)
        }
    }

    func testOutOfScopeFormsAreRejectedLoudly() {
        let cases: [(String, String)] = [
            ("reassign as const ASI", #"""
            let r: readonly string[] = [];
            r = ['go','now'] as const
            type Mode='a'|'b';
            r.length
            """#),
            ("obj.const as", #"""
            const obj={const:5}; obj.const as number
            """#),
            ("as as number", #"""
            const as = 2; as as number
            """#),
            ("kw member stmt as", #"""
            const kw={const:1,for:4}; kw.const as number;
            kw.for as number;
            7
            """#),
            ("kw member sum", #"""
            const kw={class:2,function:3,else:5}; (kw.class as number) + (kw.function as number) + (kw.else as number)
            """#),
            ("return ASI", #"""
            function e(c: boolean): number {
             if (c) return
             type L = number;
             const v: L = 9;
             return v;
            }
            e(false)
            """#),
            ("yield ASI", #"""
            function* g(): Generator<number|undefined, number, number> {
             const x = yield
             const y: number = 4;
             return (x ?? 0) + y;
            }
            const it = g(); it.next(); it.next(1).value as number
            """#),
            ("x!! / division", #"""
            const x = 8; x!! / (2 as number);
            """#),
        ]
        for (name, source) in cases {
            XCTAssertThrowsError(try CouchTypeScriptStripper.validateAndStrip(source: source, url: URL(fileURLWithPath: "/tmp/scope.ts")), name)
        }
    }
}
