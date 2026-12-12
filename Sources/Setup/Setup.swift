import Config
import Foundation
import Git
import Store
import Tools

/// What setup would create. `make` writes nothing; `apply` writes it all.
public struct SetupPlan: Sendable {
    let folder: URL
    public let tools: [(name: String, location: ToolLocation)]
    public let config: ClamConfig

    /// `keeping` is the clam's current settings when setup runs again: its folders and network stay,
    /// and so do its profiles that setup didn't offer as a choice.
    public static func make(
        folder: URL,
        toolNames: [String],
        profileNames: [String],
        offered: [String],
        keeping current: ClamConfig?,
        finder: ToolFinder,
        userHome: URL,
    ) throws -> SetupPlan {
        var seen = Set<String>()
        let tools = try toolNames.filter { seen.insert($0).inserted }.map { (name: $0, location: try finder.find($0)) }
        let found = Self.programs(tools).mapValues { HomePath.abbreviate($0, home: userHome) }
        let fromHomebrew = found.values.contains { $0.hasPrefix("/opt/homebrew/") }
        var profiles = profileNames
        if let current {
            for name in current.profiles where !offered.contains(name) && !profiles.contains(name) {
                profiles.append(name)
            }
        }
        if fromHomebrew && !profiles.contains("homebrew") {
            profiles.append("homebrew")
        }
        let worktree = try GitWorktree.find(in: folder)
        let config = ClamConfig(
            folder: HomePath.abbreviate(folder, home: userHome),
            profiles: profiles,
            folders: current.map(\.folders) ?? ClamConfig.Folders(write: [], read: []),
            tools: found,
            network: current.map(\.network) ?? ClamConfig.Network(domains: [], ports: []),
            mainRepository: worktree.map { HomePath.abbreviate($0.mainRepository, home: userHome) },
            worktree: worktree?.name,
            branch: worktree?.branch,
        )
        return SetupPlan(folder: folder, tools: tools, config: config)
    }

    /// Creates the clam, or rewrites the settings of the one it replaces, then links the tools
    /// and prepares the private home.
    public func apply(in store: ClamStore, replacing existing: Clam?) throws -> Clam {
        let clam: Clam
        if let existing {
            try config.write(to: existing.configFile)
            clam = existing
        } else {
            clam = try store.create(for: folder, config: config)
        }
        try ToolLinks.sync(Self.programs(tools), in: clam.bin)
        try GitIdentity.copy(into: clam.home)
        try Self.shellStartup.write(to: clam.home.appending(path: ".zshrc"), atomically: true, encoding: .utf8)
        return clam
    }

    static func programs(_ tools: [(name: String, location: ToolLocation)]) -> [String: URL] {
        var programs: [String: URL] = [:]
        for tool in tools {
            if case .found(let program) = tool.location {
                programs[tool.name] = program
            }
        }
        return programs
    }

    static let shellStartup = """
        # Written by clam setup. The prompt shows which clam you are in.
        setopt NO_BG_NICE
        PROMPT="[clam:${CLAM}] %1~ %# "

        """
}
