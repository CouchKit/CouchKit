import Foundation

/// Decoded fields of a flat `{"t":"s", ...}` phone controller state frame.
struct PadStateFrame: Equatable, Sendable {
    var mx: Double
    var my: Double
    var rx: Double
    var ry: Double
    var buttonsMask: Int
    var sentAtMs: Double?
    /// 0-based UTF-8 byte range of `"n"` inside the scanned buffer, or `nil` when `"n"` was absent or non-string (default `"Phone"`).
    var nameRange: Range<Int>?

    static let empty = PadStateFrame(
        mx: 0,
        my: 0,
        rx: 0,
        ry: 0,
        buttonsMask: 0,
        sentAtMs: nil,
        nameRange: nil
    )
}

enum PadStateScanResult: Equatable, Sendable {
    case state(PadStateFrame)
    case fallback
}

/// Zero-allocation UTF-8 scanner for hot 60 Hz `{"t":"s", ...}` phone state frames.
///
/// Returns `.state(frame)` only for strictly valid RFC 8259 flat JSON objects whose decoded fields are guaranteed
/// to match `JSONSerialization.jsonObject` + `CouchPadServer`'s coercion rules identically. Any other message type,
/// escaped string, duplicate known key, nested container, boolean-to-number coercion, high-precision/extreme number,
/// or malformed syntax returns `.fallback` so `JSONSerialization` handles it identically.
struct PadStateFrameScanner {
    private enum JSONByte {
        static let tab: UInt8 = 0x09        // '\t'
        static let lf: UInt8 = 0x0A         // '\n'
        static let cr: UInt8 = 0x0D         // '\r'
        static let space: UInt8 = 0x20      // ' '
        static let quote: UInt8 = 0x22      // '"'
        static let plus: UInt8 = 0x2B       // '+'
        static let comma: UInt8 = 0x2C      // ','
        static let minus: UInt8 = 0x2D      // '-'
        static let dot: UInt8 = 0x2E        // '.'
        static let zero: UInt8 = 0x30       // '0'
        static let one: UInt8 = 0x31        // '1'
        static let nine: UInt8 = 0x39       // '9'
        static let colon: UInt8 = 0x3A      // ':'
        static let upperE: UInt8 = 0x45     // 'E'
        static let backslash: UInt8 = 0x5C  // '\\'
        static let lowerE: UInt8 = 0x65     // 'e'
        static let lbrace: UInt8 = 0x7B     // '{'
        static let rbrace: UInt8 = 0x7D     // '}'
    }

    private enum KnownKey: UInt8 {
        case t  = 0b0000_0001
        case mx = 0b0000_0010
        case my = 0b0000_0100
        case rx = 0b0000_1000
        case ry = 0b0001_0000
        case b  = 0b0010_0000
        case n  = 0b0100_0000
        case c  = 0b1000_0000
    }

    // 2^53 - 1 = 9_007_199_254_740_991: every integer in 0...maxExactMantissa is exact as IEEE-754 binary64.
    private static let maxMantissaDiv10: UInt64 = 900_719_925_474_099
    private static let maxMantissaMod10: UInt64 = 1

    // Exact IEEE-754 binary64 powers of 10 (5^22 < 2^53), enabling Clinger's single-rounding fast path.
    private static let pow10: (
        Double, Double, Double, Double, Double, Double, Double, Double,
        Double, Double, Double, Double, Double, Double, Double, Double,
        Double, Double, Double, Double, Double, Double, Double
    ) = (
        1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7,
        1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15,
        1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22
    )

    @inline(__always)
    private static func powerOf10(_ exp: Int) -> Double {
        withUnsafeBytes(of: pow10) { raw in
            raw.bindMemory(to: Double.self)[exp]
        }
    }

    static func scan(_ data: Data) -> PadStateScanResult {
        data.withUnsafeBytes { rawBuf in
            scan(rawBuf.bindMemory(to: UInt8.self))
        }
    }

