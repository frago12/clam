import Check
import Config
import Foundation
import Git
import Policy
import Profiles
import Proxy
import ProxyContract
import Seatbelt
import Session
import Store
import Tools

let clamVersion = "0.7.0"

enum UsageError: Error, CustomStringConvertible {
    case unknown([String])
    case noClam(URL)
    case missingResource(String)
    case unsafeClam(String, PolicyError)

    var description: String {
        switch self {
        case .unknown(let arguments): "unknown command: clam \(arguments.joined(separator: " ")). Run `clam help`"
        case .noClam(let folder): "\(folder.path(percentEncoded: false)) has no clam. Run `clam` to set one up"
        case .missingResource(let name): "\(name) is missing from clam's install folder. Reinstall clam"
        case .unsafeClam(let folder, let error):
            "\(error). An older clam set this clam up; run `clam rm` in \(folder) to remove it"
        }
    }
}

/// Every command works on the folder you're in. Commands call modules and print what they return.
struct Commands {
    let userHome: URL
    let clamRoot: URL
    let folder: URL
    let executable: URL
    let share: URL
    let store: ClamStore
    let catalog: ProfileCatalog
    let terminal = Terminal()

    var baseRules: URL { share.appending(path: "base.sb") }

    init() throws {
        userHome = FileManager.default.homeDirectoryForCurrentUser
        clamRoot = userHome.appending(path: ".clam")
        folder = URL(filePath: FileManager.default.currentDirectoryPath).standardizedFileURL
        guard let executable = Bundle.main.executableURL else {
            throw UsageError.missingResource("the clam program")
        }
        guard let share = Bundle.module.resourceURL?.appending(path: "share") else {
            throw UsageError.missingResource("share/")
        }
        self.executable = executable.resolvingSymlinksInPath()
        self.share = share
        store = ClamStore(root: clamRoot, userHome: userHome)
        catalog = ProfileCatalog(shipped: share.appending(path: "profiles"), user: clamRoot.appending(path: "profiles"))
    }

    func run(_ arguments: [String]) async throws -> Int32 {
        let rest = Array(arguments.dropFirst())
        switch arguments.first {
        case nil: return try await enter([], network: .allowlist)
        case "--": return try await enter(rest, network: .allowlist)
        case "--audit-network": return try await enter(rest.first == "--" ? Array(rest.dropFirst()) : rest, network: .audit)
        case let name?:
            guard let command = Self.commands[name] else {
                throw UsageError.unknown(arguments)
            }
            return try await command(self, rest)
        }
    }

    static let commands: [String: @Sendable (Commands, [String]) async throws -> Int32] = [
        "setup": { commands, _ in try commands.setup(existing: commands.store.clam(for: commands.folder)) == nil ? 1 : 0 },
        "edit": { commands, _ in try commands.editSettings() },
        "env": { commands, _ in try commands.editSecrets() },
        "audit": { commands, arguments in try commands.audit(arguments) },
        "show": { commands, _ in try commands.show() },
        "check": { commands, _ in try await commands.check() },
        "log": { commands, _ in try commands.log() },
        "profiles": { commands, _ in try commands.profiles() },
        "ls": { commands, _ in try commands.list() },
        "rm": { commands, _ in try commands.remove() },
        "update": { commands, arguments in try await commands.update(arguments) },
        "version": { commands, _ in commands.terminal.done("clam \(clamVersion)") },
        "help": { commands, _ in commands.terminal.done(help) },
        ProxyLaunch.subcommand: { _, arguments in
            try await ProxyServer.run(ProxyLaunch(arguments: arguments))
            return 0
        },
    ]

    // MARK: Every day

    /// Enters the clam of this folder, setting one up first when there is none.
    func enter(_ command: [String], network: ProxyMode) async throws -> Int32 {
        guard let clam = try store.clam(for: folder) ?? setup(existing: nil) else {
            return 1
        }
        let shell = ["/bin/zsh", "-i"]
        return try await session(for: clam).run(command.isEmpty ? shell : command, network: network)
    }

    func editSettings() throws -> Int32 {
        let clam = try currentClam()
        try terminal.openEditor(clam.configFile)
        let policy = try policy(for: clam, config: ClamConfig.read(from: clam.configFile))
        return terminal.done("Saved. \(policy.domains.count) hosts allowed, \(policy.ports.count) local ports.")
    }

    func editSecrets() throws -> Int32 {
        try terminal.openEditor(currentClam().envFile)
        return 0
    }

    // MARK: Looking inside

    func show() throws -> Int32 {
        let clam = try currentClam()
        let config = try ClamConfig.read(from: clam.configFile)
        let policy = try policy(for: clam, config: config)
        terminal.say("clam \(clam.name) for \(HomePath.abbreviate(clam.folder, home: userHome))")
        terminal.say("profiles: base \(config.profiles.joined(separator: " "))")
        terminal.say("allowed hosts: \(policy.domains.isEmpty ? "none" : policy.domains.joined(separator: " "))")
        terminal.say("local ports: \(policy.ports.isEmpty ? "none" : policy.ports.map(String.init).joined(separator: " "))")
        terminal.say("tools:")
        for (name, path) in config.tools.sorted(by: { $0.key < $1.key }) {
            terminal.say("  \(name)  \(path)")
        }
        terminal.say("PATH: \(policy.pathVariable)")
        terminal.say("\nrules (the proxy's port is picked when the clam starts; 0 stands in for it):\n")
        return terminal.done(try SeatbeltRules.forClam(policy, proxyPort: 0, base: baseRules).text)
    }

