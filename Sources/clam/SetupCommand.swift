import Config
import Foundation
import Setup
import Store
import Tools

extension Commands {
    /// Asks the setup questions and writes nothing until you press `c`. Returns nil when you quit.
    func setup(existing: Clam?) throws -> Clam? {
        let place = HomePath.abbreviate(folder, home: userHome)
        let current = try existing.map { try ClamConfig.read(from: $0.configFile) }
        terminal.say(existing == nil ? "No clam here yet. Setting one up for \(place)\n" : "Setting up the clam for \(place) again\n")

        let toolNames = terminal.askWords("Tools to allow (names, separated by spaces): ")
        let (offered, profileNames) = try askForNetwork()

        let searchPath = (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")
            .split(separator: ":").map { URL(filePath: String($0)) }
        let plan = try SetupPlan.make(
            folder: existing?.folder ?? folder,
            toolNames: toolNames,
            profileNames: profileNames,
            offered: offered,
            keeping: current,
            finder: ToolFinder(searchPath: searchPath),
            userHome: userHome,
        )
        report(plan)

        while true {
            switch terminal.ask("[c] create and enter    [q] quit, nothing is written  ")?.lowercased() {
            case "c":
                let clam = try plan.apply(in: store, replacing: existing)
                terminal.say("Created the clam \(clam.name).")
                return clam
            case "q", nil:
                terminal.say("Nothing was written.")
                return nil
            default:
                continue
            }
        }
    }

    /// The profiles that open hosts, numbered. Returns every profile offered and the ones picked.
    func askForNetwork() throws -> (offered: [String], picked: [String]) {
        let choices = try catalog.all().filter { !$0.value.domains.isEmpty }.sorted { $0.key < $1.key }
        terminal.say("\nNetwork access:")
        for (number, (name, profile)) in choices.enumerated() {
            let shown = profile.domains.prefix(2).joined(separator: ", ")
            let more = profile.domains.count > 2 ? " and \(profile.domains.count - 2) more" : ""
            terminal.say("  \(number + 1)  \(name.padding(toLength: 8, withPad: " ", startingAt: 0)) \(shown)\(more)")
        }
        terminal.say("  n  none     no network")
        let picked = terminal.askWords("Pick any (for example: 1 2 3): ").compactMap { Int($0) }
            .filter { (1...choices.count).contains($0) }
            .map { choices[$0 - 1].key }
        return (choices.map(\.key), picked)
    }

    func report(_ plan: SetupPlan) {
        terminal.say("\nLooking for tools...")
        for (name, location) in plan.tools {
            let padded = name.padding(toLength: 8, withPad: " ", startingAt: 0)
            switch location {
            case .found(let program): terminal.say("  \(padded) \(program.path(percentEncoded: false))")
            case .builtIn: terminal.say("  \(padded) built in, nothing to add")
            case .notFound: terminal.say("  \(padded) not found: install it and run clam setup again")
            }
        }
        if let main = plan.config.mainRepository {
            let branch = plan.config.branch.map { "the branch \($0)" } ?? "no branch (HEAD is detached)"
            terminal.say("\nThis folder is a git worktree of \(main). In its .git the clam can write")
            terminal.say("  objects, tags, remote branches, the stash, this worktree's own state and \(branch).")
            terminal.say("  Other branches, other worktrees, hooks and config stay out of reach.")
        }
        terminal.say("""

            Profiles: base \(plan.config.profiles.joined(separator: " "))

            Nothing has been created yet. Creating the clam writes its settings under ~/.clam.
            To change it later: `clam edit` opens the file, `clam setup` asks again.
            To give the clam more folders: add them under "folders" with `clam edit`.

            """)
    }
}
