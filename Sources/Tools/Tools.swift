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
    /// The tool, the links on the way to it, its install folder and the libraries it loads from outside the system folders.
    public static func readPaths(for tool: URL) throws -> [URL] {
        try ([tool] + libraries(of: tool.resolvingSymlinksInPath())).flatMap { file in
            try links(toward: file) + [installFolder(of: file.resolvingSymlinksInPath(), linkedFrom: file)]
        }
    }

    /// `file` and every link followed to reach it, such as `current` in `current/bin/codex`: the sandbox has to read each one.
    /// A link is named by its folder with links followed, as Seatbelt matches it. Links in `/` are `/etc`, `/tmp` and `/var`,
    /// which base.sb opens; listing them here would open all of `/private/var`.
    static func links(toward file: URL) throws -> [URL] {
        var links = [file]
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
            return links
        }
        var folder = "/"
        var rest = file.pathComponents.filter { $0 != "/" }
        // How many names come before the file's own name, which `links` already holds. nil once it is passed.
        var beforeOwnName: Int? = rest.count - 1
        while !rest.isEmpty {
            let name = rest.removeFirst()
            let isOwnName = beforeOwnName == 0
            beforeOwnName = beforeOwnName.flatMap { $0 > 0 ? $0 - 1 : nil }
            if name == "." || name == ".." {
                folder = name == "." ? folder : (folder as NSString).deletingLastPathComponent
                continue
            }
            let path = (folder as NSString).appendingPathComponent(name)
            guard try URL(filePath: path).resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true else {
                folder = path
                continue
            }
            if folder != "/", !isOwnName, !links.contains(where: { $0.path(percentEncoded: false) == path }) {
                links.append(URL(filePath: path))
            }
            let target = try FileManager.default.destinationOfSymbolicLink(atPath: path)
            let targetNames = (target as NSString).pathComponents.filter { $0 != "/" }
            if target.hasPrefix("/") {
                folder = "/"
            }
            rest = targetNames + rest
            beforeOwnName = beforeOwnName.map { $0 + targetNames.count }
        }
        return links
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
