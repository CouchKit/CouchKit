import PackagePlugin

/// Strips every `.ts` / `.mts` / `.cts` script in a target to a same-named `.js` resource at build time.
/// Declaration files (`.d.ts`) are ignored.
@main
struct CouchKitTypeScriptPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        guard let target = target as? SourceModuleTarget else { return [] }
        return try stripCommands(
            targetName: target.name,
            files: target.sourceFiles.map(\.path),
            tool: context.tool(named: "CouchKitTypeScriptTool").path,
            outputDirectory: context.pluginWorkDirectory
        )
    }

    private func stripCommands(
        targetName: String,
        files: [Path],
        tool: Path,
        outputDirectory: Path
    ) throws -> [Command] {
        let scripts = files.filter(Self.isGameScript)
        if scripts.isEmpty {
            Diagnostics.warning(
                "CouchKitTypeScriptPlugin found no .ts, .mts, or .cts scripts in target '\(targetName)'. Add each script as an individual target member (not inside a folder reference or SwiftPM .copy directory), or remove the plugin from this target."
            )
            return []
        }
        var sourceByOutput = Dictionary(
            files.filter { $0.extension?.lowercased() == "js" }.map { ($0.lastComponent.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return try scripts.map { script in
            let outputName = script.stem + ".js"
            // Resources are flattened into one bundle directory, so names must be unique.
            if let existing = sourceByOutput.updateValue(script, forKey: outputName.lowercased()) {
                throw PluginError.duplicateOutput(target: targetName, name: outputName, first: existing, second: script)
            }
            let output = outputDirectory.appending(outputName)
            return .buildCommand(
                displayName: "Strip TypeScript \(script.lastComponent)",
                executable: tool,
                arguments: [script, output],
                inputFiles: [script],
                outputFiles: [output]
            )
        }
    }

    private static func isGameScript(_ path: Path) -> Bool {
        guard let ext = path.extension?.lowercased(), ["ts", "mts", "cts"].contains(ext) else { return false }
        return !path.stem.lowercased().hasSuffix(".d")
    }
}

private enum PluginError: Error, CustomStringConvertible {
    case duplicateOutput(target: String, name: String, first: Path, second: Path)

    var description: String {
        switch self {
        case let .duplicateOutput(target, name, first, second):
            return "Target '\(target)' would bundle two scripts as \(name): \(first) and \(second). Rename or exclude one."
        }
    }
}

#if canImport(XcodeProjectPlugin)
import XcodeProjectPlugin

extension CouchKitTypeScriptPlugin: XcodeBuildToolPlugin {
    func createBuildCommands(context: XcodePluginContext, target: XcodeTarget) throws -> [Command] {
        try stripCommands(
            targetName: target.displayName,
            files: target.inputFiles.map(\.path),
            tool: context.tool(named: "CouchKitTypeScriptTool").path,
            outputDirectory: context.pluginWorkDirectory
        )
    }
}
#endif
