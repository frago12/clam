import Config
import Foundation
import Git
import Store
import Tools

/// What setup would create. `make` writes nothing; `apply` writes it all.
public struct SetupPlan: Sendable {
    public let folder: URL
    public let tools: [(name: String, location: ToolLocation)]
    public let config: ClamConfig

    /// `keeping` is the clam's current settings when setup runs again: its folders and network stay.
    public static func make(
        folder: URL,
        toolNames: [String],
        profileNames: [String],
        keeping current: ClamConfig?,
        finder: ToolFinder,
        userHome: URL,
    ) throws -> SetupPlan {
        let tools = try toolNames.map { (name: $0, location: try finder.find($0)) }
        let found = Dictionary(
            tools.compactMap { tool -> (String, String)? in
                guard case .found(let program) = tool.location else {
                    return nil
                }
                return (tool.name, HomePath.abbreviate(program, home: userHome))
            },
            uniquingKeysWith: { first, _ in first },
        )
        let fromHomebrew = found.values.contains { $0.hasPrefix("/opt/homebrew/") }
        let profiles = profileNames + (fromHomebrew && !profileNames.contains("homebrew") ? ["homebrew"] : [])
        let mainRepository = try GitWorktree.mainRepository(of: folder)
        let config = ClamConfig(
            folder: HomePath.abbreviate(folder, home: userHome),
            profiles: profiles,
            folders: current.map(\.folders) ?? ClamConfig.Folders(write: [], read: []),
            tools: found,
            network: current.map(\.network) ?? ClamConfig.Network(domains: [], ports: []),
            mainRepository: mainRepository.map { HomePath.abbreviate($0, home: userHome) },
        )
        return SetupPlan(folder: folder, tools: tools, config: config)
    }

    /// Creates the clam, or rewrites the settings of the one it replaces, then links the tools
    /// and prepares the private home.
    public func apply(in store: ClamStore, replacing existing: Clam?, userHome: URL) throws -> Clam {
        let clam: Clam
        if let existing {
            try config.write(to: existing.configFile)
            clam = existing
        } else {
            clam = try store.create(for: folder, config: config)
        }
        try ToolLinks.sync(config.toolPaths(home: userHome), in: clam.bin)
        try GitIdentity.copy(into: clam.home)
        try Self.shellStartup.write(to: clam.home.appending(path: ".zshrc"), atomically: true, encoding: .utf8)
        return clam
    }

    static let shellStartup = """
        # Written by clam setup. The prompt shows which clam you are in.
        setopt NO_BG_NICE
        PROMPT="[clam:${CLAM}] %1~ %# "

        """
}
