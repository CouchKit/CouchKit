// golden-compare <run-dir> <scenes.json> <device>...  (scripts/device-test/golden runs it)
// Diffs each device's frame against the browser reference and writes, into <run-dir>:
//   comp-<scene>.png   reference | device… on top, |reference − device| ×4 below, with the numbers
//   summary.md, summary.json
// Layout read: <run-dir>/reference/<scene>.png and <run-dir>/<device>/<scene>.png (+ <scene>.json reports).
// Exit status 1 when any scene fails without an `expect` entry saying it is known to fail on that device.
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Tolerance: Decodable { let psnrMin: Double; let badThreshold: Int; let maxBadPct: Double }
struct Expectation: Decodable { let status: String; let blockedBy: String? }
struct SceneSpec: Decodable {
    let name: String
    let capture: String
    let tolerance: Tolerance
    let expect: [String: Expectation]?
}
/// A GL error that is a known runtime bug: entries matching `code` (e.g. "0x502") raised by `call` (the traced GL
/// call name) are reported but don't fail a scene.
struct KnownGLError: Decodable { let code: String; let call: String; let blockedBy: String }
struct Manifest: Decodable { let golden: [SceneSpec]; let knownGLErrors: [KnownGLError]? }

struct Metrics: Encodable { let psnr: Double; let maxErr: Int; let meanAbsErr: Double; let badPct: Double }
struct Result: Encodable {
    let scene: String
    let device: String
    let verdict: String  // pass, fail, xfail (known failure), xpass (known failure that now passes)
    let metrics: Metrics?
    let note: String?
}

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write(Data("usage: golden-compare <run-dir> <scenes.json> <device>...\n".utf8))
    exit(2)
}
let runDir = URL(fileURLWithPath: args[1])
let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
let devices = Array(args.dropFirst(3))
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func load(_ url: URL) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

/// RGBX bytes of `image` drawn at `width`×`height` (high-quality resampling when the sizes differ).
func pixels(_ image: CGImage, _ width: Int, _ height: Int) -> [UInt8] {
    var px = [UInt8](repeating: 0, count: width * height * 4)
    px.withUnsafeMutableBytes { buf in
        let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return px
}

func image(_ px: [UInt8], _ width: Int, _ height: Int) -> CGImage {
    var copy = px
    return copy.withUnsafeMutableBytes { buf in
        CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    }
}

func measure(_ ref: [UInt8], _ dev: [UInt8], badThreshold: Int) -> (Metrics, [UInt8]) {
    var sq = 0.0, abs = 0.0, maxErr = 0, bad = 0
    var diff = [UInt8](repeating: 255, count: ref.count)
    for i in stride(from: 0, to: ref.count, by: 4) {
        var worst = 0
        for c in 0..<3 {
            let d = Swift.abs(Int(ref[i + c]) - Int(dev[i + c]))
            sq += Double(d * d)
            abs += Double(d)
            worst = max(worst, d)
            diff[i + c] = UInt8(min(255, d * 4))
        }
        maxErr = max(maxErr, worst)
        if worst > badThreshold { bad += 1 }
    }
    let samples = Double(ref.count / 4 * 3), count = Double(ref.count / 4)
    let mse = sq / samples
    let psnr = mse == 0 ? 99 : 10 * log10(255 * 255 / mse)
    let r = { (v: Double, p: Double) in (v * p).rounded() / p }
    return (Metrics(psnr: r(psnr, 100), maxErr: maxErr, meanAbsErr: r(abs / samples, 1000), badPct: r(Double(bad) / count * 100, 1000)), diff)
}

// MARK: comparison sheet

let pw = 640, ph = 360, pad = 16, captionH = 30, titleH = 48, footerLine = 22
func sheet(scene: String, ref: CGImage, panels: [(String, CGImage?, CGImage?, String)]) -> CGImage {
    let cols = 1 + panels.count
    let w = pad + cols * (pw + pad)
    let h = titleH + 2 * (captionH + ph + pad) + footerLine * panels.count + pad
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.interpolationQuality = .high
    func text(_ s: String, _ x: Int, _ top: Int, _ size: CGFloat, bold: Bool = false) {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.92, green: 0.9, blue: 0.86, alpha: 1),
        ]
        ctx.textPosition = CGPoint(x: x, y: h - top - Int(size))
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs)), ctx)
    }
    func panel(_ img: CGImage?, _ col: Int, _ row: Int, _ caption: String) {
        let x = pad + col * (pw + pad), top = titleH + row * (captionH + ph + pad)
        text(caption, x, top + 4, 16, bold: true)
        let rect = CGRect(x: x, y: h - (top + captionH + ph), width: pw, height: ph)
        if let img { ctx.draw(img, in: rect) } else {
            ctx.setFillColor(CGColor(red: 0.3, green: 0.08, blue: 0.08, alpha: 1))
            ctx.fill(rect)
        }
    }
    text("DeviceTest · \(scene)", pad, 12, 22, bold: true)
    panel(ref, 0, 0, "reference (desktop WebGL2)")
    for (i, (device, dev, diff, line)) in panels.enumerated() {
        panel(dev, i + 1, 0, device)
        panel(diff, i + 1, 1, "|reference − \(device)| ×4")
        text(line, pad, titleH + 2 * (captionH + ph + pad) + i * footerLine, 15)
    }
    return ctx.makeImage()!
}

func writePNG(_ img: CGImage, _ url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
}

