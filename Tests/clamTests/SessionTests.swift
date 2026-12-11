import Config
import Foundation
import Policy
import Testing
@testable import Session

struct SessionTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "clam-session-\(UUID())")

    func session() throws -> ClamSession {
        let policy = try ClamPolicy.resolve(
            config: ClamConfig(
                folder: "/work/a", profiles: [], folders: .init(write: [], read: []), tools: [:],
                network: .init(domains: [], ports: []), mainRepository: nil, worktree: nil, branch: nil,
            ),
            profiles: [], toolPaths: [], hookFolders: [], home: URL(filePath: "/c/state/a/home"), bin: URL(filePath: "/c/state/a/bin"),
            userHome: URL(filePath: "/Users/me"), clamRoot: URL(filePath: "/c"),
        )
        return ClamSession(
            policy: policy, secrets: folder.appending(path: "env"), proxyLog: folder, audit: folder,
            executable: folder, baseRules: folder,
        )
    }

    @Test func readsSecrets() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# a comment\n\nGH_TOKEN=abc=def\n  CLAUDE_CODE_OAUTH_TOKEN=xyz  \n".write(
            to: folder.appending(path: "env"), atomically: true, encoding: .utf8)
        #expect(try session().readSecrets() == ["GH_TOKEN": "abc=def", "CLAUDE_CODE_OAUTH_TOKEN": "xyz"])
    }

    @Test func refusesLinesThatAreNotSecrets() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "export A=1\n".write(to: folder.appending(path: "env"), atomically: true, encoding: .utf8)
        #expect(throws: SessionError.self) { try session().readSecrets() }
    }

    @Test func buildsTheEnvironmentFromNothing() throws {
        let environment = try session().environment(network: .audit, proxyPort: 4242)
        #expect(environment["HOME"] == "/c/state/a/home")
        #expect(environment["TMPDIR"] == "/c/state/a/home/tmp")
        #expect(environment["HTTPS_PROXY"] == "http://127.0.0.1:4242")
        #expect(environment["CLAM"] == "a audit")
        #expect(environment["PATH"] == "/c/state/a/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        #expect(environment["SSH_AUTH_SOCK"] == nil)
        #expect(environment["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] == "1")
    }
}