    func check() async throws -> Int32 {
        let clam = try currentClam()
        let results = try await WallCheck.run(in: session(for: clam), settings: clam.configFile)
        for result in results {
            terminal.say("  \(result.passed ? "ok  " : "FAIL") \(result.name)")
        }
        let failed = results.filter { !$0.passed }.count
        terminal.say("\(results.count - failed) passed, \(failed) failed")
        return failed == 0 ? 0 : 1
    }

    func log() throws -> Int32 {
        for entry in try ProxyLog(at: currentClam().proxyLog).entries() {
            let verdict = entry.allowed ? "allowed" : "denied "
            terminal.say("\(entry.time.formatted(date: .numeric, time: .standard))  \(verdict)  \(entry.host):\(entry.port)  \(entry.reason)")
        }
        return 0
    }

    func profiles() throws -> Int32 {
        for (name, profile) in try catalog.all().sorted(by: { $0.key < $1.key }) {
            terminal.say("\(name)  \(profile.description)")
            let fields = [
                ("domains", profile.domains), ("read", profile.read), ("write", profile.write), ("path", profile.path),
                ("ports", profile.ports.map(String.init)), ("services", profile.services), ("rules", profile.rules),
            ]
            for (field, values) in fields where !values.isEmpty {
                terminal.say("    \(field): \(values.joined(separator: " "))")
            }
        }
        return 0
    }

    // MARK: Housekeeping

    func list() throws -> Int32 {
        for clam in try store.all() {
            terminal.say("\(HomePath.abbreviate(clam.folder, home: userHome))  (\(clam.name))")
        }
        return 0
    }

    func remove() throws -> Int32 {
        let clam = try currentClam()
        let place = HomePath.abbreviate(clam.folder, home: userHome)
        guard terminal.ask("Remove the clam for \(place), with its settings and private home? [y/N] ")?.lowercased() == "y" else {
            return terminal.done("Nothing was removed.")
        }
        try store.remove(clam)
        return terminal.done("Removed the clam for \(place).")
    }

    // MARK: Wiring

    func currentClam() throws -> Clam {
        guard let clam = try store.clam(for: folder) else {
            throw UsageError.noClam(folder)
        }
        return clam
    }

    /// Refuses a folder no clam may open. When it belongs to a clam made before clam refused it, says how to remove that clam.
    func refuseUnsafe(_ folder: URL, existing: Clam?) throws {
        do {
            try ClamPolicy.refuseUnsafe(folder, userHome: userHome, clamRoot: clamRoot)
        } catch let error as PolicyError {
            guard let existing else {
                throw error
            }
            throw UsageError.unsafeClam(HomePath.abbreviate(existing.folder, home: userHome), error)
        }
    }

    /// Works out the tools' read paths each time, so the rules stay right after upgrades.
    func policy(for clam: Clam, config: ClamConfig) throws -> ClamPolicy {
        try refuseUnsafe(clam.folder, existing: clam)
        let tools = config.toolPaths(home: userHome)
        return try ClamPolicy.resolve(
            config: config,
            profiles: catalog.named(config.profiles),
            toolPaths: tools.values.sorted { $0.path() < $1.path() }.flatMap(ToolFiles.readPaths),
            hookFolders: try ([config.folder] + config.folders.write).compactMap { try GitHooks.folder(of: HomePath.expand($0, home: userHome)) },
            home: clam.home,
            bin: clam.bin,
            userHome: userHome,
            clamRoot: clamRoot,
        )
    }

    /// Links the tools again first, so `bin` follows edits to the settings.
    func session(for clam: Clam) throws -> ClamSession {
        let config = try ClamConfig.read(from: clam.configFile)
        try ToolLinks.sync(config.toolPaths(home: userHome), in: clam.bin)
        return try ClamSession(
            policy: policy(for: clam, config: config),
            secrets: clam.envFile,
            proxyLog: clam.proxyLog,
            audit: clam.auditFile,
            executable: executable,
            baseRules: baseRules,
        )
    }

    static let help = """
        clam                    set this folder up, or enter its clam
        clam -- <command>       run one command inside the clam

        clam setup              ask the setup questions again; keeps "folders"
        clam edit               open this clam's clam.json in your editor
        clam env                edit the secrets passed into this clam

        clam audit              help for the audit commands
        clam --audit-network    a shell with audit on, for this session only

        clam show               the final rules, allowed hosts, linked tools and PATH
        clam check              test the walls
        clam log                hosts this clam was allowed or denied
        clam profiles           every profile and what it adds

        clam ls                 every folder with a clam on this Mac
        clam rm                 remove this folder's clam
        clam update             switch to the newest version of clam
        clam version            the installed version
        """
}
