import Config
import Foundation
import Policy
import Profiles
import Seatbelt
import Session
import Testing
@testable import Check

struct CheckTests {
    let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "clam-check-\(UUID())")
    let share = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/clam/share")

    func policy(profiles: [Profile]) throws -> ClamPolicy {
        try ClamPolicy.resolve(
            config: ClamConfig(
                folder: base.appending(path: "project").path(), profiles: [], folders: .init(write: [], read: []), tools: [:],
                network: .init(domains: [], ports: []), mainRepository: nil, worktree: nil, branch: nil,
            ),
            profiles: profiles, toolPaths: [], hookFolders: [], home: base.appending(path: "clam/p/home"),
            bin: base.appending(path: "clam/p/bin"), userHome: URL(filePath: "/Users/nobody"), clamRoot: base.appending(path: "clam"),
        )
    }

    var terminals: Profile {
        get throws {
            try #require(try ProfileCatalog(shipped: share.appending(path: "profiles"), user: base).named(["terminals"]).first)
        }
    }

    @Test func skipsTheTerminalProbeWhenTheTerminalsProfileIsOn() throws {
        #expect(try WallCheck.terminalProbes(policy(profiles: [terminals]), own: nil).isEmpty)
    }

    /// Runs the probe under the real rules: base refuses another terminal, and the terminals profile opens it.
    @Test func refusesAnotherTerminalUnlessTheTerminalsProfileIsOn() async throws {
        let own = ClamSession.terminal
        // No terminal other than this one: nothing to probe.
        guard let probe = try WallCheck.terminalProbes(policy(profiles: []), own: own).first else {
            return
        }
        func run(_ profiles: [Profile]) async throws -> (status: Int32, output: String) {
            let rules = try SeatbeltRules.forClam(
                policy(profiles: profiles), proxyPort: 9, base: share.appending(path: "base.sb"), terminal: own,
            )
            let output = Pipe()
            let status = try await Sandbox.run(probe.command, rules: rules, environment: ["PATH": "/usr/bin:/bin"], output: .captured(output))
            return (status, String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self))
        }
        let closed = try await run([])
        #expect(probe.expect.isMet(status: closed.status, output: closed.output))
        let opened = try await run([terminals])
        #expect(!opened.output.contains("Operation not permitted"))
    }
}