    static func scan(_ bytes: UnsafeBufferPointer<UInt8>) -> PadStateScanResult {
        let count = bytes.count
        var i = 0
        skipWhitespace(bytes, index: &i)
        guard i < count, bytes[i] == JSONByte.lbrace else { return .fallback }
        i &+= 1
        skipWhitespace(bytes, index: &i)
        // Empty object cannot contain "t":"s".
        guard i < count, bytes[i] == JSONByte.quote else { return .fallback }

        var frame = PadStateFrame.empty
        var seenKeys: UInt8 = 0

        while true {
            guard let keyRange = scanSimpleString(bytes, index: &i) else { return .fallback }
            skipWhitespace(bytes, index: &i)
            guard i < count, bytes[i] == JSONByte.colon else { return .fallback }
            i &+= 1
            skipWhitespace(bytes, index: &i)
            guard i < count else { return .fallback }

            let knownKey = classifyKey(bytes, range: keyRange)
            if let key = knownKey {
                // Duplicate known keys may be resolved differently across Foundation versions; fall back.
                if (seenKeys & key.rawValue) != 0 { return .fallback }
                seenKeys |= key.rawValue
            }

            let valByte = bytes[i]
            if let key = knownKey {
                switch key {
                case .t:
                    // Only exact unescaped "s" stays on the fast path.
                    guard count - i >= 3,
                          bytes[i] == JSONByte.quote,
                          bytes[i &+ 1] == 0x73, // 's'
                          bytes[i &+ 2] == JSONByte.quote else {
                        return .fallback
                    }
                    i &+= 3

                case .mx, .my, .rx, .ry:
                    if valByte == JSONByte.minus || (valByte >= JSONByte.zero && valByte <= JSONByte.nine) {
                        guard let d = scanDouble(bytes, index: &i) else { return .fallback }
                        switch key {
                        case .mx: frame.mx = d
                        case .my: frame.my = d
                        case .rx: frame.rx = d
                        case .ry: frame.ry = d
                        default: break
                        }
                    } else if valByte == JSONByte.quote {
                        guard scanSimpleString(bytes, index: &i) != nil else { return .fallback }
                    } else if valByte == 0x6E { // 'n' -> null
                        guard scanNull(bytes, index: &i) else { return .fallback }
                    } else {
                        // Booleans bridge to Double via NSNumber; nested containers & invalid tokens fall back too.
                        return .fallback
                    }

                case .b:
                    if valByte == JSONByte.minus || (valByte >= JSONByte.zero && valByte <= JSONByte.nine) {
                        guard let v = scanInt(bytes, index: &i) else { return .fallback }
                        frame.buttonsMask = v
                    } else if valByte == JSONByte.quote {
                        guard scanSimpleString(bytes, index: &i) != nil else { return .fallback }
                    } else if valByte == 0x6E { // 'n' -> null
                        guard scanNull(bytes, index: &i) else { return .fallback }
                    } else {
                        // Booleans bridge to Int via NSNumber; floats/containers/invalid tokens fall back.
                        return .fallback
                    }

                case .n:
                    if valByte == JSONByte.quote {
                        guard let range = scanSimpleString(bytes, index: &i) else { return .fallback }
                        frame.nameRange = range
                    } else {
                        guard skipScalarValue(bytes, index: &i) else { return .fallback }
                        frame.nameRange = nil
                    }

                case .c:
                    if valByte == JSONByte.minus || (valByte >= JSONByte.zero && valByte <= JSONByte.nine) {
                        guard let d = scanDouble(bytes, index: &i) else { return .fallback }
                        frame.sentAtMs = d
                    } else {
                        // CouchPadServer.jsonNumber ignores CFBoolean, strings, and null.
                        guard skipScalarValue(bytes, index: &i) else { return .fallback }
                        frame.sentAtMs = nil
                    }
                }
            } else {
                guard skipScalarValue(bytes, index: &i) else { return .fallback }
            }

            skipWhitespace(bytes, index: &i)
            guard i < count else { return .fallback }
            let sep = bytes[i]
            if sep == JSONByte.comma {
                i &+= 1
                skipWhitespace(bytes, index: &i)
                // Require another string key (rejects trailing commas before '}').
                guard i < count, bytes[i] == JSONByte.quote else { return .fallback }
            } else if sep == JSONByte.rbrace {
                i &+= 1
                break
            } else {
                return .fallback
            }
        }

        skipWhitespace(bytes, index: &i)
        guard i == count else { return .fallback }
        guard (seenKeys & KnownKey.t.rawValue) != 0 else { return .fallback }
        return .state(frame)
    }

