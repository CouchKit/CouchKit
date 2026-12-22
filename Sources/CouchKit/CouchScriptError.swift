import Foundation
import JavaScriptCore

/// An uncaught JavaScript exception, with the place in the game script that caused it.
public struct CouchScriptError: Equatable, Sendable, CustomStringConvertible {
    public struct Location: Equatable, Sendable, CustomStringConvertible {
        public let file: String
        public let line: Int
        public let column: Int?

        public var description: String {
            column.map { "\(file):\(line):\($0)" } ?? "\(file):\(line)"
        }
    }

    public let message: String
    public let location: Location?

    /// For example `TypeError: null is not an object (evaluating 'hero.x') (game.js:42:7)`.
    public var description: String {
        location.map { "\(message) (\($0))" } ?? message
    }

    public init(message: String, location: Location? = nil) {
        self.message = message
        self.location = location
    }

    /// `shimName` names the shim's file. An error thrown inside the shim is reported at the script line that called it.
    public init(exception: JSValue?, shimName: String = "couchkit-shim.js") {
        message = exception?.toString() ?? "Unknown JavaScript exception"
        guard let exception, exception.isObject else {
            location = nil
            return
        }
        let frames = (Self.string("stack", of: exception) ?? "")
            .split(separator: "\n")
            .compactMap(Self.location(inFrame:))
        location = frames.first { $0.file != shimName } ?? Self.thrownLocation(of: exception) ?? frames.first
    }

    /// Parses one JavaScriptCore stack frame, such as `update@file:///games/game.js:12:7`.
    private static func location(inFrame frame: Substring) -> Location? {
        let source = frame.lastIndex(of: "@").map { frame[frame.index(after: $0)...] } ?? frame
        let parts = source.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 3,
              let line = Int(parts[parts.count - 2]),
              let column = Int(parts[parts.count - 1]),
              let file = fileName(parts.dropLast(2).joined(separator: ":")) else { return nil }
        return Location(file: file, line: line, column: column)
    }

    /// Syntax errors have a line but no stack frame in the script, and often no column.
    private static func thrownLocation(of exception: JSValue) -> Location? {
        guard let line = integer("line", of: exception), line > 0,
              let file = string("sourceURL", of: exception).flatMap(fileName) else { return nil }
        return Location(file: file, line: line, column: integer("column", of: exception))
    }

    private static func fileName(_ source: String) -> String? {
        let name = URL(string: source)?.lastPathComponent ?? URL(fileURLWithPath: source).lastPathComponent
        return name.isEmpty ? nil : name
    }

    private static func string(_ key: String, of value: JSValue) -> String? {
        guard let property = value.objectForKeyedSubscript(key), property.isString else { return nil }
        return property.toString()
    }

    private static func integer(_ key: String, of value: JSValue) -> Int? {
        guard let property = value.objectForKeyedSubscript(key), property.isNumber else { return nil }
        return Int(property.toInt32())
    }
}
