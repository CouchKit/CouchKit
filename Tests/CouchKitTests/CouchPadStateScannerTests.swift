import XCTest
import Foundation
@testable import CouchKit

final class CouchPadStateScannerTests: XCTestCase {
    private var server: CouchPadServer!
    private var session: URLSession!
    private var sockets: [URLSessionWebSocketTask] = []

    override func tearDown() {
        sockets.forEach { $0.cancel(with: .normalClosure, reason: nil) }
        sockets = []
        server?.stop()
        server = nil
        session = nil
        super.tearDown()
    }

    // MARK: - Reference Oracle (matches CouchPadServer.processJSONPacketFallback)

    private struct DecodedPadState: Equatable {
        var name: String
        var rawMx: Double
        var rawMy: Double
        var rawRx: Double
        var rawRy: Double
        var mx: Double
        var my: Double
        var rx: Double
        var ry: Double
        var buttonsMask: Int
        var sentAtMs: Double?

        func bitEqual(to other: DecodedPadState) -> Bool {
            name == other.name
                && rawMx.bitPattern == other.rawMx.bitPattern
                && rawMy.bitPattern == other.rawMy.bitPattern
                && rawRx.bitPattern == other.rawRx.bitPattern
                && rawRy.bitPattern == other.rawRy.bitPattern
                && mx.bitPattern == other.mx.bitPattern
                && my.bitPattern == other.my.bitPattern
                && rx.bitPattern == other.rx.bitPattern
                && ry.bitPattern == other.ry.bitPattern
                && buttonsMask == other.buttonsMask
                && sentAtMs?.bitPattern == other.sentAtMs?.bitPattern
        }
    }

