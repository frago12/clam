import Foundation
import Update

/// The newest GitHub release, signed in CI by `.github/workflows/release.yml` with the key the root key vouches for.
let releaseServer = URL(string: "https://github.com/frago12/clam/releases/latest/download/")
/// Kept offline. `.github/root-key.swift` signs `release-key` with it.
let releaseRootKey = Data(base64Encoded: "OTGg4swQkrHH3/PUkfk5B0pOIo1yT+Ao2fnvr6Tf/EM=")

enum UpdateCommandError: Error, CustomStringConvertible {
    case noReleaseServer
    case checkFailed(Version)

    var description: String {
        switch self {
        case .noReleaseServer: "this build of clam has no valid release server or root key"
        case .checkFailed(let version): "clam \(version) failed `clam check`, so you stay on the version you have"
        }
    }
}

extension Commands {
    func update(_ arguments: [String]) async throws -> Int32 {
        guard let releaseServer, let releaseRootKey else {
            throw UpdateCommandError.noReleaseServer
        }
        let updater = try Updater(
            versions: clamRoot.appending(path: "versions"),
            current: clamRoot.appending(path: "current"),
            previous: clamRoot.appending(path: "previous"),
            keyGeneration: clamRoot.appending(path: "release-key-generation"),
            server: releaseServer,
            rootKey: releaseRootKey,
        )
        switch arguments.first {
        case "--check":
            let installed = try updater.installed()
            let newest = try await updater.newest()
            return terminal.done(installed < newest ? "clam \(newest) is available; you have \(installed)" : "clam \(installed) is the newest")
        case "--rollback":
            return terminal.done("Now on \(try updater.rollback()).")
        default:
            let installed = try updater.installed()
            let staged = try await updater.stage()
            terminal.say("clam \(installed) -> \(staged.version)\n  signature ok")
            guard try runCheck(with: staged.folder.appending(path: "clam")) else {
                throw UpdateCommandError.checkFailed(staged.version)
            }
            try updater.activate(staged)
            return terminal.done("Now on \(staged.version). Clams that are running keep \(installed) until they exit.")
        }
    }

    /// The new version's `clam check` in this folder's clam, or `clam version` when the folder has none.
    func runCheck(with program: URL) throws -> Bool {
        let process = Process()
        process.executableURL = program
        process.arguments = try store.clam(for: folder) == nil ? ["version"] : ["check"]
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
