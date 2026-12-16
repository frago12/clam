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

    /// What `/usr/bin/git`, `/usr/bin/python3` and the other launchers need to read for the developer folder
    /// xcode-select picks. base.sb opens the Command Line Tools; Xcode needs its whole bundle, which the launchers
    /// load frameworks and `Info.plist` from, and the preferences file that records the accepted license.
    public static func developerReadPaths(selected: URL = selectedDeveloperLink) -> [URL] {
        let folder = selected.resolvingSymlinksInPath()
        guard folder != selected, !folder.path(percentEncoded: false).hasPrefix("/Library/Developer/CommandLineTools") else {
            return []
        }
        let components = folder.pathComponents
        guard let app = components.lastIndex(where: { $0.hasSuffix(".app") }) else {
            return [URL(filePath: NSString.path(withComponents: components))]
        }
        let bundle = URL(filePath: NSString.path(withComponents: Array(components[...app])))
        return [bundle, URL(filePath: "/Library/Preferences/com.apple.dt.Xcode.plist")]
    }

    /// The link xcode-select writes: `/private/var/select/developer_dir` since macOS 27, `xcode_select_link` before.
    public static var selectedDeveloperLink: URL {
        let current = URL(filePath: "/private/var/select/developer_dir")
        return FileManager.default.fileExists(atPath: current.path(percentEncoded: false)) ? current : URL(filePath: "/private/var/db/xcode_select_link")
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
    /// Makes `bin` hold exactly one link per tool.
    public static func sync(_ tools: [String: URL], in bin: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        for entry in try files.contentsOfDirectory(atPath: bin.path(percentEncoded: false)) {
            try files.removeItem(at: bin.appending(path: entry))
        }
        for (name, program) in tools {
            try files.createSymbolicLink(at: bin.appending(path: name), withDestinationURL: program)
        }
    }
}
