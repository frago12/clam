import Config
import CryptoKit
import Foundation

public struct Clam: Sendable {
    static let configName = "clam.json"

    public let folder: URL
    /// `~/.clam/<name>`: the clam's settings, private home, secrets, tool links and logs.
    let directory: URL

    public var name: String { directory.lastPathComponent }
    public var configFile: URL { directory.appending(path: Self.configName) }
    public var home: URL { directory.appending(path: "home") }
    public var envFile: URL { directory.appending(path: "env") }
    public var bin: URL { directory.appending(path: "bin") }
    public var auditFile: URL { directory.appending(path: "audit.jsonl") }
    public var proxyLog: URL { directory.appending(path: "proxy.log") }
}

public enum StoreError: Error, CustomStringConvertible {
    case alreadyExists(URL)

    public var description: String {
        switch self {
        case .alreadyExists(let folder): "\(folder.path(percentEncoded: false)) already has a clam"
        }
    }
}

/// Each clam is a folder of `~/.clam` holding `clam.json`. clam's own folders there, such as `versions`, hold none.
public struct ClamStore: Sendable {
    let root: URL
    let userHome: URL

    public init(root: URL, userHome: URL) {
        self.root = root
        self.userHome = userHome
    }

    /// The clam of this folder or of the nearest folder above it.
    public func clam(for folder: URL) throws -> Clam? {
        let path = HomePath.normalized(folder)
        return try all()
            .map { (clam: $0, path: HomePath.normalized($0.folder)) }
            .filter { HomePath.contains($0.path, path) }
            .max { $0.path.count < $1.path.count }?
            .clam
    }

    public func create(for folder: URL, config: ClamConfig) throws -> Clam {
        let path = HomePath.normalized(folder)
        if try all().contains(where: { HomePath.normalized($0.folder) == path }) {
            throw StoreError.alreadyExists(folder)
        }
        let clam = Clam(folder: folder, directory: root.appending(path: Self.name(for: folder)))
        let files = FileManager.default
        try files.createDirectory(at: clam.home, withIntermediateDirectories: true)
        try config.write(to: clam.configFile)
        let envPath = clam.envFile.path(percentEncoded: false)
        guard files.createFile(atPath: envPath, contents: Data(), attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: envPath])
        }
        return clam
    }

    public func all() throws -> [Clam] {
        guard FileManager.default.fileExists(atPath: root.path(percentEncoded: false)) else {
            return []
        }
        let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        var clams: [Clam] = []
        for folder in folders {
            let configFile = folder.appending(path: Clam.configName)
            guard FileManager.default.fileExists(atPath: configFile.path(percentEncoded: false)) else {
                continue
            }
            let saved = try JSONC.read(SavedFolder.self, from: configFile)
            clams.append(Clam(folder: HomePath.expand(saved.folder, home: userHome), directory: folder))
        }
        return clams.sorted { $0.name < $1.name }
    }

    public func remove(_ clam: Clam) throws {
        try FileManager.default.removeItem(at: clam.directory)
    }

    static func name(for folder: URL) -> String {
        let digest = SHA256.hash(data: Data(HomePath.normalized(folder).utf8))
        let suffix = digest.prefix(3).map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
        let base = folder.lastPathComponent.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return "\(base.isEmpty ? "clam" : base)-\(suffix)"
    }
}

/// Store reads only `folder`, so one clam's broken settings don't hide the others.
private struct SavedFolder: Decodable {
    let folder: String
}
