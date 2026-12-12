import Foundation

public enum ToolLocation: Equatable, Sendable {
    case found(URL)
    case builtIn
    case notFound
}

/// Finds programs by name. Programs in the system folders are already in every clam.
public struct ToolFinder: Sendable {
    static let systemFolders = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"].map { URL(filePath: $0) }

    let searchPath: [URL]

    public init(searchPath: [URL]) {
        self.searchPath = searchPath
    }

    public func find(_ name: String) throws -> ToolLocation {
        guard !name.isEmpty, !name.contains("/") else {
            return .notFound
        }
        if try Self.systemFolders.contains(where: { try Self.isProgram($0.appending(path: name)) }) {
            return .builtIn
        }
        guard let program = try searchPath.map({ $0.appending(path: name) }).first(where: Self.isProgram) else {
            return .notFound
        }
        return .found(program)
    }

    static func isProgram(_ file: URL) throws -> Bool {
        guard FileManager.default.isExecutableFile(atPath: file.path(percentEncoded: false)) else {
            return false
        }
        return try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == false
    }
}

public enum ToolError: Error, CustomStringConvertible {
    case otoolFailed(URL, String)

    public var description: String {
        switch self {
        case .otoolFailed(let tool, let output):
            "couldn't list the libraries of \(tool.path(percentEncoded: false)): \(output)"
        }
    }
}

public enum ToolFiles {
    /// The tool, its install folder and the libraries it loads from outside the system folders.
    public static func readPaths(for tool: URL) throws -> [URL] {
        try ([tool] + libraries(of: tool.resolvingSymlinksInPath())).flatMap { file in
            [file, installFolder(of: file.resolvingSymlinksInPath(), linkedFrom: file)]
        }
    }

    /// A link to `Cellar/node/26.1/bin/node` is installed in `Cellar/node/26.1`.
    /// A program that is not a link stays in its own folder, so `/usr/local/bin/x` doesn't open `/usr/local`.
    static func installFolder(of program: URL, linkedFrom link: URL) -> URL {
        let folder = program.deletingLastPathComponent()
        if program != link, ["bin", "lib"].contains(folder.lastPathComponent) {
            return folder.deletingLastPathComponent()
        }
        return folder
    }

    static func libraries(of program: URL) throws -> [URL] {
        let otool = Process()
        otool.executableURL = URL(filePath: "/usr/bin/otool")
        otool.arguments = ["-L", program.path(percentEncoded: false)]
        let output = Pipe()
        otool.standardOutput = output
        otool.standardError = output
        try otool.run()
        let data = try output.fileHandleForReading.readToEnd()
        otool.waitUntilExit()
        guard let data else {
            throw ToolError.otoolFailed(program, "no output")
        }
        let text = String(decoding: data, as: UTF8.self)
        guard otool.terminationStatus == 0 else {
            throw ToolError.otoolFailed(program, text)
        }
        return parseLibraries(text)
    }

    static func parseLibraries(_ otoolOutput: String) -> [URL] {
        otoolOutput.split(separator: "\n").dropFirst().compactMap { line in
            let path = line.trimmingCharacters(in: .whitespaces).split(separator: " (").first.map(String.init)
            guard let path, path.hasPrefix("/"), !path.hasPrefix("/usr/lib/"), !path.hasPrefix("/System/") else {
                return nil
            }
            return URL(filePath: path)
        }
    }
}

public enum ToolLinks {
    /// Makes `bin` hold exactly one link per tool. Leaves it alone when it already does, so sessions starting together don't collide.
    /// shortcut: two starts right after the tool list changes can still collide, upgrade to a lock if that shows up.
    public static func sync(_ tools: [String: URL], in bin: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        let entries = try files.contentsOfDirectory(atPath: bin.path(percentEncoded: false))
        let linked = try Set(entries) == Set(tools.keys) && tools.allSatisfy { name, program in
            let link = bin.appending(path: name)
            return try link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true
                && files.destinationOfSymbolicLink(atPath: link.path(percentEncoded: false)) == program.path(percentEncoded: false)
        }
        if linked {
            return
        }
        for entry in entries {
            try files.removeItem(at: bin.appending(path: entry))
        }
        for (name, program) in tools {
            try files.createSymbolicLink(at: bin.appending(path: name), withDestinationURL: program)
        }
    }
}