    @inline(__always)
    private static func skipWhitespace(_ bytes: UnsafeBufferPointer<UInt8>, index i: inout Int) {
        let count = bytes.count
        while i < count {
            let b = bytes[i]
            if b == JSONByte.space || b == JSONByte.tab || b == JSONByte.lf || b == JSONByte.cr {
                i &+= 1
            } else {
                break
            }
        }
    }

    @inline(__always)
    private static func classifyKey(_ bytes: UnsafeBufferPointer<UInt8>, range: Range<Int>) -> KnownKey? {
        let len = range.upperBound &- range.lowerBound
        if len == 1 {
            switch bytes[range.lowerBound] {
            case 0x74: return .t // 't'
            case 0x62: return .b // 'b'
            case 0x6E: return .n // 'n'
            case 0x63: return .c // 'c'
            default: return nil
            }
        }
        if len == 2 {
            let b0 = bytes[range.lowerBound]
            let b1 = bytes[range.lowerBound &+ 1]
            if b0 == 0x6D { // 'm'
                if b1 == 0x78 { return .mx } // 'x'
                if b1 == 0x79 { return .my } // 'y'
            } else if b0 == 0x72 { // 'r'
                if b1 == 0x78 { return .rx } // 'x'
                if b1 == 0x79 { return .ry } // 'y'
            }
        }
        return nil
    }

    @inline(__always)
    private static func scanSimpleString(
        _ bytes: UnsafeBufferPointer<UInt8>,
        index i: inout Int
    ) -> Range<Int>? {
        let count = bytes.count
        guard i < count, bytes[i] == JSONByte.quote else { return nil }
        i &+= 1
        let start = i
        while i < count {
            let b = bytes[i]
            if b == JSONByte.quote {
                let end = i
                i &+= 1
                return start..<end
            }
            if b < 0x20 || b == JSONByte.backslash {
                return nil
            }
            if b < 0x80 {
                i &+= 1
                continue
            }
            // RFC 3629 strict UTF-8 multi-byte validation (no overlongs, surrogates, or > U+10FFFF).
            if b >= 0xC2 && b <= 0xDF {
                guard count - i > 1 else { return nil }
                guard (bytes[i &+ 1] & 0xC0) == 0x80 else { return nil }
                i &+= 2
            } else if b >= 0xE0 && b <= 0xEF {
                guard count - i > 2 else { return nil }
                let b1 = bytes[i &+ 1]
                let b2 = bytes[i &+ 2]
                guard (b2 & 0xC0) == 0x80 else { return nil }
                if b == 0xE0 {
                    guard b1 >= 0xA0 && b1 <= 0xBF else { return nil }
                } else if b == 0xED {
                    guard b1 >= 0x80 && b1 <= 0x9F else { return nil }
                } else {
                    guard (b1 & 0xC0) == 0x80 else { return nil }
                }
                i &+= 3
            } else if b >= 0xF0 && b <= 0xF4 {
                guard count - i > 3 else { return nil }
                let b1 = bytes[i &+ 1]
                let b2 = bytes[i &+ 2]
                let b3 = bytes[i &+ 3]
                guard (b2 & 0xC0) == 0x80, (b3 & 0xC0) == 0x80 else { return nil }
                if b == 0xF0 {
                    guard b1 >= 0x90 && b1 <= 0xBF else { return nil }
                } else if b == 0xF4 {
                    guard b1 >= 0x80 && b1 <= 0x8F else { return nil }
                } else {
                    guard (b1 & 0xC0) == 0x80 else { return nil }
                }
                i &+= 4
            } else {
                return nil
            }
        }
        return nil
    }

