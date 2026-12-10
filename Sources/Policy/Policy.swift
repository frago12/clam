import Config
import Foundation
import Profiles

public enum PolicyError: Error, CustomStringConvertible {
    case unsafeFolder(String, reason: String)
    case badPort(Int)

    public var description: String {
        switch self {
        case .unsafeFolder(let path, let reason): "clam won't open \(path): \(reason)"
        case .badPort(let port): "\(port) isn't a port: use 1 to 65535"
        }
    }
}

/// Everything one clam may do. Built from data: it starts no programs and only follows links to check folders.
public struct ClamPolicy: Equatable, Sendable {
    public let project: URL
    /// Folders whose `.git` the clam must not plant anything in: the project, the main repo of a worktree and extra write folders.
    public let repositories: [URL]
    public let userHome: URL
    public let clamRoot: URL
    public let home: URL
    public let bin: URL
    public let writable: [URL]
    public let readable: [URL]
    let searchPath: [URL]
    public var pathVariable: String { searchPath.map { $0.path(percentEncoded: false) }.joined(separator: ":") }
    public let domains: [String]
    public let ports: [Int]
    public let services: [String]
    public let rawRules: [String]

    public static func resolve(
        config: ClamConfig,
        profiles: [Profile],
        toolPaths: [URL],
        home: URL,
        bin: URL,
        userHome: URL,
        clamRoot: URL,
    ) throws -> ClamPolicy {
        let expand = { (path: String) in HomePath.expand(path, home: userHome) }
        let project = expand(config.folder)
        let mainRepositories = [config.mainRepository].compactMap(\.self).map(expand)
        let extraWritable = (config.folders.write + profiles.flatMap(\.write)).map(expand)
        let writable = [project] + mainRepositories.map { $0.appending(path: ".git") } + extraWritable
        let readable = (config.folders.read + profiles.flatMap(\.read)).map(expand) + toolPaths
        let realHome = HomePath.normalized(userHome.resolvingSymlinksInPath())
        let realRoot = HomePath.normalized(clamRoot.resolvingSymlinksInPath())
        for folder in unique(writable + readable) {
            try refuseUnsafe(folder, home: realHome, root: realRoot)
        }
        let ports = Set(config.network.ports + profiles.flatMap(\.ports)).sorted()
        if let bad = ports.first(where: { !(1...65_535).contains($0) }) {
            throw PolicyError.badPort(bad)
        }
        let system = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"].map { URL(filePath: $0) }
        return ClamPolicy(
            project: project,
            repositories: unique([project] + mainRepositories + extraWritable),
            userHome: userHome,
            clamRoot: clamRoot,
            home: home,
            bin: bin,
            writable: unique(writable + [home]),
            readable: unique(readable + [bin]),
            searchPath: unique([bin] + profiles.flatMap(\.path).map(expand) + system),
            domains: Set(config.network.domains + profiles.flatMap(\.domains)).sorted(),
            ports: ports,
            services: Set(profiles.flatMap(\.services)).sorted(),
            rawRules: profiles.flatMap(\.rules),
        )
    }

    /// A folder that is your home, above it or inside `~/.clam` would let the clam reach its own settings.
    /// Links are followed first, because the sandbox allows the folder a link points to.
    /// `home` and `root` are given with their links already followed.
    static func refuseUnsafe(_ folder: URL, home: String, root: String) throws {
        let path = HomePath.normalized(folder.resolvingSymlinksInPath())
        if HomePath.contains(path, home) {
            throw PolicyError.unsafeFolder(path, reason: "it is your home folder or above it")
        }
        if HomePath.contains(path, root) || HomePath.contains(root, path) {
            throw PolicyError.unsafeFolder(path, reason: "it holds clam's own settings")
        }
    }

    private static func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { seen.insert(HomePath.normalized($0)).inserted }
    }
}
