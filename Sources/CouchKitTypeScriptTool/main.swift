import CouchKitTypeScript
import Foundation

// Build-time entry point for `CouchKitTypeScriptPlugin`. Errors go to stderr as
// `file:line:column: error: …` so Xcode and SwiftPM attach them to the `.ts` source.
exit(CouchTypeScriptTool.run(arguments: Array(CommandLine.arguments.dropFirst())))