    @inline(__always)
    private static func scanTrue(_ bytes: UnsafeBufferPointer<UInt8>, index i: inout Int) -> Bool {
        guard bytes.count - i >= 4,
              bytes[i] == 0x74, bytes[i &+ 1] == 0x72, bytes[i &+ 2] == 0x75, bytes[i &+ 3] == 0x65 else {
            return false
        }
        i &+= 4
        return true
    }

    @inline(__always)
    private static func scanFalse(_ bytes: UnsafeBufferPointer<UInt8>, index i: inout Int) -> Bool {
        guard bytes.count - i >= 5,
              bytes[i] == 0x66, bytes[i &+ 1] == 0x61, bytes[i &+ 2] == 0x6C, bytes[i &+ 3] == 0x73, bytes[i &+ 4] == 0x65 else {
            return false
        }
        i &+= 5
        return true
    }

    @inline(__always)
    private static func scanNull(_ bytes: UnsafeBufferPointer<UInt8>, index i: inout Int) -> Bool {
        guard bytes.count - i >= 4,
              bytes[i] == 0x6E, bytes[i &+ 1] == 0x75, bytes[i &+ 2] == 0x6C, bytes[i &+ 3] == 0x6C else {
            return false
        }
        i &+= 4
        return true
    }

    private static func skipScalarValue(_ bytes: UnsafeBufferPointer<UInt8>, index i: inout Int) -> Bool {
        let b = bytes[i]
        if b == JSONByte.quote {
            return scanSimpleString(bytes, index: &i) != nil
        }
        if b == JSONByte.minus || (b >= JSONByte.zero && b <= JSONByte.nine) {
            return scanDouble(bytes, index: &i) != nil
        }
        if b == 0x74 { return scanTrue(bytes, index: &i) }
        if b == 0x66 { return scanFalse(bytes, index: &i) }
        if b == 0x6E { return scanNull(bytes, index: &i) }
        return false
    }

    private static func scanInt(_ bytes: UnsafeBufferPointer<UInt8>, index i: inout Int) -> Int? {
        let count = bytes.count
        guard i < count else { return nil }

        var isNegative = false
        if bytes[i] == JSONByte.minus {
            isNegative = true
            i &+= 1
            guard i < count else { return nil }
        }

        let maxMag: UInt64 = isNegative ? (UInt64(Int.max) &+ 1) : UInt64(Int.max)
        let maxDiv10 = maxMag / 10
        let maxMod10 = maxMag % 10
        var mag: UInt64 = 0

        let first = bytes[i]
        if first == JSONByte.zero {
            i &+= 1
            if i < count {
                let next = bytes[i]
                if next >= JSONByte.zero && next <= JSONByte.nine {
                    return nil
                }
            }
        } else if first >= JSONByte.one && first <= JSONByte.nine {
            mag = UInt64(first &- JSONByte.zero)
            i &+= 1
            while i < count {
                let b = bytes[i]
                guard b >= JSONByte.zero && b <= JSONByte.nine else { break }
                let d = UInt64(b &- JSONByte.zero)
                if mag < maxDiv10 || (mag == maxDiv10 && d <= maxMod10) {
                    mag = mag &* 10 &+ d
                } else {
                    return nil
                }
                i &+= 1
            }
        } else {
            return nil
        }

        // Fractional or exponential forms (e.g. 1.0, 1.5, 1e2) fall back to JSONSerialization.
        if i < count {
            let next = bytes[i]
            if next == JSONByte.dot || next == JSONByte.lowerE || next == JSONByte.upperE {
                return nil
            }
        }

        if isNegative {
            if mag == 0 { return 0 }
            if mag == UInt64(Int.max) &+ 1 { return Int.min }
            return -Int(mag)
        }
        return Int(mag)
    }

