import Config
import Foundation
import Profiles

public enum PolicyError: Error, CustomStringConvertible {
    case unsafeFolder(String, reason: String)
    case badPort(Int)
    case worktreeNotSetUp
    case badBranch(String)

    public var description: String {
        switch self {
        case .unsafeFolder(let path, let reason): "clam won't open \(path): \(reason)"
        case .badPort(let port): "\(port) isn't a port: use 1 to 65535"
        case .worktreeNotSetUp: "this clam's settings name a main repo but not the worktree and branch. Run `clam setup` again"
        case .badBranch(let branch): "\(branch) isn't a branch name clam can open"
        }
    }
}

/// Everything one clam may do. Built from data: it starts no programs and only follows links to check folders.
public struct ClamPolicy: Equatable, Sendable {
    public let project: URL
    /// Folders whose `.git` the clam must not plant anything in: the project, the main repo of a worktree and extra write folders.
    public let repositories: [URL]
    /// The main repo when the project is a linked worktree.
    public let mainRepository: URL?
    /// The worktree's branch ref in the main repo's `.git`, nil when HEAD is detached.
    public let branchRef: URL?
    /// Folders git runs hooks from, outside `.git` too (`core.hooksPath`): the clam must not write to them.
    public let hookFolders: [URL]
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
        hookFolders: [URL],
        home: URL,
        bin: URL,
        userHome: URL,
        clamRoot: URL,
    ) throws -> ClamPolicy {
        let expand = { (path: String) in HomePath.expand(path, home: userHome) }
        let project = expand(config.folder)
        let mainRepository = config.mainRepository.map(expand)
        let mainGitWritable: [URL]
        let branchRef: URL?
        if let mainRepository {
            mainGitWritable = try worktreeWritable(in: mainRepository.appending(path: ".git"), config: config)
            // worktreeWritable has checked the branch name.
            branchRef = config.branch.map { mainRepository.appending(path: ".git/refs/heads/\($0)") }
        } else {
            mainGitWritable = []
            branchRef = nil
        }
        let extraWritable = (config.folders.write + profiles.flatMap(\.write)).map(expand)
        let writable = [project] + mainGitWritable + extraWritable
        let readable = (config.folders.read + profiles.flatMap(\.read)).map(expand)
            + [mainRepository?.appending(path: ".git")].compactMap(\.self) + toolPaths
        for folder in unique(writable + readable) {
            try refuseUnsafe(folder, userHome: userHome, clamRoot: clamRoot)
        }
        let ports = Set(config.network.ports + profiles.flatMap(\.ports)).sorted()
        if let bad = ports.first(where: { !(1...65_535).contains($0) }) {
            throw PolicyError.badPort(bad)
        }
        let system = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"].map { URL(filePath: $0) }
        return ClamPolicy(
            project: project,
            repositories: unique([project] + [mainRepository].compactMap(\.self) + extraWritable),
            mainRepository: mainRepository,
            branchRef: branchRef,
            hookFolders: hookFolders,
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

    /// What a worktree's git needs in the main repo's `.git`. The main checkout's own HEAD and index, other branches,
    /// `packed-refs`, `info` and other worktrees stay read-only, so nothing in the main checkout changes under you.
    /// git 2.54 takes the `packed-refs` lock on every commit; the lock may be made, but `packed-refs` can't be replaced.
    static func worktreeWritable(in mainGit: URL, config: ClamConfig) throws -> [URL] {
        guard let worktree = config.worktree else {
            throw PolicyError.worktreeNotSetUp
        }
        var paths = ["objects", "logs", "refs/remotes", "refs/tags", "refs/stash", "refs/stash.lock", "packed-refs.lock", "worktrees/\(worktree)"]
        if let branch = config.branch {
            guard !branch.isEmpty, !branch.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
                throw PolicyError.badBranch(branch)
            }
            paths += ["refs/heads/\(branch)", "refs/heads/\(branch).lock"]
        }
        return paths.map { mainGit.appending(path: $0) }
    }

    /// Throws `unsafeFolder` for a folder no clam may open. Setup calls it before it asks anything.
    public static func refuseUnsafe(_ folder: URL, userHome: URL, clamRoot: URL) throws {
        try refuseUnsafe(
            folder,
            home: HomePath.normalized(userHome.resolvingSymlinksInPath()),
            root: HomePath.normalized(clamRoot.resolvingSymlinksInPath()),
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
