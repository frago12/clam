import Config
import Foundation
import Policy
import Testing
@testable import Seatbelt

struct SeatbeltTests {
    @Test func escapesPathsInRegexes() throws {
        let rules = try SeatbeltRules.gitDenies(below: URL(filePath: "/work/a+b (1)"))
        #expect(rules[0].contains(#"^/work/a\+b \(1\)/(.*/)?\.git/"#))
    }

    @Test func refusesQuotesInPaths() {
        #expect(throws: SeatbeltError.self) { try SeatbeltRules.string(URL(filePath: "/work/a\"b")) }
    }

    /// Runs real programs under the rules: the walls a clam relies on.
    @Test func enforcesTheWalls() async throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "clam-walls-\(UUID())")
        let project = base.appending(path: "project")
        let clamRoot = base.appending(path: "clam")
        let home = clamRoot.appending(path: "state/p/home")
        let bin = clamRoot.appending(path: "state/p/bin")
        for folder in [project.appending(path: ".git/hooks"), home, bin] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("{}".utf8).write(to: clamRoot.appending(path: "state/p/clam.json"))
        let installed = base.appending(path: "versions/1.0")
        let link = base.appending(path: "local-bin/tool")
        for folder in [installed, link.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: installed.appending(path: "tool"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installed.appending(path: "tool").path())
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: installed.appending(path: "tool"))
        try FileManager.default.createSymbolicLink(at: bin.appending(path: "tool"), withDestinationURL: link)
        let policy = try ClamPolicy.resolve(
            config: ClamConfig(
                folder: project.path(), profiles: [], folders: .init(write: [], read: []), tools: [:],
                network: .init(domains: [], ports: []), mainRepository: nil,
            ),
            profiles: [], toolPaths: [link, installed], home: home, bin: bin, userHome: URL(filePath: "/Users/nobody"), clamRoot: clamRoot,
        )
        let shared = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/clam/share/base.sb")
        let rules = try SeatbeltRules.forClam(policy, proxyPort: 9, base: shared)
        func run(_ command: String...) async throws -> Int32 {
            try await Sandbox.run(command, rules: rules, environment: ["PATH": "/usr/bin:/bin"], output: .discarded)
        }
        #expect(try await run("/usr/bin/touch", project.appending(path: "ok").path()) == 0)
        #expect(try await run("/usr/bin/touch", home.appending(path: "ok").path()) == 0)
        #expect(try await run("/usr/bin/touch", project.appending(path: ".git/hooks/pre-commit").path()) != 0)
        #expect(try await run("/bin/mv", project.appending(path: ".git").path(), project.appending(path: "g").path()) != 0)
        #expect(try await run("/bin/cat", clamRoot.appending(path: "state/p/clam.json").path()) != 0)
        #expect(try await run("/usr/bin/touch", base.appending(path: "outside").path()) != 0)
        #expect(try await run(bin.appending(path: "tool").path(), "linked tools run") == 0)
        #expect(try await run("/bin/ls", link.deletingLastPathComponent().path()) != 0)
    }
}