    private static func scanDouble(_ bytes: UnsafeBufferPointer<UInt8>, index i: inout Int) -> Double? {
        let count = bytes.count
        guard i < count else { return nil }
        let startIndex = i

        var isNegative = false
        if bytes[i] == JSONByte.minus {
            isNegative = true
            i &+= 1
            guard i < count else { return nil }
        }

        var mantissa: UInt64 = 0
        var scale = 0
        var hasFrac = false
        var hasExp = false

        let first = bytes[i]
        if first == JSONByte.zero {
            i &+= 1
            if i < count {
                let next = bytes[i]
                if next >= JSONByte.zero && next <= JSONByte.nine {
                    return nil
                }
            }
        } else if first >= JSONByte.one && first <= JSONByte.nine {
            mantissa = UInt64(first &- JSONByte.zero)
            i &+= 1
            while i < count {
                let b = bytes[i]
                guard b >= JSONByte.zero && b <= JSONByte.nine else { break }
                let d = UInt64(b &- JSONByte.zero)
                if mantissa < maxMantissaDiv10 || (mantissa == maxMantissaDiv10 && d <= maxMantissaMod10) {
                    mantissa = mantissa &* 10 &+ d
                } else {
                    return nil
                }
                i &+= 1
            }
        } else {
            return nil
        }

        if i < count && bytes[i] == JSONByte.dot {
            hasFrac = true
            i &+= 1
            guard i < count else { return nil }
            let fracFirst = bytes[i]
            guard fracFirst >= JSONByte.zero && fracFirst <= JSONByte.nine else { return nil }
            var fracDigits = 0
            while i < count {
                let b = bytes[i]
                guard b >= JSONByte.zero && b <= JSONByte.nine else { break }
                fracDigits &+= 1
                // Foundation's JSONSerialization diverges by 1 ULP on >=18 fractional digits; fall back for bit-exact parity.
                if fracDigits > 17 { return nil }
                let d = UInt64(b &- JSONByte.zero)
                if mantissa != 0 || d != 0 {
                    if mantissa < maxMantissaDiv10 || (mantissa == maxMantissaDiv10 && d <= maxMantissaMod10) {
                        mantissa = mantissa &* 10 &+ d
                    } else {
                        return nil
                    }
                }
                scale &-= 1
                i &+= 1
            }
        }

        var expPart = 0
        if i < count && (bytes[i] == JSONByte.lowerE || bytes[i] == JSONByte.upperE) {
            hasExp = true
            i &+= 1
            guard i < count else { return nil }
            var expNeg = false
            if bytes[i] == JSONByte.minus {
                expNeg = true
                i &+= 1
            } else if bytes[i] == JSONByte.plus {
                i &+= 1
            }
            guard i < count else { return nil }
            let expFirst = bytes[i]
            guard expFirst >= JSONByte.zero && expFirst <= JSONByte.nine else { return nil }
            var expDigits = 0
            var expMag = 0
            while i < count {
                let b = bytes[i]
                guard b >= JSONByte.zero && b <= JSONByte.nine else { break }
                expDigits &+= 1
                if expDigits > 4 { return nil }
                expMag = expMag &* 10 &+ Int(b &- JSONByte.zero)
                if expMag > 100 { return nil }
                i &+= 1
            }
            expPart = expNeg ? -expMag : expMag
        }

        if i &- startIndex > 32 { return nil }

        if mantissa == 0 {
            // Matches JSONSerialization: -0 parses as integer 0 (+0.0), while -0.0 and -0e0 parse as -0.0.
            return (isNegative && (hasFrac || hasExp)) ? -0.0 : 0.0
        }

        let exp10 = scale &+ expPart
        guard exp10 >= -22 && exp10 <= 22 else { return nil }

        var value = Double(mantissa)
        if exp10 > 0 {
            value *= powerOf10(exp10)
        } else if exp10 < 0 {
            value /= powerOf10(-exp10)
        }
        return isNegative ? -value : value
    }
}
