import CoreGraphics
import CoreImage
import Foundation
import JavaScriptCore
import Metal
import XCTest

@testable import CouchKit

/// Automated contract tests keeping the JavaScript shims, Swift native bridges, and TypeScript `.d.ts`
/// declarations in lockstep so opcode drift, missing bridge hooks, or undocumented APIs fail CI immediately.
final class CouchKitContractParityTests: XCTestCase {
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CouchKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    private func loadRepoFile(_ relativePath: String) throws -> String {
        let url = Self.repoRoot.appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func firstCapture(_ pattern: String, in text: String, options: NSRegularExpression.Options = [.dotMatchesLineSeparators]) throws -> String {
        let re = try NSRegularExpression(pattern: pattern, options: options)
        let range = NSRange(text.startIndex..., in: text)
        let match = try XCTUnwrap(re.firstMatch(in: text, range: range), "Pattern not found: \(pattern)")
        let capRange = try XCTUnwrap(Range(match.range(at: 1), in: text))
        return String(text[capRange])
    }

    private func allCaptures(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) throws -> [String] {
        let re = try NSRegularExpression(pattern: pattern, options: options)
        let range = NSRange(text.startIndex..., in: text)
        return re.matches(in: text, range: range).compactMap { m in
            Range(m.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    /// Strips `//` line comments and `/* ... */` block comments while preserving string/template literals and newlines.
    private func stripJSComments(_ source: String) -> String {
        let scalars = Array(source.unicodeScalars)
        var out: [UnicodeScalar] = []
        out.reserveCapacity(scalars.count)
        var i = 0
        var quote: UnicodeScalar? = nil
        while i < scalars.count {
            let c = scalars[i]
            if let q = quote {
                out.append(c)
                if c == "\\" && i + 1 < scalars.count {
                    out.append(scalars[i + 1])
                    i += 2
                    continue
                }
                if c == q { quote = nil }
                i += 1
                continue
            }
            if c == "'" || c == "\"" || c == "`" {
                quote = c
                out.append(c)
                i += 1
                continue
            }
            if c == "/" && i + 1 < scalars.count {
                let next = scalars[i + 1]
                if next == "/" {
                    i += 2
                    while i < scalars.count && scalars[i] != "\n" { i += 1 }
                    continue
                }
                if next == "*" {
                    i += 2
                    while i + 1 < scalars.count && !(scalars[i] == "*" && scalars[i + 1] == "/") {
                        if scalars[i] == "\n" { out.append("\n") }
                        i += 1
                    }
                    i += 2
                    continue
                }
            }
            out.append(c)
            i += 1
        }
        return String(String.UnicodeScalarView(out))
    }

    private func evalJSON(_ jsExpr: String) throws -> Any {
        let ctx = try XCTUnwrap(JSContext())
        var jsError: String?
        ctx.exceptionHandler = { _, exc in jsError = exc?.toString() ?? "JS error" }
        let jsonStr = ctx.evaluateScript("JSON.stringify((\(jsExpr)))")?.toString()
        XCTAssertNil(jsError, "JS evaluation failed for expression: \(jsError ?? "")")
        let data = try XCTUnwrap(jsonStr?.data(using: .utf8))
        return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// Parses top-level members of a TypeScript `interface <name> { ... }` block regardless of indentation width,
    /// stripping comments and ignoring nested inline object type bodies.
    private func parseInterfaceMembers(named interfaceName: String, in dts: String) throws -> (required: Set<String>, optional: Set<String>) {
        let stripped = stripJSComments(dts)
        let headerRE = try NSRegularExpression(pattern: #"\binterface\s+\#(interfaceName)\b[^{]*\{"#, options: [])
        let fullRange = NSRange(stripped.startIndex..., in: stripped)
        let headerMatch = try XCTUnwrap(headerRE.firstMatch(in: stripped, range: fullRange), "Interface \(interfaceName) not found")
        let bodyStart = try XCTUnwrap(Range(headerMatch.range, in: stripped)).upperBound

        var depth = 1
        var idx = bodyStart
        while idx < stripped.endIndex && depth > 0 {
            let ch = stripped[idx]
            if ch == "{" { depth += 1 }
            else if ch == "}" { depth -= 1 }
            if depth > 0 { idx = stripped.index(after: idx) }
        }
        XCTAssertEqual(depth, 0, "Unterminated interface \(interfaceName)")
        let body = String(stripped[bodyStart..<idx])

        let memberRE = try NSRegularExpression(pattern: #"^\s*(?:readonly\s+)?(\w+)(\?)?\s*(?::|\()"#, options: [])
        var required = Set<String>()
        var optional = Set<String>()
        var braceDepth = 0
        var parenDepth = 0
        for line in body.components(separatedBy: .newlines) {
            if braceDepth == 0 && parenDepth == 0 {
                let range = NSRange(line.startIndex..., in: line)
                if let m = memberRE.firstMatch(in: line, range: range),
                   let nameRange = Range(m.range(at: 1), in: line) {
                    let name = String(line[nameRange])
                    if m.range(at: 2).location != NSNotFound {
                        optional.insert(name)
                    } else {
                        required.insert(name)
                    }
                }
            }
            for ch in line {
                if ch == "{" { braceDepth += 1 }
                else if ch == "}" { braceDepth = max(0, braceDepth - 1) }
                else if ch == "(" { parenDepth += 1 }
                else if ch == ")" { parenDepth = max(0, parenDepth - 1) }
            }
        }
        return (required, optional)
    }

    private func pathElementTypes(of path: CGPath) -> [CGPathElementType] {
        var types: [CGPathElementType] = []
        path.applyWithBlock { elem in
            types.append(elem.pointee.type)
        }
        return types
    }

    private func readCanvasPixel(_ canvas: CouchBitmapCanvas, x: Int, y: Int) -> [UInt8] {
        canvas.withReadPixels32 { ptr in
            guard let ptr else { return [0, 0, 0, 0] }
            let raw = UnsafeRawBufferPointer(start: ptr, count: canvas.width * canvas.height * 4)
            let i = (y * canvas.width + x) * 4
            return [raw[i], raw[i + 1], raw[i + 2], raw[i + 3]]
        }
    }

    // MARK: - (a) JS <-> Swift bridge, opcode & limit contracts

    func testPathOpsOpcodesAndAritiesMatchSwift() throws {
        let shim = try loadRepoFile("Sources/CouchKit/Resources/couchkit-shim.js")
        let bridge = try loadRepoFile("Sources/CouchKit/CouchCanvasBridge.swift")

        let pathOpsLiteral = try firstCapture(#"const PATH_OPS\s*=\s*(\{[\s\S]*?\});"#, in: shim)
        let pathSizesLiteral = try firstCapture(#"const PATH_SIZES\s*=\s*(\[[\s\S]*?\]);"#, in: shim)

        let pathOps = try XCTUnwrap(try evalJSON(pathOpsLiteral) as? [String: Int])
        let pathSizes = try XCTUnwrap(try evalJSON(pathSizesLiteral) as? [Int])

        // Parse Swift pathOpArity, drawOpArity, and QueuedCanvasState cases/arities from CouchCanvasBridge.swift.
        let pathOpArityText = try firstCapture(#"let pathOpArity\s*=\s*\[([^\]]+)\]"#, in: bridge)
        let drawOpArityText = try firstCapture(#"let drawOpArity\s*=\s*\[([^\]]+)\]"#, in: bridge)
        let pathOpArity = pathOpArityText.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        let drawOpArity = drawOpArityText.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }

        // Parse QueuedCanvasState cases in order starting from its explicit raw value.
        let stateEnumBody = try firstCapture(#"enum QueuedCanvasState: Int, CaseIterable \{([\s\S]*?)\n\}"#, in: bridge)
        let stateCaseLine = try firstCapture(#"case\s+([^\n]+)"#, in: stateEnumBody)
        var stateRawValue = 0
        var swiftStateCases: [(name: String, opcode: Int)] = []
        for rawPart in stateCaseLine.split(separator: ",") {
            let trimmed = rawPart.trimmingCharacters(in: .whitespaces)
            if trimmed.contains("=") {
                let halves = trimmed.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }
                stateRawValue = try XCTUnwrap(Int(halves[1]))
                swiftStateCases.append((halves[0], stateRawValue))
            } else {
                stateRawValue += 1
                swiftStateCases.append((trimmed, stateRawValue))
            }
        }

        // Parse arity switch in QueuedCanvasState.
        let arityBody = try firstCapture(#"var arity: Int \{([\s\S]*?)\n    \}"#, in: stateEnumBody)
        var swiftStateArity: [String: Int] = [:]
        for line in arityBody.components(separatedBy: .newlines) {
            guard let m = line.range(of: #"case\s+([^:]+):\s*return\s+(\d+)"#, options: .regularExpression) else { continue }
            let snippet = String(line[m])
            let arityStr = try firstCapture(#"return\s+(\d+)"#, in: snippet)
            let arity = try XCTUnwrap(Int(arityStr))
            let namesPart = try firstCapture(#"case\s+([^:]+):"#, in: snippet)
            for item in namesPart.split(separator: ",") {
                let cleaned = item.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "."))
                swiftStateArity[cleaned] = arity
            }
        }

        // Build full Swift arity table by opcode (1...N).
        var swiftArityByOp = pathOpArity + drawOpArity
        for entry in swiftStateCases {
            XCTAssertEqual(entry.opcode, swiftArityByOp.count, "QueuedCanvasState.\(entry.name) opcode mismatch")
            XCTAssertEqual(pathOps[entry.name], entry.opcode, "JS PATH_OPS.\(entry.name) must match Swift QueuedCanvasState.\(entry.name)")
            let arity = try XCTUnwrap(swiftStateArity[entry.name], "Missing arity for QueuedCanvasState.\(entry.name)")
            swiftArityByOp.append(arity)
        }

        XCTAssertEqual(pathSizes.count, swiftArityByOp.count, "JS PATH_SIZES length must match Swift pathBatchArity length")
        XCTAssertEqual(pathOps.count, swiftArityByOp.count - 1, "JS PATH_OPS count must match Swift total opcodes")
        guard pathSizes.count == swiftArityByOp.count else { return }

        // Verify every opcode's word stride is [opcode, canvasId, args...] == 2 + swiftArity.
        for op in 1..<swiftArityByOp.count {
            XCTAssertEqual(
                pathSizes[op],
                2 + swiftArityByOp[op],
                "PATH_SIZES[\(op)] word stride must equal 2 + Swift arity (\(swiftArityByOp[op]))"
            )
        }

        // Real Swift semantic probes: dispatch every JS PATH_OPS opcode through __CK_C_PATH_BATCH and verify
        // that Swift executes the exact expected path/draw/state behavior (catching any swapped opcodes).
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.drawBatchEnabled = true
        engine.drawStateBatchEnabled = true
        let ctx = try XCTUnwrap(JSContext())
        var jsErrors: [String] = []
        ctx.exceptionHandler = { _, exc in jsErrors.append(exc?.toString() ?? "unknown") }
        engine.install(into: ctx)

        let mainId = Int(ctx.evaluateScript("__CK_C_CREATE(1)")?.toInt32() ?? 0)
        ctx.evaluateScript("__CK_C_RESIZE(\(mainId), 32, 32)")
        let srcId = Int(ctx.evaluateScript("__CK_C_CREATE(0)")?.toInt32() ?? 0)
        ctx.evaluateScript("__CK_C_RESIZE(\(srcId), 4, 4)")
        let cv = try XCTUnwrap(engine.canvas(for: mainId))
        let src = try XCTUnwrap(engine.canvas(for: srcId))

        var probedOps = Set<String>()
        func op(_ name: String) throws -> Double {
            probedOps.insert(name)
            return Double(try XCTUnwrap(pathOps[name], "Missing PATH_OPS.\(name)"))
        }
        func dispatchBatch(_ words: [Double]) {
            let literal = words.map { String($0) }.joined(separator: ", ")
            ctx.evaluateScript("__CK_C_PATH_BATCH(new Float64Array([\(literal)]), \(words.count))")
            XCTAssertEqual(jsErrors, [], "JS exception during __CK_C_PATH_BATCH probe")
        }
        let mid = Double(mainId)
        let sid = Double(srcId)

        // 1. begin + rect: rect adds a 4-edge closed subpath; begin clears it back to empty.
        dispatchBatch([try op("begin"), mid, try op("rect"), mid, 4, 6, 12, 8])
        let rectPath = try XCTUnwrap(cv.ctx?.path, "PATH_OPS.rect must create a CGPath")
        XCTAssertEqual(rectPath.boundingBox, CGRect(x: 4, y: 6, width: 12, height: 8), "PATH_OPS.rect bounds")
        XCTAssertEqual(pathElementTypes(of: rectPath).filter { $0 == .addLineToPoint }.count, 3, "PATH_OPS.rect segments")
        dispatchBatch([try op("begin"), mid])
        XCTAssertEqual(cv.ctx?.isPathEmpty, true, "PATH_OPS.begin must clear existing path")

        // 2. moveTo: sets currentPointOfPath without adding line/curve segments.
        dispatchBatch([try op("begin"), mid, try op("moveTo"), mid, 10, 14])
        let movePath = try XCTUnwrap(cv.ctx?.path, "PATH_OPS.moveTo must start a subpath")
        XCTAssertEqual(pathElementTypes(of: movePath), [.moveToPoint], "PATH_OPS.moveTo must emit only moveToPoint")
        XCTAssertEqual(cv.ctx?.currentPointOfPath, CGPoint(x: 10, y: 14), "PATH_OPS.moveTo current point")

        // 3. lineTo: appends a straight line segment to the requested endpoint.
        dispatchBatch([try op("begin"), mid, try op("moveTo"), mid, 2, 3, try op("lineTo"), mid, 18, 15])
        let linePath = try XCTUnwrap(cv.ctx?.path)
        XCTAssertEqual(pathElementTypes(of: linePath), [.moveToPoint, .addLineToPoint], "PATH_OPS.lineTo element")
        XCTAssertEqual(cv.ctx?.currentPointOfPath, CGPoint(x: 18, y: 15), "PATH_OPS.lineTo endpoint")

        // 4. close: closes the current subpath.
        dispatchBatch([try op("begin"), mid, try op("moveTo"), mid, 2, 2, try op("lineTo"), mid, 18, 2, try op("lineTo"), mid, 10, 18, try op("close"), mid])
        let closedPath = try XCTUnwrap(cv.ctx?.path)
        XCTAssertEqual(pathElementTypes(of: closedPath).last, .closeSubpath, "PATH_OPS.close must emit closeSubpath")

        // 5. quadTo: emits a quadratic curve element.
        dispatchBatch([try op("begin"), mid, try op("moveTo"), mid, 0, 20, try op("quadTo"), mid, 10, 0, 20, 20])
        let quadPath = try XCTUnwrap(cv.ctx?.path)
        XCTAssertTrue(pathElementTypes(of: quadPath).contains(.addQuadCurveToPoint), "PATH_OPS.quadTo must emit quadratic curve")
        XCTAssertEqual(cv.ctx?.currentPointOfPath, CGPoint(x: 20, y: 20), "PATH_OPS.quadTo endpoint")

        // 6. bezierTo: emits a cubic curve element.
        dispatchBatch([try op("begin"), mid, try op("moveTo"), mid, 0, 20, try op("bezierTo"), mid, 4, 0, 16, 0, 20, 20])
        let bezierPath = try XCTUnwrap(cv.ctx?.path)
        XCTAssertTrue(pathElementTypes(of: bezierPath).contains(.addCurveToPoint), "PATH_OPS.bezierTo must emit cubic curve")
        XCTAssertEqual(cv.ctx?.currentPointOfPath, CGPoint(x: 20, y: 20), "PATH_OPS.bezierTo endpoint")

        // 7. arcTo: rounds corner between (0,0)->(20,0)->(20,20) with radius 6, ending at tangent (20,6).
        dispatchBatch([try op("begin"), mid, try op("moveTo"), mid, 0, 0, try op("arcTo"), mid, 20, 0, 20, 20, 6])
        let arcToEnd = try XCTUnwrap(cv.ctx?.currentPointOfPath)
        XCTAssertEqual(arcToEnd.x, 20, accuracy: 0.01, "PATH_OPS.arcTo tangent X")
        XCTAssertEqual(arcToEnd.y, 6, accuracy: 0.01, "PATH_OPS.arcTo tangent Y")
        XCTAssertTrue(pathElementTypes(of: try XCTUnwrap(cv.ctx?.path)).contains(.addCurveToPoint), "PATH_OPS.arcTo must emit arc curve")

        // 8. arc: lower semicircle of radius 10 centered at (16, 16) -> bounding box [6..26] x [16..26].
        dispatchBatch([try op("begin"), mid, try op("arc"), mid, 16, 16, 10, 0, .pi, 0])
        let arcBox = try XCTUnwrap(cv.ctx?.path).boundingBoxOfPath
        XCTAssertEqual(arcBox.minX, 6, accuracy: 0.1, "PATH_OPS.arc minX")
        XCTAssertEqual(arcBox.maxX, 26, accuracy: 0.1, "PATH_OPS.arc maxX")
        XCTAssertEqual(arcBox.minY, 16, accuracy: 0.1, "PATH_OPS.arc minY")
        XCTAssertEqual(arcBox.maxY, 26, accuracy: 0.1, "PATH_OPS.arc maxY")

        // 9. ellipse: non-circular 24x10 ellipse centered at (16, 16).
        dispatchBatch([try op("begin"), mid, try op("ellipse"), mid, 16, 16, 12, 5, 0, 0, 2 * .pi, 0])
        let ellipseBox = try XCTUnwrap(cv.ctx?.path).boundingBoxOfPath
        XCTAssertEqual(ellipseBox.width, 24, accuracy: 0.1, "PATH_OPS.ellipse width")
        XCTAssertEqual(ellipseBox.height, 10, accuracy: 0.1, "PATH_OPS.ellipse height")

        // 10. roundRect: uniform corner radius rounds all 4 corners symmetrically.
        dispatchBatch([try op("begin"), mid, try op("roundRect"), mid, 4, 4, 24, 16, 5])
        let rrPath = try XCTUnwrap(cv.ctx?.path)
        XCTAssertEqual(rrPath.boundingBoxOfPath.width, 24, accuracy: 0.1, "PATH_OPS.roundRect width")
        XCTAssertFalse(rrPath.contains(CGPoint(x: 4.5, y: 4.5)), "PATH_OPS.roundRect top-left corner must be rounded")
        XCTAssertFalse(rrPath.contains(CGPoint(x: 27.5, y: 4.5)), "PATH_OPS.roundRect top-right corner must be rounded")
        XCTAssertTrue(rrPath.contains(CGPoint(x: 16, y: 12)), "PATH_OPS.roundRect center must be inside")

        // 11. roundRect4: per-corner radii [0, 6, 0, 0] keeps top-left square while rounding top-right.
        dispatchBatch([try op("begin"), mid, try op("roundRect4"), mid, 4, 4, 24, 16, 0, 6, 0, 0])
        let rr4Path = try XCTUnwrap(cv.ctx?.path)
        XCTAssertTrue(rr4Path.contains(CGPoint(x: 4.5, y: 4.5)), "PATH_OPS.roundRect4 tl=0 corner must stay square")
        XCTAssertFalse(rr4Path.contains(CGPoint(x: 27.5, y: 4.5)), "PATH_OPS.roundRect4 tr=6 corner must be rounded")

        // 12–14. fillStyle, alpha, fillRect.
        dispatchBatch([try op("fillStyle"), mid, 17, 134, 221, 255, try op("alpha"), mid, 0.5])
        XCTAssertEqual([cv.state.fillR, cv.state.fillG, cv.state.fillB, cv.state.fillA], [17, 134, 221, 255], "PATH_OPS.fillStyle")
        XCTAssertEqual(cv.state.alpha, 0.5, accuracy: 1e-9, "PATH_OPS.alpha")
        dispatchBatch([try op("alpha"), mid, 1.0, try op("fillRect"), mid, 2, 3, 6, 6])
        XCTAssertEqual(readCanvasPixel(cv, x: 4, y: 5), [17, 134, 221, 255], "PATH_OPS.fillRect painted pixel")
        XCTAssertEqual(readCanvasPixel(cv, x: 0, y: 0), [0, 0, 0, 0], "PATH_OPS.fillRect outside pixel")

        // 15. drawImage: fill offscreen canvas and blit it to main via PATH_OPS.drawImage.
        dispatchBatch([try op("fillStyle"), sid, 10, 240, 120, 255, try op("fillRect"), sid, 0, 0, 4, 4])
        XCTAssertEqual(readCanvasPixel(src, x: 1, y: 1), [10, 240, 120, 255])
        dispatchBatch([try op("drawImage"), mid, sid, 0, 0, 4, 4, 10, 12, 4, 4, 0])
        XCTAssertEqual(readCanvasPixel(cv, x: 12, y: 14), [10, 240, 120, 255], "PATH_OPS.drawImage blitted pixel")

        // 16–25. State ops: save, restore, translate, scale, rotate, transform, setTransform, composite, smooth.
        dispatchBatch([try op("save"), mid, try op("translate"), mid, 7, 9])
        XCTAssertEqual(cv.state.ctm.tx, 7, accuracy: 1e-6, "PATH_OPS.translate tx")
        XCTAssertEqual(cv.state.ctm.ty, 9, accuracy: 1e-6, "PATH_OPS.translate ty")
        dispatchBatch([try op("scale"), mid, 2, 3])
        XCTAssertEqual(cv.state.ctm.a, 2, accuracy: 1e-6, "PATH_OPS.scale sx")
        XCTAssertEqual(cv.state.ctm.d, 3, accuracy: 1e-6, "PATH_OPS.scale sy")
        dispatchBatch([try op("restore"), mid])
        XCTAssertEqual(cv.state.ctm, .identity, "PATH_OPS.restore must restore CTM")

        dispatchBatch([try op("save"), mid, try op("rotate"), mid, .pi / 2])
        XCTAssertEqual(cv.state.ctm.b, 1, accuracy: 1e-6, "PATH_OPS.rotate sin(pi/2)")
        XCTAssertEqual(cv.state.ctm.c, -1, accuracy: 1e-6, "PATH_OPS.rotate -sin(pi/2)")
        dispatchBatch([try op("restore"), mid])

        dispatchBatch([try op("translate"), mid, 5, 0, try op("transform"), mid, 1, 0, 0, 1, 3, 4])
        XCTAssertEqual(cv.state.ctm.tx, 8, accuracy: 1e-6, "PATH_OPS.transform must concatenate onto existing CTM")
        XCTAssertEqual(cv.state.ctm.ty, 4, accuracy: 1e-6, "PATH_OPS.transform ty")

        dispatchBatch([try op("setTransform"), mid, 1, 0, 0, 1, 3, 4])
        XCTAssertEqual(cv.state.ctm.tx, 3, accuracy: 1e-6, "PATH_OPS.setTransform must replace CTM")
        XCTAssertEqual(cv.state.ctm.ty, 4, accuracy: 1e-6, "PATH_OPS.setTransform ty")

        dispatchBatch([try op("composite"), mid, Double(CanvasCompositeOperation.multiply.rawValue)])
        XCTAssertEqual(cv.state.composite, .multiply, "PATH_OPS.composite")

        dispatchBatch([try op("smooth"), mid, 1])
        XCTAssertTrue(cv.state.smooth, "PATH_OPS.smooth true")
        dispatchBatch([try op("smooth"), mid, 0])
        XCTAssertFalse(cv.state.smooth, "PATH_OPS.smooth false")

        XCTAssertEqual(probedOps, Set(pathOps.keys), "Every PATH_OPS entry must have a semantic Swift probe")
    }

    func testCompositeOpsMatchSwift() throws {
        let shim = try loadRepoFile("Sources/CouchKit/Resources/couchkit-shim.js")
        let listLiteral = try firstCapture(
            #"const COMPOSITE_OPS\s*=\s*Object\.create\(null\);\s*(\[[\s\S]*?\])\.forEach"#,
            in: shim
        )
        let jsNames = try XCTUnwrap(try evalJSON(listLiteral) as? [String])

        func toCamelCase(_ kebab: String) -> String {
            let parts = kebab.split(separator: "-")
            guard let first = parts.first else { return "" }
            return String(first) + parts.dropFirst().map { $0.capitalized }.joined()
        }

        let swiftCases = CanvasCompositeOperation.allCases
        XCTAssertEqual(jsNames.count, swiftCases.count, "COMPOSITE_OPS count must match CanvasCompositeOperation.allCases")
        for (idx, jsName) in jsNames.enumerated() {
            let swiftCase = try XCTUnwrap(CanvasCompositeOperation(rawValue: idx), "Missing CanvasCompositeOperation(rawValue: \(idx))")
            XCTAssertEqual(
                String(describing: swiftCase),
                toCamelCase(jsName),
                "Composite opcode \(idx) drifted: JS='\(jsName)' vs Swift='\(swiftCase)'"
            )
        }
    }

    func testFilterOpcodesMatchSwift() throws {
        let shim = try loadRepoFile("Sources/CouchKit/Resources/couchkit-shim.js")
        let listLiteral = try firstCapture(
            #"const FILTER_OPCODES\s*=\s*Object\.create\(null\);\s*(\[[\s\S]*?\])\s*\.forEach"#,
            in: shim
        )
        let jsFilterNames = try XCTUnwrap(try evalJSON(listLiteral) as? [String])
        XCTAssertEqual(Set(jsFilterNames).count, jsFilterNames.count, "Duplicate filter name in JS FILTER_OPCODES")

        // Verify FILTER_DEFAULT, FILTER_IDENTITY, FILTER_CLAMPED lengths match FILTER_OPCODES.
        for tableName in ["FILTER_DEFAULT", "FILTER_IDENTITY", "FILTER_CLAMPED"] {
            let tableLiteral = try firstCapture(#"const \#(tableName)\s*=\s*(\[[^\]]+\]);"#, in: shim)
            let arr = try XCTUnwrap(try evalJSON(tableLiteral) as? [Any])
            XCTAssertEqual(arr.count, jsFilterNames.count, "\(tableName) length must match FILTER_OPCODES")
        }

        // Boot the real couchkit-shim.js on a live JSContext and capture the exact [opcode, amount] payloads
        // emitted to __CK_C_SET_FILTER when setting CSS filter strings on CanvasRenderingContext2D.
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        let ctx = try XCTUnwrap(JSContext())
        var jsErrors: [String] = []
        ctx.exceptionHandler = { _, exc in jsErrors.append(exc?.toString() ?? "unknown") }
        engine.install(into: ctx)

        var capturedEncoded: [Double]?
        let setFilterSpy: @convention(block) (Int, JSValue) -> Void = { _, encodedVal in
            capturedEncoded = CouchJSNumberList.read(encodedVal)
        }
        ctx.setObject(setFilterSpy, forKeyedSubscript: "__CK_C_SET_FILTER" as NSString)
        ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        XCTAssertEqual(jsErrors, [], "couchkit-shim.js failed to initialize")

        var probedNames = Set<String>()
        func emitFilterPayload(name: String, css: String) throws -> [Double] {
            probedNames.insert(name)
            capturedEncoded = nil
            let readback = ctx.evaluateScript("""
                (() => {
                  const c = CouchKit.canvas.getContext('2d');
                  c.filter = '\(css)';
                  return c.filter;
                })()
            """)?.toString()
            XCTAssertEqual(jsErrors, [], "JS error setting ctx.filter = '\(css)'")
            XCTAssertEqual(readback, css, "ctx.filter readback mismatch for '\(css)'")
            let encoded = try XCTUnwrap(capturedEncoded, "JS did not emit __CK_C_SET_FILTER payload for '\(css)'")
            XCTAssertEqual(encoded.count, 2, "Expected single [opcode, amount] pair for '\(css)', got \(encoded)")
            return encoded
        }

        // Apply a CanvasFilter's single colorMatrix stage to probe RGBA (0.8, 0.4, 0.2, 1.0) so every opcode's
        // Swift behavior is semantically verified from the live JS-emitted payload (swapping any two opcodes
        // in couchkit-shim.js, e.g. brightness vs contrast, immediately fails).
        let probe: (r: Double, g: Double, b: Double, a: Double) = (0.8, 0.4, 0.2, 1.0)
        func applyLiveMatrixFilter(name: String, css: String) throws -> (r: Double, g: Double, b: Double, a: Double, biasR: Double) {
            let encoded = try emitFilterPayload(name: name, css: css)
            let filter = try XCTUnwrap(CanvasFilter(encoded: encoded), "CanvasFilter rejected JS payload \(encoded) for '\(css)'")
            XCTAssertEqual(filter.stages.count, 1, "Expected 1 stage for '\(css)'")
            guard case let .colorMatrix(rv, gv, bv, av, bias) = filter.stages[0] else {
                XCTFail("Expected .colorMatrix stage for '\(css)' (payload \(encoded)), got \(filter.stages[0])")
                return (0, 0, 0, 0, 0)
            }
            func dot(_ v: CIVector, _ biasComponent: CGFloat) -> Double {
                Double(v.x) * probe.r + Double(v.y) * probe.g + Double(v.z) * probe.b + Double(v.w) * probe.a + Double(biasComponent)
            }
            return (dot(rv, bias.x), dot(gv, bias.y), dot(bv, bias.z), dot(av, bias.w), Double(bias.x))
        }

        // 1. blur(4px) -> .blur(sigma: 4.0) with spread 12.
        let blurEncoded = try emitFilterPayload(name: "blur", css: "blur(4px)")
        let blurFilter = try XCTUnwrap(CanvasFilter(encoded: blurEncoded), "CanvasFilter rejected JS payload \(blurEncoded) for 'blur(4px)'")
        if case let .blur(sigma) = blurFilter.stages.first {
            XCTAssertEqual(sigma, 4.0, accuracy: 1e-9, "blur(4px) sigma mismatch")
            XCTAssertEqual(blurFilter.spread, 12, "blur(4px) spread mismatch")
        } else {
            XCTFail("JS 'blur(4px)' payload \(blurEncoded) must produce CanvasFilter.Stage.blur")
        }

        var matrixOutputs: [(name: String, out: (Double, Double, Double, Double))] = []

        // 2. brightness(1.5) -> pure linear scale by 1.5 with zero bias.
        let bright = try applyLiveMatrixFilter(name: "brightness", css: "brightness(1.5)")
        XCTAssertEqual(bright.biasR, 0.0, accuracy: 1e-9, "brightness(1.5) must have zero bias")
        XCTAssertEqual(bright.r, 1.2, accuracy: 1e-6)
        XCTAssertEqual(bright.g, 0.6, accuracy: 1e-6)
        XCTAssertEqual(bright.b, 0.3, accuracy: 1e-6)
        XCTAssertEqual(bright.a, 1.0, accuracy: 1e-6)
        matrixOutputs.append(("brightness", (bright.r, bright.g, bright.b, bright.a)))

        // 3. contrast(1.5) -> linear slope 1.5 with -0.25 bias (distinct from brightness).
        let contrast = try applyLiveMatrixFilter(name: "contrast", css: "contrast(1.5)")
        XCTAssertEqual(contrast.biasR, -0.25, accuracy: 1e-9, "contrast(1.5) must have -0.25 bias")
        XCTAssertEqual(contrast.r, 0.95, accuracy: 1e-6)
        XCTAssertEqual(contrast.g, 0.35, accuracy: 1e-6)
        XCTAssertEqual(contrast.b, 0.05, accuracy: 1e-6)
        XCTAssertEqual(contrast.a, 1.0, accuracy: 1e-6)
        matrixOutputs.append(("contrast", (contrast.r, contrast.g, contrast.b, contrast.a)))

        // 4. grayscale(1) -> R == G == B == Rec.709 luminance.
        let gray = try applyLiveMatrixFilter(name: "grayscale", css: "grayscale(1)")
        let luma = 0.2126 * probe.r + 0.7152 * probe.g + 0.0722 * probe.b
        XCTAssertEqual(gray.r, luma, accuracy: 1e-5)
        XCTAssertEqual(gray.g, luma, accuracy: 1e-5)
        XCTAssertEqual(gray.b, luma, accuracy: 1e-5)
        XCTAssertEqual(gray.a, 1.0, accuracy: 1e-6)
        matrixOutputs.append(("grayscale", (gray.r, gray.g, gray.b, gray.a)))

        // 5. saturate(2) -> amplifies chroma away from luminance (R > 0.8, B < 0.2).
        let sat = try applyLiveMatrixFilter(name: "saturate", css: "saturate(2)")
        XCTAssertGreaterThan(sat.r, probe.r + 0.2, "saturate(2) must increase dominant R channel")
        XCTAssertLessThan(sat.b, probe.b - 0.1, "saturate(2) must decrease weak B channel")
        XCTAssertEqual(sat.a, 1.0, accuracy: 1e-6)
        matrixOutputs.append(("saturate", (sat.r, sat.g, sat.b, sat.a)))

        // 6. sepia(1) -> exact W3C sepia tone matrix.
        let sepia = try applyLiveMatrixFilter(name: "sepia", css: "sepia(1)")
        XCTAssertEqual(sepia.r, 0.393 * probe.r + 0.769 * probe.g + 0.189 * probe.b, accuracy: 1e-5)
        XCTAssertEqual(sepia.g, 0.349 * probe.r + 0.686 * probe.g + 0.168 * probe.b, accuracy: 1e-5)
        XCTAssertEqual(sepia.b, 0.272 * probe.r + 0.534 * probe.g + 0.131 * probe.b, accuracy: 1e-5)
        XCTAssertEqual(sepia.a, 1.0, accuracy: 1e-6)
        matrixOutputs.append(("sepia", (sepia.r, sepia.g, sepia.b, sepia.a)))

        // 7. hue-rotate(90deg) -> JS converts 90deg to pi/2 rad; exact W3C hue-rotation matrix (cos=0, sin=1).
        let hue = try applyLiveMatrixFilter(name: "hue-rotate", css: "hue-rotate(90deg)")
        XCTAssertEqual(hue.r, (0.213 - 0.213) * probe.r + (0.715 - 0.715) * probe.g + (0.072 + 0.928) * probe.b, accuracy: 1e-5)
        XCTAssertEqual(hue.g, (0.213 + 0.143) * probe.r + (0.715 + 0.140) * probe.g + (0.072 - 0.283) * probe.b, accuracy: 1e-5)
        XCTAssertEqual(hue.b, (0.213 - 0.787) * probe.r + (0.715 + 0.715) * probe.g + (0.072 + 0.072) * probe.b, accuracy: 1e-5)
        XCTAssertEqual(hue.a, 1.0, accuracy: 1e-6)
        matrixOutputs.append(("hue-rotate", (hue.r, hue.g, hue.b, hue.a)))

        // 8. invert(1) -> (1 - R, 1 - G, 1 - B, A).
        let inv = try applyLiveMatrixFilter(name: "invert", css: "invert(1)")
        XCTAssertEqual(inv.r, 1.0 - probe.r, accuracy: 1e-6)
        XCTAssertEqual(inv.g, 1.0 - probe.g, accuracy: 1e-6)
        XCTAssertEqual(inv.b, 1.0 - probe.b, accuracy: 1e-6)
        XCTAssertEqual(inv.a, 1.0, accuracy: 1e-6)
        matrixOutputs.append(("invert", (inv.r, inv.g, inv.b, inv.a)))

        // 9. opacity(0.5) -> preserves RGB unchanged and halves alpha.
        let opac = try applyLiveMatrixFilter(name: "opacity", css: "opacity(0.5)")
        XCTAssertEqual(opac.r, probe.r, accuracy: 1e-6)
        XCTAssertEqual(opac.g, probe.g, accuracy: 1e-6)
        XCTAssertEqual(opac.b, probe.b, accuracy: 1e-6)
        XCTAssertEqual(opac.a, 0.5, accuracy: 1e-6)
        matrixOutputs.append(("opacity", (opac.r, opac.g, opac.b, opac.a)))

        // Resetting to 'none' emits an empty payload.
        capturedEncoded = nil
        ctx.evaluateScript("CouchKit.canvas.getContext('2d').filter = 'none';")
        XCTAssertEqual(capturedEncoded, [], "ctx.filter = 'none' must emit empty payload")

        // Confirm every filter in JS FILTER_OPCODES was probed and all color-matrix outputs are pairwise distinct.
        XCTAssertEqual(probedNames, Set(jsFilterNames), "Every FILTER_OPCODES entry must have a live JS->Swift probe")
        for i in 0..<matrixOutputs.count {
            for j in (i + 1)..<matrixOutputs.count {
                let a = matrixOutputs[i].out
                let b = matrixOutputs[j].out
                let maxDiff = max(abs(a.0 - b.0), abs(a.1 - b.1), abs(a.2 - b.2), abs(a.3 - b.3))
                XCTAssertGreaterThan(
                    maxDiff,
                    0.05,
                    "Filter outputs for '\(matrixOutputs[i].name)' and '\(matrixOutputs[j].name)' were not distinct"
                )
            }
        }

        XCTAssertNil(CanvasFilter(encoded: [Double(jsFilterNames.count), 1.0]), "Out-of-range filter opcode must be rejected")
        XCTAssertNil(CanvasFilter(encoded: [-1.0, 1.0]), "Negative filter opcode must be rejected")
    }

    func testDrawListLimitsAndEnumTablesMatchSwift() throws {
        let shim = try loadRepoFile("Sources/CouchKit/Resources/couchkit-shim.js")

        func jsIntConst(_ name: String) throws -> Int {
            let expr = try firstCapture(#"const \#(name)\s*=\s*([^;]+);"#, in: shim)
            return try XCTUnwrap(try evalJSON(expr) as? Int)
        }

        XCTAssertEqual(try jsIntConst("MAX_DRAW_LIST_PAYLOAD"), CouchDrawList.maxPayloadBytes)
        XCTAssertEqual(try jsIntConst("MAX_DRAW_LIST_COMMANDS"), CouchDrawList.maxCommandsPerList)
        XCTAssertEqual(try jsIntConst("MAX_DRAW_LIST_PATH_WORDS"), CouchDrawList.maxPathWordsPerList)
        XCTAssertEqual(try jsIntConst("MAX_ACTIVE_RECORDINGS"), CouchDrawList.maxActiveRecorders)
        XCTAssertEqual(try jsIntConst("MAX_LIVE_DRAW_LISTS"), CouchDrawList.maxLiveDrawLists)

        // Verify enum lookup tables used by Swift bridge match documented integer codes.
        let lineCaps = try XCTUnwrap(try evalJSON(try firstCapture(#"const LINE_CAPS\s*=\s*(\{[^}]+\});"#, in: shim)) as? [String: Int])
        XCTAssertEqual(lineCaps, ["butt": 0, "round": 1, "square": 2])

        let lineJoins = try XCTUnwrap(try evalJSON(try firstCapture(#"const LINE_JOINS\s*=\s*(\{[^}]+\});"#, in: shim)) as? [String: Int])
        XCTAssertEqual(lineJoins, ["miter": 0, "round": 1, "bevel": 2])

        let textAligns = try XCTUnwrap(try evalJSON(try firstCapture(#"const TEXT_ALIGNS\s*=\s*(\{[^}]+\});"#, in: shim)) as? [String: Int])
        XCTAssertEqual(textAligns, ["start": 0, "left": 0, "center": 1, "right": 2, "end": 2])

        let textBaselines = try XCTUnwrap(try evalJSON(try firstCapture(#"const TEXT_BASELINES\s*=\s*(\{[^}]+\});"#, in: shim)) as? [String: Int])
        XCTAssertEqual(textBaselines, ["alphabetic": 0, "top": 1, "hanging": 1, "middle": 2, "bottom": 3, "ideographic": 3])
    }

    func testBridgeGlobalHookInventoryMatchesSwift() throws {
        // Strip JS comments so commented-out or documented __CK_* symbols never mask real drift.
        let rawShim = try loadRepoFile("Sources/CouchKit/Resources/couchkit-shim.js")
        let shim = stripJSComments(rawShim)
        var jsHooks = Set(try allCaptures(#"\b(__CK_[A-Z0-9_]+)\b"#, in: shim))
        // `name.startsWith('__CK_C_')` is a prefix filter, not a hook symbol.
        jsHooks.remove("__CK_C_")
        // Hooks defined/exported by JS itself (called from Swift via objectForKeyedSubscript, or queried by tests).
        let jsDefinedHooks = Set(try allCaptures(#"(?:global|host|bridge)\s*\.\s*(__CK_[A-Z0-9_]+)\s*=(?!=)"#, in: shim))
        // Hooks JS expects the Swift host to register on the JSContext global object.
        let jsConsumedHooks = jsHooks.subtracting(jsDefinedHooks)

        // Distinguish actual Swift global registrations (setObject(..., forKeyedSubscript:), CouchFastFunction.define)
        // from lookups/reads (objectForKeyedSubscript("...")) and arbitrary string literals/comments.
        func collectSwiftHooks(in relativeDir: String) throws -> (registrations: Set<String>, lookups: Set<String>) {
            var registrations = Set<String>()
            var lookups = Set<String>()
            let dirURL = Self.repoRoot.appendingPathComponent(relativeDir)
            let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: dirURL, includingPropertiesForKeys: nil))
            for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
                let text = stripJSComments(try String(contentsOf: fileURL, encoding: .utf8))
                for hook in try allCaptures(#"\.setObject\([^;{}]*?forKeyedSubscript:\s*"(__CK_[A-Z0-9_]+)""#, in: text, options: [.dotMatchesLineSeparators]) {
                    registrations.insert(hook)
                }
                for hook in try allCaptures(#"CouchFastFunction\.define\(\s*[^,]+,\s*"(__CK_[A-Z0-9_]+)""#, in: text) {
                    registrations.insert(hook)
                }
                for hook in try allCaptures(#"objectForKeyedSubscript\(\s*"(__CK_[A-Z0-9_]+)"\s*\)"#, in: text) {
                    lookups.insert(hook)
                }
            }
            return (registrations, lookups)
        }

        // Check production Sources/CouchKit separately from Preview and Harness so deleting a production
        // binding while keeping harness/preview stubs or a lookup-only reference fails immediately.
        let coreHooks = try collectSwiftHooks(in: "Sources/CouchKit")
        let previewHooks = try collectSwiftHooks(in: "Sources/CouchKitPreview")
        let harnessHooks = try collectSwiftHooks(in: "Sources/CouchKitHarness")

        // JS-exported diagnostic getter queried by tests/profiling (not registered or looked up by Swift production code).
        let jsOnlyAllowlist: Set<String> = [
            "__CK_SHIM_STATS",
        ]
        // JS-exported hooks looked up by production Sources/CouchKit via objectForKeyedSubscript (never registered by Swift).
        let coreLookupAllowlist: Set<String> = [
            "__CK_DISPATCH",
            "__CK_FLUSH_DRAWS",
            "__CK_SCRIPT_ERROR",
            "__CK_TICK",
        ]
        // Preview-only live-reload layout retention hooks defined in couchkit-shim.js and looked up by CouchKitPreview.
        let previewOnlyAllowlist: Set<String> = [
            "__CK_SEED_RETAINED_PHASES",
            "__CK_SYNC_RETAINED_LAYOUT",
        ]
        // Harness-only pad injection hook registered by CouchKitHarness (not part of production CouchKit or Preview).
        let harnessOnlyAllowlist: Set<String> = [
            "__CK_GET_PADS",
        ]
        // Production Swift registrations not invoked directly by couchkit-shim.js:
        // - Audio sample cache eviction helpers (host/harness/tests).
        // - Legacy direct gradient bindings covered by CouchCanvasBridgeValidationTests.
        let coreOnlyAllowlist: Set<String> = [
            "__CK_AUDIO_UNLOAD",
            "__CK_AUDIO_UNLOAD_ALL",
            "__CK_C_FILL_LINEAR",
            "__CK_C_FILL_RADIAL",
            "__CK_C_FILL_PATH_LINEAR",
            "__CK_C_FILL_PATH_RADIAL",
        ]

        // 1. Swift lookups (e.g. CouchJSBridge.swift:133 objectForKeyedSubscript("__CK_DISPATCH")) must NOT count as registrations.
        XCTAssertTrue(
            coreHooks.registrations.isDisjoint(with: coreLookupAllowlist),
            "JS-defined hooks must not be counted as Swift registrations: \(coreHooks.registrations.intersection(coreLookupAllowlist).sorted())"
        )
        XCTAssertEqual(coreHooks.lookups, coreLookupAllowlist, "Production Sources/CouchKit JS-hook lookups drifted")
        XCTAssertEqual(
            jsDefinedHooks,
            coreLookupAllowlist.union(previewOnlyAllowlist).union(jsOnlyAllowlist),
            "JS-defined __CK_* hooks in couchkit-shim.js drifted"
        )

        // 2. Production Sources/CouchKit must register every JS-consumed hook (no missing native bindings).
        let jsMissingInCore = jsConsumedHooks.subtracting(coreHooks.registrations)
        XCTAssertEqual(
            jsMissingInCore,
            [],
            "Production Sources/CouchKit missing Swift registrations for JS hooks: \(jsMissingInCore.sorted())"
        )

        // 3. Production Sources/CouchKit registrations absent from JS must match coreOnlyAllowlist exactly.
        let coreMissingInJS = coreHooks.registrations.subtracting(jsConsumedHooks)
        XCTAssertEqual(
            coreMissingInJS,
            coreOnlyAllowlist,
            "Production Sources/CouchKit-only registrations drifted (unexpected: \(coreMissingInJS.subtracting(coreOnlyAllowlist).sorted()), stale allowlist: \(coreOnlyAllowlist.subtracting(coreMissingInJS).sorted()))"
        )

        // 4. Preview target must not register extra hooks beyond core; its extra lookups must match previewOnlyAllowlist.
        XCTAssertEqual(
            previewHooks.registrations.subtracting(coreHooks.registrations),
            [],
            "Sources/CouchKitPreview registered unexpected extra hooks: \(previewHooks.registrations.subtracting(coreHooks.registrations).sorted())"
        )
        XCTAssertEqual(
            previewHooks.lookups.subtracting(coreHooks.lookups),
            previewOnlyAllowlist,
            "Sources/CouchKitPreview extra lookups drifted"
        )
        XCTAssertTrue(previewOnlyAllowlist.isSubset(of: jsDefinedHooks), "Preview-only hooks must be defined in couchkit-shim.js")
        XCTAssertTrue(
            previewHooks.registrations.subtracting(jsConsumedHooks).isSubset(of: coreOnlyAllowlist),
            "Sources/CouchKitPreview introduced unknown non-JS registration"
        )

        // 5. Harness target extra registrations beyond production core must match harnessOnlyAllowlist (__CK_GET_PADS only).
        let harnessExtraRegs = harnessHooks.registrations.subtracting(coreHooks.registrations)
        XCTAssertEqual(harnessExtraRegs, harnessOnlyAllowlist, "Sources/CouchKitHarness extra registrations drifted")
        XCTAssertTrue(harnessHooks.lookups.isSubset(of: coreLookupAllowlist), "Sources/CouchKitHarness looked up unknown JS hook")
        XCTAssertFalse(coreHooks.registrations.contains("__CK_GET_PADS"), "__CK_GET_PADS must remain harness-only")
        XCTAssertFalse(previewHooks.registrations.contains("__CK_GET_PADS"), "__CK_GET_PADS must remain harness-only")
        XCTAssertTrue(
            harnessHooks.registrations.subtracting(jsConsumedHooks).isSubset(of: coreOnlyAllowlist.union(harnessOnlyAllowlist)),
            "Sources/CouchKitHarness introduced unknown non-JS registration"
        )
    }

    // MARK: - (b) .d.ts <-> runtime JS export parity

    func testCouchKitDtsMatchesRuntimeShimExports() throws {
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        let ctx = try XCTUnwrap(JSContext())
        var jsErrors: [String] = []
        ctx.exceptionHandler = { _, exc in jsErrors.append(exc?.toString() ?? "unknown") }
        engine.install(into: ctx)
        ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        XCTAssertEqual(jsErrors, [])

        let runtimeKeys = Set(ctx.evaluateScript("Object.keys(CouchKit)")?.toArray() as? [String] ?? [])
        XCTAssertFalse(runtimeKeys.isEmpty)

        let dts = try loadRepoFile("Sources/CouchKit/Resources/couchkit.d.ts")
        let api = try parseInterfaceMembers(named: "CouchKitAPI", in: dts)

        XCTAssertEqual(
            runtimeKeys,
            api.required,
            "CouchKit runtime exports vs required CouchKitAPI in couchkit.d.ts drifted (missing in .d.ts: \(runtimeKeys.subtracting(api.required).sorted()), missing in runtime: \(api.required.subtracting(runtimeKeys).sorted()))"
        )

        let expectedOptional3D: Set<String> = [
            "gl", "canvas3d", "loadBinary", "decodeImage", "loadImageData",
            "memoryInfo", "collectGarbage",
            "poseCompose", "posePalette", "poseEvalClip", "poseBlend", "poseRenormRot",
        ]
        XCTAssertEqual(api.optional, expectedOptional3D, "Optional CouchKit3D declarations in CouchKitAPI drifted")

        // Parse CanvasRenderingContext2D and CanvasTextDrawingStyles extensions directly from couchkit.d.ts
        // and verify every declared member exists on the runtime 2D context.
        let ctx2dDts = try parseInterfaceMembers(named: "CanvasRenderingContext2D", in: dts)
        let textStylesDts = try parseInterfaceMembers(named: "CanvasTextDrawingStyles", in: dts)
        let expectedCtx2dMembers: Set<String> = ["beginDrawList", "endDrawList", "drawList", "setLineDash", "roundRect"]
        XCTAssertEqual(ctx2dDts.required, expectedCtx2dMembers, "CanvasRenderingContext2D extensions in couchkit.d.ts drifted")
        XCTAssertTrue(ctx2dDts.optional.isEmpty)
        XCTAssertEqual(textStylesDts.required, ["fontVariantNumeric"], "CanvasTextDrawingStyles extensions in couchkit.d.ts drifted")

        let declaredCtxMethods = ctx2dDts.required.union(ctx2dDts.optional)
        for member in declaredCtxMethods.sorted() {
            let isFunction = ctx.evaluateScript("typeof CouchKit.canvas.getContext('2d')['\(member)'] === 'function'")?.toBool()
            XCTAssertEqual(isFunction, true, "Runtime CanvasRenderingContext2D missing declared method '\(member)'")
        }
        for member in textStylesDts.required.union(textStylesDts.optional).sorted() {
            let exists = ctx.evaluateScript("'\(member)' in CouchKit.canvas.getContext('2d')")?.toBool()
            XCTAssertEqual(exists, true, "Runtime CanvasRenderingContext2D missing declared property '\(member)'")
        }

        // Verify CouchDrawList members declared in couchkit.d.ts exist on a real handle returned by endDrawList().
        let drawListMembers = try parseInterfaceMembers(named: "CouchDrawList", in: dts)
        XCTAssertEqual(drawListMembers.required, ["commandCount", "disposed", "dispose"])
        XCTAssertTrue(drawListMembers.optional.isEmpty)

        let drawListCheck = ctx.evaluateScript("""
            (() => {
              const c = CouchKit.canvas.getContext('2d');
              c.beginDrawList();
              c.fillRect(0, 0, 10, 10);
              const list = c.endDrawList();
              const out = {
                nonNull: list !== null,
                commandCount: list !== null && typeof list.commandCount === 'number',
                disposed: list !== null && typeof list.disposed === 'boolean',
                dispose: list !== null && typeof list.dispose === 'function',
              };
              if (list) list.dispose();
              return out;
            })()
        """)?.toDictionary() as? [String: Any]
        for (key, value) in try XCTUnwrap(drawListCheck) {
            XCTAssertEqual(value as? Bool, true, "Runtime CouchDrawList contract check failed for '\(key)'")
        }
    }

    func testPerfAndPadStatsFieldsMatchDts() throws {
        let dts = try loadRepoFile("Sources/CouchKit/Resources/couchkit.d.ts")
        let perfDts = try parseInterfaceMembers(named: "CouchPerfMetrics", in: dts)
        let allPerfDts = perfDts.required.union(perfDts.optional)

        // 1. Collect base perf fields from CouchGameViewController.swift.
        let vcSource = try loadRepoFile("Sources/CouchKit/CouchGameViewController.swift")
        let perfBlock = try firstCapture(#"let perfFn:[\s\S]*?var out: \[String: Double\] = \[([\s\S]*?)\]"#, in: vcSource)
        let basePerfKeys = Set(try allCaptures(#""([a-zA-Z0-9_]+)"\s*:"#, in: perfBlock))
        XCTAssertFalse(basePerfKeys.isEmpty)

        // 2. Collect Metal perf fields directly from CouchMetalCanvasTelemetry.perfFields (no Metal device required).
        let metalPerfKeys = Set(CouchMetalCanvasTelemetry(configured: true).perfFields.keys)
        XCTAssertEqual(
            metalPerfKeys,
            ["metalCanvasActive", "metalRoutedDraws", "metalFallbacks", "metalReadbacks", "metalWaits", "metalTextureMB"]
        )
        XCTAssertTrue(CouchMetalCanvasTelemetry(configured: false).perfFields.isEmpty)

        // Also cross-check live CouchCanvasEngine.metalPerfFields() whenever a Metal device is present.
        if MTLCreateSystemDefaultDevice() != nil {
            let metalEngine = CouchCanvasEngine(prefersIOSurface: false)
            XCTAssertTrue(metalEngine.metalPerfFields().isEmpty)
            try metalEngine.enableMetalCanvas(config: .enabledDefault)
            XCTAssertEqual(Set(metalEngine.metalPerfFields().keys), metalPerfKeys)
        }

        // 3. Collect live pad perf fields from CouchPadSeatStats.perfFields(_:).
        let sampleSeat = CouchPadSeatStats(
            slot: 0,
            samples: 120,
            samplesPerSecond: 60,
            sampleAgeP50Ms: 2,
            sampleAgeP95Ms: 5,
            transitJitterP50Ms: 1,
            transitJitterP95Ms: 3,
            transitJitterMaxMs: 4,
            rttP50Ms: 8,
            rttP95Ms: 12,
            tapsLatched: 1,
            tapsMerged: 0
        )
        let padPerfKeys = Set(CouchPadSeatStats.perfFields([sampleSeat]).keys)
        XCTAssertFalse(padPerfKeys.isEmpty)

        let allRuntimePerfKeys = basePerfKeys.union(metalPerfKeys).union(padPerfKeys)
        XCTAssertEqual(
            allRuntimePerfKeys,
            allPerfDts,
            "CouchPerfMetrics in couchkit.d.ts drifted (missing in .d.ts: \(allRuntimePerfKeys.subtracting(allPerfDts).sorted()), extra in .d.ts: \(allPerfDts.subtracting(allRuntimePerfKeys).sorted()))"
        )

        // 4. Verify CouchPadSeatStats.jsValue keys match CouchPadSeatStats in couchkit.d.ts 1:1.
        let seatDts = try parseInterfaceMembers(named: "CouchPadSeatStats", in: dts)
        let allSeatDts = seatDts.required.union(seatDts.optional)
        let runtimeSeatKeys = Set(sampleSeat.jsValue.keys)
        XCTAssertEqual(
            runtimeSeatKeys,
            allSeatDts,
            "CouchPadSeatStats in couchkit.d.ts drifted (missing in .d.ts: \(runtimeSeatKeys.subtracting(allSeatDts).sorted()), extra in .d.ts: \(allSeatDts.subtracting(runtimeSeatKeys).sorted()))"
        )
    }

    func testCouchPhoneDtsMatchesRuntimeExports() throws {
        let phoneJS = try loadRepoFile("Sources/CouchKit/Resources/couchkit-phone.js")
        let phoneDts = try loadRepoFile("Sources/CouchKit/Resources/couchkit-phone.d.ts")

        let ctx = try XCTUnwrap(JSContext())
        var jsErrors: [String] = []
        ctx.exceptionHandler = { _, exc in jsErrors.append(exc?.toString() ?? "unknown") }
        ctx.evaluateScript("""
            var window = this;
            var document = { addEventListener: function () {}, visibilityState: 'visible' };
            var navigator = {};
            var location = { protocol: 'http:', hostname: 'localhost' };
            var isSecureContext = false;
        """)
        ctx.evaluateScript(phoneJS)
        XCTAssertEqual(jsErrors, [], "couchkit-phone.js failed to evaluate in minimal browser mock")

        let runtimeKeys = Set(ctx.evaluateScript("Object.keys(CouchPhone)")?.toArray() as? [String] ?? [])
        XCTAssertFalse(runtimeKeys.isEmpty)

        let api = try parseInterfaceMembers(named: "CouchPhoneAPI", in: phoneDts)
        let allDtsKeys = api.required.union(api.optional)
        XCTAssertEqual(
            runtimeKeys,
            allDtsKeys,
            "CouchPhone runtime exports vs CouchPhoneAPI in couchkit-phone.d.ts drifted (missing in .d.ts: \(runtimeKeys.subtracting(allDtsKeys).sorted()), missing in runtime: \(allDtsKeys.subtracting(runtimeKeys).sorted()))"
        )
    }
}
