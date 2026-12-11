import Foundation

public struct ClamConfig: Codable, Equatable, Sendable {
    public struct Folders: Codable, Equatable, Sendable {
        public var write: [String]
        public var read: [String]

        public init(write: [String], read: [String]) {
            self.write = write
            self.read = read
        }
    }

    public struct Network: Codable, Equatable, Sendable {
        public var domains: [String]
        public var ports: [Int]

        public init(domains: [String], ports: [Int]) {
            self.domains = domains
            self.ports = ports
        }
    }

    public var folder: String
    public var profiles: [String]
    public var folders: Folders
    public var tools: [String: String]
    public var network: Network
    /// Set when the folder is a linked worktree: the main repo, the worktree's folder under its `.git/worktrees`,
    /// and the branch checked out at setup, the only branch the clam may move.
    public var mainRepository: String?
    public var worktree: String?
    public var branch: String?

    public init(
        folder: String,
        profiles: [String],
        folders: Folders,
        tools: [String: String],
        network: Network,
        mainRepository: String?,
        worktree: String?,
        branch: String?,
    ) {
        self.folder = folder
        self.profiles = profiles
        self.folders = folders
        self.tools = tools
        self.network = network
        self.mainRepository = mainRepository
        self.worktree = worktree
        self.branch = branch
    }

    /// The `tools` paths, with `~` expanded.
    public func toolPaths(home: URL) -> [String: URL] {
        tools.mapValues { HomePath.expand($0, home: home) }
    }

    public static func read(from file: URL) throws -> ClamConfig {
        try JSONC.read(ClamConfig.self, from: file)
    }

    public func write(to file: URL) throws {
        try JSONC.write(self, to: file)
    }
}