    private func referenceDecode(_ data: Data) -> DecodedPadState? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = obj["t"] as? String,
              kind == "s" else {
            return nil
        }
        let name = (obj["n"] as? String) ?? "Phone"
        let rawMx = (obj["mx"] as? Double) ?? 0
        let rawMy = (obj["my"] as? Double) ?? 0
        let rawRx = (obj["rx"] as? Double) ?? 0
        let rawRy = (obj["ry"] as? Double) ?? 0
        let b = (obj["b"] as? Int) ?? 0
        var sentAt: Double? = nil
        if let n = obj["c"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            let d = n.doubleValue
            if d.isFinite { sentAt = d }
        }
        return DecodedPadState(
            name: name,
            rawMx: rawMx,
            rawMy: rawMy,
            rawRx: rawRx,
            rawRy: rawRy,
            mx: max(-1, min(1, rawMx)),
            my: max(-1, min(1, rawMy)),
            rx: max(-1, min(1, rawRx)),
            ry: max(-1, min(1, rawRy)),
            buttonsMask: b,
            sentAtMs: sentAt
        )
    }

    private func scannerDecodeWithFallback(_ data: Data) -> (state: DecodedPadState?, usedFastPath: Bool) {
        let fastResult: DecodedPadState? = data.withUnsafeBytes { rawBuf in
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            guard case .state(let frame) = PadStateFrameScanner.scan(bytes) else {
                return nil
            }
            let name: String
            if let range = frame.nameRange {
                name = String(decoding: bytes[range], as: UTF8.self)
            } else {
                name = "Phone"
            }
            return DecodedPadState(
                name: name,
                rawMx: frame.mx,
                rawMy: frame.my,
                rawRx: frame.rx,
                rawRy: frame.ry,
                mx: max(-1, min(1, frame.mx)),
                my: max(-1, min(1, frame.my)),
                rx: max(-1, min(1, frame.rx)),
                ry: max(-1, min(1, frame.ry)),
                buttonsMask: frame.buttonsMask,
                sentAtMs: frame.sentAtMs
            )
        }
        if let fastResult {
            return (fastResult, true)
        }
        return (referenceDecode(data), false)
    }

    private func assertEquivalence(
        _ data: Data,
        expectFastPath: Bool? = nil,
        label: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let desc = label ?? String(decoding: data, as: UTF8.self)
        let ref = referenceDecode(data)
        let (actual, usedFastPath) = scannerDecodeWithFallback(data)
        if let expectFastPath {
            XCTAssertEqual(usedFastPath, expectFastPath, "fast-path expectation mismatch for: \(desc)", file: file, line: line)
        }
        if let ref, let actual {
            XCTAssertTrue(
                actual.bitEqual(to: ref),
                "decoded state mismatch for \(desc):\n  actual=\(actual)\n  ref   =\(ref)",
                file: file,
                line: line
            )
        } else {
            XCTAssertEqual(actual, ref, "accept/reject mismatch for: \(desc)", file: file, line: line)
        }
    }

    private func assertEquivalence(
        _ json: String,
        expectFastPath: Bool? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        assertEquivalence(Data(json.utf8), expectFastPath: expectFastPath, label: json, file: file, line: line)
    }

    // MARK: - Valid Payloads & Equivalence

    func testDefaultKeyOrderReorderedKeysAndOmittedFields() {
        let fastPayloads = [
            #"{"t":"s","mx":0.412,"my":-0.883,"rx":0,"ry":0,"b":5,"n":"Phone","c":12345.6}"#,
            #"{"t":"s","mx":0,"my":0,"rx":0,"ry":0,"b":0,"n":"Player 1"}"#,
            #"{"c":98765.4,"n":"P2","b":15,"ry":-0.25,"rx":0.75,"my":1,"mx":-1,"t":"s"}"#,
            #"{"mx":0.5,"t":"s","b":3}"#,
            #"{"t":"s"}"#,
            #"{"t":"s","n":""}"#,
            #"{"t":"s","n":null}"#,
            #"{"t":"s","n":42}"#,
            #"{"t":"s","n":true}"#,
            #"{"t":"s","n":false}"#,
            #"{"t":"s","mx":2.5,"my":-3.25,"rx":1.001,"ry":-1.001,"b":65535,"c":0}"#,
            #"{"t":"s","n":"José"}"#,
            #"{"t":"s","n":"玩家1"}"#,
            #"{"t":"s","n":"🎮🔥 Player"}"#,
            #"{"t":"s","n":"Player With A Very Long Name Over Sixteen Bytes"}"#,
        ]
        for json in fastPayloads {
            assertEquivalence(json, expectFastPath: true)
        }

        // Non-zero-based Data slice must work identically without index bugs.
        let wrapped = Data(#"PREFIX{"t":"s","mx":0.25,"my":-0.5,"b":9,"n":"Slice","c":42.5}SUFFIX"#.utf8)
        let slice = wrapped.dropFirst(6).dropLast(6)
        XCTAssertNotEqual(slice.startIndex, 0)
        assertEquivalence(slice, expectFastPath: true, label: "non-zero-start Data slice")
    }

    func testArbitraryWhitespaceHandling() {
        let validWS = [
            " { \"t\" : \"s\" , \"mx\" : 0.5 , \"my\" : -0.5 , \"b\" : 2 , \"n\" : \"Phone\" , \"c\" : 10.5 } ",
            "\t\r\n{\n\t\"t\":\r\n\"s\",\n\t\"mx\": 1,\n\t\"b\": 7\n}\r\n\t ",
            "{\"t\":\"s\"}\n",
        ]
        for json in validWS {
            assertEquivalence(json, expectFastPath: true)
        }

        // Non-RFC-8259 whitespace or BOM must fall back so JSONSerialization decides.
        let nonStandardWS: [(String, [UInt8])] = [
            ("UTF-8 BOM", [0xEF, 0xBB, 0xBF] + Array(#"{"t":"s"}"#.utf8)),
            ("vertical tab", Array(#"{"t":"s"}"#.utf8) + [0x0B]),
            ("form feed", Array(#"{"t":"s"}"#.utf8) + [0x0C]),
            ("NBSP", Array(#"{"t":"s"}"#.utf8) + [0xC2, 0xA0]),
            ("trailing NUL", Array(#"{"t":"s"}"#.utf8) + [0x00]),
        ]
        for (label, bytes) in nonStandardWS {
            assertEquivalence(Data(bytes), expectFastPath: false, label: label)
        }
    }

    func testNumericFormatsBoundariesAndCoercions() {
        // Fast-path numbers (exact Clinger binary64 + Int64 buttons).
        let fastCases = [
            #"{"t":"s","mx":0,"my":-0,"rx":-0.0,"ry":0.0,"b":0,"c":0}"#,
            #"{"t":"s","mx":-0e0,"my":0e0,"rx":1e0,"ry":-1e0,"b":-0,"c":0e100}"#,
            #"{"t":"s","mx":1.5e-2,"my":-3.25E+1,"rx":0.001e+5,"ry":1e-22,"c":1734730000123.5}"#,
            #"{"t":"s","mx":0.1,"my":0.2,"rx":0.3,"ry":0.12345678901234,"c":9007199254740991}"#,
            #"{"t":"s","mx":0.00000000000000001,"my":1e01,"rx":1e+00,"ry":1e-00}"#,
            #"{"t":"s","b":1,"mx":-1,"my":1}"#,
            #"{"t":"s","b":-1}"#,
            #"{"t":"s","b":9223372036854775807}"#,
            #"{"t":"s","b":-9223372036854775808}"#,
            #"{"t":"s","mx":"not-a-num","my":null,"b":"text","c":"text"}"#,
            #"{"t":"s","b":null,"c":null}"#,
            #"{"t":"s","c":true}"#,
            #"{"t":"s","c":false}"#,
        ]
        for json in fastCases {
            assertEquivalence(json, expectFastPath: true)
        }

        // Edge cases that must fall back cleanly to JSONSerialization for exact equivalence.
        let fallbackCases = [
            // Boolean-to-NSNumber coercion on axes and buttons.
            #"{"t":"s","mx":true,"my":false,"rx":true,"ry":false,"b":true,"c":false}"#,
            #"{"t":"s","b":false}"#,
            // Non-integer or overflowing b.
            #"{"t":"s","b":1.0}"#,
            #"{"t":"s","b":1.5}"#,
            #"{"t":"s","b":1e2}"#,
            #"{"t":"s","b":1e18}"#,
            #"{"t":"s","b":1e19}"#,
            #"{"t":"s","b":9223372036854775808}"#,
            #"{"t":"s","b":-9223372036854775809}"#,
            #"{"t":"s","b":18446744073709551615}"#,
            // >15 significant digits, >=18 fractional digits, or exponent outside Clinger [-22, 22].
            #"{"t":"s","mx":0.12345678901234567}"#,
            #"{"t":"s","mx":0.000000000000000000001}"#,
            #"{"t":"s","mx":0.00000000000000000000001}"#,
            #"{"t":"s","mx":1e308}"#,
            #"{"t":"s","mx":1e-324}"#,
            #"{"t":"s","mx":1e-400}"#,
            #"{"t":"s","c":1.7976931348623157e308}"#,
        ]
        for json in fallbackCases {
            assertEquivalence(json, expectFastPath: false)
        }
    }

    func testExtraUnknownKeysDuplicateKeysAndNestedValues() {
        // Extra flat scalar keys (e.g. seq, ts, tok, debug tags) stay on the fast path.
        let fastExtras = [
            #"{"t":"s","seq":42,"ts":1734730000123.5,"mx":0.2,"my":-0.3,"b":4,"n":"P1","c":500.1}"#,
            #"{"t":"s","tok":"abcd1234","extraStr":"hello","flag":true,"off":false,"nothing":null,"seq":1,"seq":2}"#,
            #"{"t":"s","é":"utf8-key","b":3}"#,
        ]
        for json in fastExtras {
            assertEquivalence(json, expectFastPath: true)
        }

        // Duplicate known keys or nested containers fall back cleanly.
        let fallbackExtras = [
            #"{"t":"s","mx":0.2,"mx":0.8}"#,
            #"{"t":"s","my":0.1,"my":-0.5}"#,
            #"{"t":"s","rx":0.1,"rx":0.2}"#,
            #"{"t":"s","ry":0.1,"ry":0.2}"#,
            #"{"t":"s","b":1,"b":2}"#,
            #"{"t":"s","b":1,"b":"x"}"#,
            #"{"t":"s","n":"A","n":"B"}"#,
            #"{"t":"s","c":10.5,"c":20.5}"#,
            #"{"t":"s","t":"s"}"#,
            #"{"t":"s","t":"hi"}"#,
            #"{"t":"hi","t":"s"}"#,
            #"{"t":"s","meta":{"seq":1,"nested":[1,2,3]},"b":2}"#,
            #"{"t":"s","axes":[0.1,0.2],"mx":0.5}"#,
            #"{"t":"s","n":{"first":"A"}}"#,
            #"{"t":"s","mx":[1]}"#,
            #"{"t":"s","b":{}}"#,
        ]
        for json in fallbackExtras {
            assertEquivalence(json, expectFastPath: false)
        }
    }

    func testEscapesAndNonStateMessagesFallback() {
        let fallbackCases = [
            // Unicode and standard escapes in keys, type, name, or unknown values.
            #"{"t":"\u0073","mx":0.5}"#,
            #"{"\u0074":"s","mx":0.5}"#,
            #"{"t":"s","\u006d\u0078":0.5}"#,
            #"{"t":"s","n":"A\"B"}"#,
            #"{"t":"s","n":"A\\B"}"#,
            #"{"t":"s","n":"Line1\nLine2"}"#,
            #"{"t":"s","n":"\u0050hone"}"#,
            #"{"t":"s","n":"\uD83C\uDFAE"}"#,
            #"{"t":"s","u":"escaped\tvalue"}"#,
            // Non-"s" message types.
            #"{"t":"hi","n":"Phone","tok":"deadbeef12345678"}"#,
            #"{"t":"ping","q":7,"c":123.5,"r":14.2}"#,
            #"{"t":"m","a":"bet","amount":50,"tok":"deadbeef"}"#,
            #"{"t":"bye"}"#,
            #"{"t":"unknown","mx":1}"#,
            #"{"t":123,"mx":1}"#,
            #"{"t":null,"mx":1}"#,
            #"{"mx":0.5,"b":1}"#,
            #"{}"#,
            #"[]"#,
            #""s""#,
            #"42"#,
        ]
        for json in fallbackCases {
            assertEquivalence(json, expectFastPath: false)
        }
    }

    // MARK: - Adversarial & Malformed Inputs

    func testAdversarialAndMalformedInputsNeverAcceptedByFastPath() {
        let malformedStrings = [
            "",
            "   \t\r\n",
            "{",
            "}",
            #"{"t""#,
            #"{"t":"#,
            #"{"t":"s""#,
            #"{"t":"s","#,
            #"{"t":"s",}"#,
            #"{"t":"s","b":1, }"#,
            #"{"t":"s",,"b":1}"#,
            #"{"t":"s" "b":1}"#,
            #"{"t":"s"} trailing"#,
            #"{"t":"s"}{"t":"s"}"#,
            #"{"t":"s"} // comment"#,
            #"{t:"s"}"#,
            #"{'t':'s'}"#,
            #"{"t":"s","mx":01}"#,
            #"{"t":"s","mx":-01}"#,
            #"{"t":"s","mx":00}"#,
            #"{"t":"s","b":01}"#,
            #"{"t":"s","u":01}"#,
            #"{"t":"s","mx":+1}"#,
            #"{"t":"s","mx":.5}"#,
            #"{"t":"s","mx":1.}"#,
            #"{"t":"s","mx":1.e2}"#,
            #"{"t":"s","mx":1e}"#,
            #"{"t":"s","mx":1e+}"#,
            #"{"t":"s","mx":1e-}"#,
            #"{"t":"s","mx":-}"#,
            #"{"t":"s","mx":NaN}"#,
            #"{"t":"s","mx":Infinity}"#,
            #"{"t":"s","mx":-Infinity}"#,
            #"{"t":"s","mx":123abc}"#,
            #"{"t":"s","mx":1.2.3}"#,
            #"{"t":"s","b":1abc}"#,
            #"{"t":"s","c":1e309}"#,
            #"{"t":"s","mx":1e309}"#,
            #"{"t":"s","u":1e309}"#,
            #"{"t":"s","u":1.7976931348623159e308}"#,
            #"{"t":"s","u":0e99999999}"#,
            #"{"t":"s","u":1e-99999999}"#,
            #"{"t":"s","mx":1e00000000000000000000000000001}"#,
            #"{"t":"s","u":tru}"#,
            #"{"t":"s","u":fals}"#,
            #"{"t":"s","u":nul}"#,
            #"{"t":"s","u":truefalse}"#,
            #"{"t":"s","u":True}"#,
            #"{"t":"s","u":NULL}"#,
            #"{"t":"s","n":"unterminated"#,
            #"{"t":"s","n":"bad\qescape"}"#,
            // Deeply nested containers (must fall back cleanly without recursion).
            #"{"t":"s","u":"# + String(repeating: "[", count: 512) + String(repeating: "]", count: 512) + "}",
            #"{"t":"s","u":"# + String(repeating: "{\"a\":", count: 256) + "1" + String(repeating: "}", count: 256) + "}",
        ]
        for json in malformedStrings {
            assertEquivalence(json, expectFastPath: false)
        }

        // Raw control characters 0x00...0x1F inside strings must never hit fast path and must match JSONSerialization (reject).
        for ctrl: UInt8 in 0x00...0x1F {
            let inName = Data(Array(#"{"t":"s","n":"a"#.utf8) + [ctrl] + Array(#"b"}"#.utf8))
            assertEquivalence(inName, expectFastPath: false, label: "raw ctrl 0x\(String(ctrl, radix: 16)) in n")
            XCTAssertNil(referenceDecode(inName))

            let inUnknownKey = Data(Array(#"{"t":"s","k"#.utf8) + [ctrl] + Array(#"":1}"#.utf8))
            assertEquivalence(inUnknownKey, expectFastPath: false, label: "raw ctrl 0x\(String(ctrl, radix: 16)) in key")
            XCTAssertNil(referenceDecode(inUnknownKey))

            let inUnknownVal = Data(Array(#"{"t":"s","u":"a"#.utf8) + [ctrl] + Array(#"b"}"#.utf8))
            assertEquivalence(inUnknownVal, expectFastPath: false, label: "raw ctrl 0x\(String(ctrl, radix: 16)) in unknown")
            XCTAssertNil(referenceDecode(inUnknownVal))
        }

        // Invalid / truncated / overlong / surrogate / out-of-range UTF-8 byte sequences.
        let invalidUTF8: [(String, [UInt8])] = [
            ("lone continuation 0x80", [0x80]),
            ("lone continuation 0xBF", [0xBF]),
            ("overlong 2-byte 0xC0 0xAF", [0xC0, 0xAF]),
            ("overlong 2-byte 0xC1 0x80", [0xC1, 0x80]),
            ("truncated 2-byte", [0xC2]),
            ("bad 2-byte continuation", [0xC2, 0x41]),
            ("overlong 3-byte 0xE0 0x9F 0x80", [0xE0, 0x9F, 0x80]),
            ("truncated 3-byte", [0xE2, 0x82]),
            ("UTF-16 high surrogate U+D800", [0xED, 0xA0, 0x80]),
            ("UTF-16 low surrogate U+DFFF", [0xED, 0xBF, 0xBF]),
            ("overlong 4-byte 0xF0 0x8F 0x80 0x80", [0xF0, 0x8F, 0x80, 0x80]),
            ("above U+10FFFF 0xF4 0x90 0x80 0x80", [0xF4, 0x90, 0x80, 0x80]),
            ("truncated 4-byte", [0xF0, 0x9F, 0x8E]),
            ("0xF5 lead byte", [0xF5, 0x80, 0x80, 0x80]),
            ("0xFF byte", [0xFF]),
        ]
        for (label, badBytes) in invalidUTF8 {
            let inName = Data(Array(#"{"t":"s","n":""#.utf8) + badBytes + Array(#""}"#.utf8))
            assertEquivalence(inName, expectFastPath: false, label: "invalid UTF-8 (\(label)) in n")
            XCTAssertNil(referenceDecode(inName))

            let inUnknown = Data(Array(#"{"t":"s","u":""#.utf8) + badBytes + Array(#""}"#.utf8))
            assertEquivalence(inUnknown, expectFastPath: false, label: "invalid UTF-8 (\(label)) in u")
            XCTAssertNil(referenceDecode(inUnknown))
        }
    }

    func testRandomizedEquivalenceFuzz() {
        var rng: UInt64 = 0xC00C_4B17_5CA4_0001
        func next() -> UInt64 {
            rng ^= rng << 13
            rng ^= rng >> 7
            rng ^= rng << 17
            return rng
        }

        let names = ["Phone", "P1", "Player 16", "", "José", "🎮 Pad", "Long Controller Name 12345"]
        let wsChoices = ["", " ", "  ", "\t", "\n", "\r\n "]

        for _ in 0..<2_000 {
            var pairs: [String] = [#""t":"s""#]
            let mask = next()

            if (mask & 1) != 0 {
                let sign = (next() & 1) == 0 ? "" : "-"
                let val = Double(next() % 2_000) / 1000.0
                pairs.append(#""mx":\#(sign)\#(String(format: "%.3f", val))"#)
            }
            if (mask & 2) != 0 {
                let mantissa = next() % 1_000_000
                let exp = Int(next() % 11) - 5 // -5...5
                let sign = (next() & 1) == 0 ? "" : "-"
                pairs.append(#""my":\#(sign)\#(mantissa)e\#(exp)"#)
            }
            if (mask & 4) != 0 {
                pairs.append(#""rx":\#(Int64(bitPattern: next()) % 3)"#)
            }
            if (mask & 8) != 0 {
                let v = Double(Int(next() % 2001) - 1000) / 1000.0
                pairs.append(#""ry":\#(v)"#)
            }
            if (mask & 16) != 0 {
                let b = Int(next() % 65536) * ((next() & 7) == 0 ? -1 : 1)
                pairs.append(#""b":\#(b)"#)
            }
            if (mask & 32) != 0 {
                let n = names[Int(next() % UInt64(names.count))]
                pairs.append(#""n":"\#(n)""#)
            }
            if (mask & 64) != 0 {
                let c = Double(next() % 100_000_000) / 10.0
                pairs.append(#""c":\#(c)"#)
            }
            if (mask & 128) != 0 {
                pairs.append(#""seq":\#(next() % 10_000_000)"#)
            }
            if (mask & 256) != 0 {
                pairs.append(#""ts":\#(Double(next() % 1_000_000) / 10.0)"#)
            }

            // Fisher-Yates shuffle of key order.
            for idx in stride(from: pairs.count - 1, through: 1, by: -1) {
                let j = Int(next() % UInt64(idx + 1))
                pairs.swapAt(idx, j)
            }

            let ws0 = wsChoices[Int(next() % UInt64(wsChoices.count))]
            let ws1 = wsChoices[Int(next() % UInt64(wsChoices.count))]
            let json = "\(ws0){\(ws1)\(pairs.joined(separator: ",\(ws1)"))\(ws1)}\(ws0)"
            assertEquivalence(json, expectFastPath: true)
        }
    }

    // MARK: - Live Loopback Integration Through CouchPadServer

    func testLoopbackServerAppliesFastAndFallbackStateFramesIdentically() throws {
        server = CouchPadServer(config: CouchPadConfig(
            queueLabel: "couchkit.tests.pad-scanner",
            httpPort: 0,
            maxSeats: 4
        ))
        var customMessages: [String] = []
        server.onEvent = { event in
            if case .message(_, _, let raw) = event {
                customMessages.append(raw)
            }
        }
        server.start()
        waitUntil { self.server.boundHTTPPort != 0 }
        try XCTSkipIf(server.boundHTTPPort == 0, "HTTP listener never became ready")
        session = URLSession(configuration: .ephemeral)

        let url = try XCTUnwrap(URL(string: "ws://127.0.0.1:\(server.boundHTTPPort)/ws"))
        let task = session.webSocketTask(with: url)
        task.resume()
        sockets.append(task)

        try sendRawText(task, #"{"t":"hi","n":"Player One Long Name","tok":"scanner-tok-1"}"#)
        let helloReply = try receiveJSON(task)
        XCTAssertEqual(helloReply["t"] as? String, "ok")
        let slot = try XCTUnwrap(helloReply["slot"] as? Int) - 1

        // 1. Fast-path frame preserving the >15-byte name without reallocation, plus axis clamping and button tap.
        try sendRawText(task, #"{"t":"s","mx":2.5,"my":-3.0,"rx":0.25,"ry":-0.75,"b":5,"n":"Player One Long Name","c":100.5}"#)
        waitUntil { (self.server.seatStats().first?.samples ?? 0) >= 1 }
        let pad1 = try XCTUnwrap(server.activePads(frame: 1)[slot])
        XCTAssertEqual(pad1.name, "Player One Long Name")
        XCTAssertEqual(pad1.mx, 1.0)
        XCTAssertEqual(pad1.my, -1.0)
        XCTAssertEqual(pad1.rx, 0.25)
        XCTAssertEqual(pad1.ry, -0.75)
        XCTAssertEqual(pad1.buttonsMask, 5)

        // 2. Fast-path frame updating to a UTF-8 name, then omitted name defaulting back to "Phone".
        try sendRawText(task, #"{"t":"s","mx":-0.4,"my":0.6,"b":0,"n":"José 🎮","c":116.5}"#)
        waitUntil { (self.server.seatStats().first?.samples ?? 0) >= 2 }
        XCTAssertEqual(server.activePads(frame: 2)[slot]?.name, "José 🎮")
        XCTAssertEqual(server.activePads(frame: 2)[slot]?.mx, -0.4)

        try sendRawText(task, #"{"t":"s","b":2,"c":132.5}"#)
        waitUntil { (self.server.seatStats().first?.samples ?? 0) >= 3 }
        XCTAssertEqual(server.activePads(frame: 3)[slot]?.name, "Phone")
        XCTAssertEqual(server.activePads(frame: 3)[slot]?.buttonsMask, 2)

        // 3. Fallback frame with escaped name and boolean c (ignored by telemetry).
        try sendRawText(task, #"{"t":"s","mx":0.125,"b":8,"n":"A\"B","c":false}"#)
        waitUntil { (self.server.seatStats().first?.samples ?? 0) >= 4 }
        let pad4 = try XCTUnwrap(server.activePads(frame: 4)[slot])
        XCTAssertEqual(pad4.name, #"A"B"#)
        XCTAssertEqual(pad4.mx, 0.125)
        XCTAssertEqual(pad4.buttonsMask, 8)

        // 4. Malformed frame is ignored without corrupting state or disconnecting; ping & custom message still work.
        try sendRawText(task, #"{"t":"s","mx":01,"b":999}"#)
        try sendRawText(task, #"{"t":"ping","q":9,"c":200.0}"#)
        let pong = try receiveJSON(task)
        XCTAssertEqual(pong["t"] as? String, "pong")
        XCTAssertEqual(pong["q"] as? Int, 9)
        XCTAssertEqual(server.seatStats().first?.samples, 4, "malformed frame must not increment samples")
        XCTAssertEqual(server.activePads(frame: 5)[slot]?.buttonsMask, 8)

        try sendRawText(task, #"{"t":"m","a":"ready"}"#)
        waitUntil { customMessages.count >= 1 }
        XCTAssertEqual(customMessages.first, #"{"t":"m","a":"ready"}"#)
    }

    // MARK: - 16-Seat x 60 Hz Throughput Microbenchmark

    func testSixteenSeatSixtyHzThroughputComparison() {
        // 16 distinct realistic phone controller state frames (960 frames/sec at 16 seats x 60 Hz).
        let seatFrames: [Data] = (0..<16).map { seat in
            let mx = String(format: "%.3f", sin(Double(seat + 1) * 0.43))
            let my = String(format: "%.3f", cos(Double(seat + 1) * 0.37))
            let b = (seat & 1 == 0) ? (1 << (seat % 6)) : 0
            let c = String(format: "%.1f", 12345.0 + Double(seat) * 16.6)
            return Data(#"{"t":"s","mx":\#(mx),"my":\#(my),"rx":0,"ry":0,"b":\#(b),"n":"Player \#(seat + 1)","c":\#(c)}"#.utf8)
        }

        let iterations = 10_000
        let warmup = 500

        // Warmup both paths.
        for i in 0..<warmup {
            let data = seatFrames[i & 15]
            _ = PadStateFrameScanner.scan(data)
            autoreleasepool {
                _ = try? JSONSerialization.jsonObject(with: data)
            }
        }

        // Measure zero-allocation scanner.
        var fastChecksum: Double = 0
        var fastMaskSum = 0
        var fastHits = 0
        let fastStart = DispatchTime.now().uptimeNanoseconds
        for i in 0..<iterations {
            let data = seatFrames[i & 15]
            data.withUnsafeBytes { rawBuf in
                let bytes = rawBuf.bindMemory(to: UInt8.self)
                if case .state(let frame) = PadStateFrameScanner.scan(bytes) {
                    fastHits &+= 1
                    fastChecksum += max(-1, min(1, frame.mx)) + max(-1, min(1, frame.my)) + (frame.sentAtMs ?? 0)
                    fastMaskSum &+= frame.buttonsMask
                }
            }
        }
        let fastElapsedNs = DispatchTime.now().uptimeNanoseconds - fastStart

        // Measure JSONSerialization baseline.
        var refChecksum: Double = 0
        var refMaskSum = 0
        var refHits = 0
        let refStart = DispatchTime.now().uptimeNanoseconds
        for i in 0..<iterations {
            let data = seatFrames[i & 15]
            autoreleasepool {
                if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   (obj["t"] as? String) == "s" {
                    refHits &+= 1
                    let mx = (obj["mx"] as? Double) ?? 0
                    let my = (obj["my"] as? Double) ?? 0
                    let b = (obj["b"] as? Int) ?? 0
                    let c: Double
                    if let n = obj["c"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite {
                        c = n.doubleValue
                    } else {
                        c = 0
                    }
                    refChecksum += max(-1, min(1, mx)) + max(-1, min(1, my)) + c
                    refMaskSum &+= b
                }
            }
        }
        let refElapsedNs = DispatchTime.now().uptimeNanoseconds - refStart

        XCTAssertEqual(fastHits, iterations)
        XCTAssertEqual(refHits, iterations)
        XCTAssertEqual(fastMaskSum, refMaskSum)
        XCTAssertEqual(fastChecksum, refChecksum, accuracy: 1e-9)

        let fastNsPerFrame = Double(fastElapsedNs) / Double(iterations)
        let refNsPerFrame = Double(refElapsedNs) / Double(iterations)
        let speedup = refNsPerFrame / max(1.0, fastNsPerFrame)
        print(String(
            format: "PadStateFrameScanner bench (%d frames, 16 seats x 60 Hz): scanner=%.1f ns/frame (%.2f ms) vs JSONSerialization=%.1f ns/frame (%.2f ms) -> %.2fx speedup",
            iterations,
            fastNsPerFrame,
            Double(fastElapsedNs) / 1_000_000.0,
            refNsPerFrame,
            Double(refElapsedNs) / 1_000_000.0,
            speedup
        ))
    }

    // MARK: - Helpers

    private func sendRawText(_ task: URLSessionWebSocketTask, _ text: String) throws {
        let sent = expectation(description: "ws send")
        task.send(.string(text)) { _ in sent.fulfill() }
        wait(for: [sent], timeout: 5)
    }

    private func receiveJSON(_ task: URLSessionWebSocketTask) throws -> [String: Any] {
        let got = expectation(description: "ws receive")
        var text = ""
        task.receive { result in
            if case .success(.string(let s)) = result { text = s }
            got.fulfill()
        }
        wait(for: [got], timeout: 5)
        return (try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.002))
        }
    }
}
