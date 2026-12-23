import Foundation

/// CLI implementation for `CouchKitTypeScriptTool`.
///
/// Kept in `CouchKitTypeScript` so `Sources/CouchKitTypeScriptTool/main.swift` stays a thin
/// entry point and test targets never link the plugin's executable target directly.
package enum CouchTypeScriptTool {
    package static let usage = "usage: CouchKitTypeScriptTool <input.ts> <output.js>"

    package static func run(
        arguments: [String],
        writeError: (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
    ) -> Int32 {
        guard arguments.count == 2 else {
            writeError(usage)
            return 2
        }

        let input = URL(fileURLWithPath: arguments[0])
        let output = URL(fileURLWithPath: arguments[1])

        do {
            let source = try String(contentsOf: input, encoding: .utf8)
            let javaScript = try CouchTypeScriptStripper.validateAndStrip(source: source, url: input)
            try FileManager.default.createDirectory(
                at: output.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(javaScript.utf8).write(to: output)
            return 0
        } catch let error as CouchTypeScriptError {
            writeError(error.localizedDescription)
            return 1
        } catch {
            writeError("\(input.path): error: \(error.localizedDescription)")
            return 1
        }
    }
}
