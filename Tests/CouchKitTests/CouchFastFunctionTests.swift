import XCTest
import JavaScriptCore
@testable import CouchKit

/// `CouchFastFunction` must convert arguments exactly like JavaScriptCore's Objective-C block bridge it
/// replaces: same values, same conversion order and side effects, same exception behavior.
final class CouchFastFunctionTests: XCTestCase {
    private static let edgeValues = [
        "NaN", "Infinity", "-Infinity", "1e20", "-1e20", "9223372036854775807", "-9223372036854775808",
        "4294967297", "-2.7", "2.7", "-0", "'7'", "' 12 '", "'x'", "undefined", "null", "true", "false", "[]", "[5]",
        "''", "5n", "({})", "({ valueOf() { order.push('v'); return 3; }, toString() { order.push('s'); return 'obj'; } })",
        "({ valueOf() { order.push('t'); throw 'boom'; } })", "Symbol()",
    ]

    private func run(_ install: (JSContext, @escaping (String) -> Void) -> Void) -> [String] {
        let ctx = JSContext()!
        var log: [String] = []
        install(ctx) { log.append($0) }
        ctx.evaluateScript("var order = [];")
        for v in Self.edgeValues {
            ctx.evaluateScript("""
            order = [];
            try { probe(1, \(v), \(v), \(v), \(v), \(v)); } catch (e) { order.push('threw:' + String(e)); }
            try { probe(\(v)); } catch (e) { order.push('threw1:' + String(e)); }
            """)
            log.append("\(v) order=" + (ctx.evaluateScript("order.join(',')")?.toString() ?? "?"))
        }
        ctx.evaluateScript("probe.call(null, 2, 3, 4); probe.apply(null, [5, 6]); probe.bind(null, 7)(8);")
        log.append("instanceof Function: " + (ctx.evaluateScript("probe instanceof Function")?.toString() ?? "?"))
        log.append("typeof: " + (ctx.evaluateScript("typeof probe")?.toString() ?? "?"))
        log.append("returns: " + (ctx.evaluateScript("String(probe(1))")?.toString() ?? "?"))
        log.append("new with TypeError replaced: " + (ctx.evaluateScript(
            "(function () { var T = TypeError, ran = 0; TypeError = function () { ran++; return { fake: true }; }; try { new probe(9, 1, true, 'n', 2); } catch (e) { TypeError = T; return [ran, e instanceof T, e.message].join('|'); } TypeError = T; return 'no throw'; })()"
        )?.toString() ?? "?"))
        log.append("new: " + (ctx.evaluateScript(
            "(function () { try { new probe(9, 1, true, 'n', 2); return 'no throw'; } catch (e) { return [e instanceof TypeError, e.name, e.message, Object.keys(e).length, Object.getOwnPropertyNames(e).sort(), e.line, e.column, e.stack].join('|'); } })()"
        )?.toString() ?? "?"))
        return log
    }

    private static func describe(_ i: Int, _ d: Double, _ b: Bool, _ s: String, _ j: Int) -> String {
        "\(i)|\(d.bitPattern)|\(b)|\(s.debugDescription)|\(j)"
    }

    func testArgumentConversionMatchesTheBlockBridge() {
        let viaBlock = run { ctx, record in
            let fn: @convention(block) (Int, Double, Bool, String, Int) -> Void = { i, d, b, s, j in
                record(Self.describe(i, d, b, s, j))
            }
            ctx.setObject(fn, forKeyedSubscript: "probe" as NSString)
        }
        let viaFast = run { ctx, record in
            CouchFastFunction.define(ctx, "probe") { args in
                guard let i = args.int(0), let d = args.double(1), let b = args.bool(2), let s = args.string(3),
                      let j = args.int(4) else { return }
                record(Self.describe(i, d, b, s, j))
            }
        }
        XCTAssertEqual(viaFast.count, viaBlock.count)
        for (k, (fast, block)) in zip(viaFast, viaBlock).enumerated() where fast != block {
            XCTFail("entry \(k): fast \(fast) vs block \(block)")
        }
    }

    func testSaturatingIntMatchesTheBlockBridgeAtTheBoundaries() {
        XCTAssertEqual(CouchJSArgs.saturatingInt(.nan), 0)
        XCTAssertEqual(CouchJSArgs.saturatingInt(9_223_372_036_854_775_808.0), .max)
        XCTAssertEqual(CouchJSArgs.saturatingInt(-9_223_372_036_854_775_808.0), .min)
        XCTAssertEqual(CouchJSArgs.saturatingInt(9_223_372_036_854_774_784.0), 9_223_372_036_854_774_784)
        XCTAssertEqual(CouchJSArgs.saturatingInt(-0.9), 0)
    }

}