/// Entries look like "0x502@frame0 drawBuffers(Array)" (traced) or "0x502@frame0".
func knownGLError(_ entry: String) -> KnownGLError? {
    let code = entry.split(separator: "@").first.map(String.init) ?? entry
    let call = entry.split(separator: " ", maxSplits: 1).dropFirst().first.map { String($0.prefix { $0 != "(" }) }
    return manifest.knownGLErrors?.first { $0.code == code && $0.call == call }
}

/// (error, known): `error` fails the scene; `known` lists GL errors that match `knownGLErrors`.
func sceneError(_ url: URL) -> (error: String?, known: String?) {
    guard let data = try? Data(contentsOf: url),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        return ("no report (\(url.lastPathComponent) missing or unreadable)", nil)
    }
    if let error = json["error"] as? String { return (error.components(separatedBy: "\n").first, nil) }
    let gl = ((json["glErrors"] as? [Any]) ?? []).map { ($0 as? Int).map { "0x" + String($0, radix: 16) } ?? "\($0)" }
    let shader = (json["shaderErrors"] as? [String]) ?? []
    let unknown = gl.filter { knownGLError($0) == nil }
    let known = Array(Set(gl.compactMap { e in knownGLError(e).map { "\($0.code) \($0.call) (\($0.blockedBy))" } })).sorted()
    let knownNote = known.isEmpty ? nil : "known GL errors " + known.joined(separator: ", ")
    if !unknown.isEmpty { return ("GL errors " + unknown.joined(separator: " "), knownNote) }
    if let first = shader.first { return ("shader error: " + first.prefix(120), knownNote) }
    return (nil, knownNote)
}

// MARK: run

var results: [Result] = []
// Scenes left out of this run (run.sh --scenes) have no reference report and are skipped.
for spec in manifest.golden where FileManager.default.fileExists(atPath: runDir.appendingPathComponent("reference/\(spec.name).json").path) {
    let tolerance = spec.tolerance
    let refURL = runDir.appendingPathComponent("reference/\(spec.name).png")
    guard let ref = load(refURL) else {
        results.append(Result(scene: spec.name, device: "reference", verdict: "fail", metrics: nil,
                              note: sceneError(runDir.appendingPathComponent("reference/\(spec.name).json")).error ?? "no reference image"))
        continue
    }
    let (rw, rh) = (ref.width, ref.height)
    let refPx = pixels(ref, rw, rh)
    var panels: [(String, CGImage?, CGImage?, String)] = []
    for device in devices {
        let dir = runDir.appendingPathComponent(device)
        let expectation = spec.expect?[device] ?? spec.expect?["tvos"]
        let knownFail = expectation?.status == "fail"
        var metrics: Metrics?
        var passed = false
        let (sceneFailure, knownNote) = sceneError(dir.appendingPathComponent("\(spec.name).json"))
        var note = sceneFailure
        var devImage: CGImage?, diffImage: CGImage?
        if let dev = load(dir.appendingPathComponent("\(spec.name).png")) {
            let (m, diff) = measure(refPx, pixels(dev, rw, rh), badThreshold: tolerance.badThreshold)
            metrics = m
            devImage = dev
            diffImage = image(diff, rw, rh)
            passed = note == nil && m.psnr >= tolerance.psnrMin && m.badPct <= tolerance.maxBadPct
            if note == nil && !passed {
                note = "PSNR \(m.psnr) (min \(tolerance.psnrMin)), \(m.badPct)% of pixels off by > \(tolerance.badThreshold) (max \(tolerance.maxBadPct)%)"
            }
        } else if note == nil {
            note = "no frame captured"
        }
        if let knownNote { note = [note, knownNote].compactMap { $0 }.joined(separator: " · ") }
        let verdict = passed ? (knownFail ? "xpass" : "pass") : (knownFail ? "xfail" : "fail")
        if knownFail, let blocker = expectation?.blockedBy { note = [note, "known: \(blocker)"].compactMap { $0 }.joined(separator: " · ") }
        results.append(Result(scene: spec.name, device: device, verdict: verdict, metrics: metrics, note: note))
        let numbers = metrics.map { "PSNR \($0.psnr) dB · max \($0.maxErr) · mean \($0.meanAbsErr) · \($0.badPct)% > \(tolerance.badThreshold)" } ?? "—"
        panels.append((device, devImage, diffImage, "\(device): \(verdict.uppercased()) · \(numbers)\(note.map { " · " + $0 } ?? "")"))
    }
    writePNG(sheet(scene: spec.name, ref: ref, panels: panels), runDir.appendingPathComponent("comp-\(spec.name).png"))
}

var md = "# DeviceTest\n\n| scene | device | verdict | PSNR dB | max err | % bad | note |\n|---|---|---|---|---|---|---|\n"
for r in results {
    let m = r.metrics
    md += "| \(r.scene) | \(r.device) | **\(r.verdict.uppercased())** | \(m.map { "\($0.psnr)" } ?? "—") | \(m.map { "\($0.maxErr)" } ?? "—") | \(m.map { "\($0.badPct)" } ?? "—") | \(r.note ?? "") |\n"
}
try md.write(to: runDir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try encoder.encode(results).write(to: runDir.appendingPathComponent("summary.json"))
print(md, terminator: "")
let failures = results.filter { $0.verdict == "fail" }
if !failures.isEmpty {
    print("\n\(failures.count) unexpected failure(s): " + failures.map { "\($0.scene)@\($0.device)" }.joined(separator: ", "))
    exit(1)
}
