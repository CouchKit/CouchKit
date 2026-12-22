import XCTest
@testable import CouchKitTypeScript

/// Casts to every type form in common positions must stay accepted: the
/// postfix-operator guards may reject a swallowed comparison, never a valid cast.
final class CouchTypeScriptCastAcceptanceTests: XCTestCase {
    private let types: [String] = [
        #"Box<<T>(x: T) => T>"#,
        #"Box<Box<<T>(x: T) => T>>"#,
        #"NS.Box<Array<number>>"#,
        #"-1"#,
        #"-1n"#,
        #""x" | null | false"#,
        #"A & B | C"#,
        #"readonly [x: number, y?: string, ...rest: boolean[]]"#,
        #"[number, string?]"#,
        #"Array<Array<number>>"#,
        #"keyof -1"#,
        #"typeof obj.x"#,
        #"unique symbol"#,
        #"(A | B)[]"#,
        #"T[keyof T]["x"]"#,
        #"T extends Array<infer U> ? U : never"#,
        #"T extends [infer U extends string] ? U : never"#,
        #"`get${Capitalize<K>}`"#,
        #"{ readonly x?: number; y: string, z(): void }"#,
        #"{ x: string\#n(): void }"#,
        #"{ [key: string]: number }"#,
        #"{ [Symbol.iterator](): Iterator<T> }"#,
        #"{ [K in "x" as -1]: K }"#,
        #"{ -readonly [K in keyof T as `id${K}`]-?: T[K] }"#,
        #"{ <T>(x: T): T; new <U>(x: U): U }"#,
        #"{ fn<T extends Array<number>>(v: T): T }"#,
        #"<T extends Array<number>>(x: T) => T"#,
        #"new <T extends Box<Array<number>>>(v: T) => T"#,
        #"abstract new () => X"#,
        #"(type: unknown) => type is <U>(x: U) => U"#,
        #"(x: unknown) => asserts x is string"#,
        #"(x: T, ...ys: T[]) => T"#,
        #"(<T = number>(x: T) => T) | undefined"#,
        #"({ a: b, c: {d}, ...r }: Shape) => void"#,
        #"([x, y]: Point) => void"#,
        #"new ({x}: Shape) => X"#,
        #"(this: MyClass) => this is T"#,
        #"T extends Array<infer Item> ? Item extends string ? true : false : never"#,
        #"{ x: string\#n<T>(): T }"#,
        #"{ readonly [K in keyof T as K extends "x" ? never : K]+?: T[K] }"#,
        #"(x: T) => asserts x"#,
        #"import("module").Thing"#,
        #"typeof import("module").factory"#,
        #"number"#,
        #"string"#,
        #"const"#,
        #"readonly string[]"#,
        #"number[]"#,
        #"Array<number>"#,
        #"Map<string, Array<{ a: 1; b: -2 }>>"#,
        #"(x: number) => void"#,
        #"{ a: number }"#,
        #"[number, string]"#,
        #"unknown"#,
        #"any"#,
        #"never"#,
        #"`x${string}`"#,
        #"-1"#,
        #"A | B"#,
        #"A & B"#,
        #"keyof typeof obj"#,
        #"typeof obj"#,
        #"T extends U ? X : Y"#,
    ]

    private let forms: [(String) -> String] = [
        { "x as \($0);" }, { "x satisfies \($0);" }, { "x! as \($0);" }, { "(x as \($0));" },
        { "[x as \($0), 1];" }, { "f(x as \($0), 2);" }, { "const v = x as \($0)\nconst w = 1;" },
        { "x as unknown as \($0);" }, { "({ a: x as \($0) });" }, { "if (c) x = y as \($0);" },
        { "for (const k of ks as \($0)) {}" }, { "const g = () => x as \($0);" }, { "c ? x as \($0) : y;" },
        { "x = (y as \($0)) < 3;" }, { "o.if(x as \($0));" }, { "{} x as \($0);" },
        { "const v = x as \($0)\ntype Z = 1;\nv;" },
    ]

    func testValidCastsAreAccepted() {
        let prelude = "declare const x: any, y: any, c: any, ks: any, o: any; declare function f(...a: any[]): any;\n"
        var checked = 0
        for type in types {
            for form in forms {
                let source = prelude + form(type) + "\n"
                XCTAssertNoThrow(try CouchTypeScriptStripper.validateAndStrip(source: source, url: URL(fileURLWithPath: "/tmp/cast.ts")), source)
                checked += 1
            }
        }
        XCTAssertEqual(checked, types.count * forms.count)
    }

    func testValidGenericCallTypeArgumentsAreAccepted() {
        let prelude = "const f: any = (v: any) => v;\n"
        let callTypes = types.filter { $0 != "const" }
        var checked = 0
        for type in callTypes {
            for call in ["f!<\(type)>(7);", "f!<\(type)>\n(7);", "f!\n<\(type)>(7);"] {
                let source = prelude + call + "\n"
                XCTAssertNoThrow(
                    try CouchTypeScriptStripper.validateAndStrip(source: source, url: URL(fileURLWithPath: "/tmp/call.ts")),
                    source
                )
                checked += 1
            }
        }
        XCTAssertEqual(checked, callTypes.count * 3)
    }
}
