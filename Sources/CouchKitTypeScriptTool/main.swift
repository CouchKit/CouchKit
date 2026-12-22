import CouchKitTypeScript
import Foundation

// Build-time entry point for `CouchKitTypeScriptPlugin`. Errors go to stderr as
// `file:line:column: error: …` so Xcode and SwiftPM attach them to the `.ts` source.

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count == 2, let inputPath = arguments.first, let outputPath = arguments.last else {
    fail("usage: CouchKitTypeScriptTool <input.ts> <output.js>", code: 2)
}

let input = URL(fileURLWithPath: inputPath)
let output = URL(fileURLWithPath: outputPath)

do {
    let source = try String(contentsOf: input, encoding: .utf8)
    let javaScript = try CouchTypeScriptStripper.validateAndStrip(source: source, url: input)
    try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(javaScript.utf8).write(to: output)
} catch let error as CouchTypeScriptError {
    fail(error.localizedDescription, code: 1)
} catch {
    fail("\(input.path): error: \(error.localizedDescription)", code: 1)
}
