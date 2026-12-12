import Config
import Foundation
import Policy
import Testing
import Tools
@testable import Seatbelt

struct SeatbeltTests {
    @Test func escapesPathsInRegexes() throws {
        let rules = try SeatbeltRules.gitDenies(below: URL(filePath: "/work/a+b (1)"))
        #expect(rules[0].contains(#"^\/work\/a\+b \(1\)/(.*/)?\.git/"#))
    }

    @Test func followsLinksAboveAPathThatDoesNotExistYet() {
        #expect(SeatbeltRules.realPath(URL(filePath: "/tmp/clam-\(UUID())/a.lock")).hasPrefix("/private/tmp/clam-"))
    }

    @Test func refusesQuotesInPaths() {
        #expect(throws: SeatbeltError.self) { try SeatbeltRules.string(URL(filePath: "/work/a\"b")) }
    }

    @Test func opensOnlyTheSessionsOwnTerminal() throws {
        let policy = try ClamPolicy.resolve(
            config: ClamConfig(
                folder: "/work/a", profiles: [], folders: .init(write: [], read: []), tools: [:],
                network: .init(domains: [], ports: []), mainRepository: nil, worktree: nil, branch: nil,
            ),
            profiles: [], toolPaths: [], hookFolders: [], home: URL(filePath: "/c/a/home"), bin: URL(filePath: "/c/a/bin"),
            userHome: URL(filePath: "/Users/me"), clamRoot: URL(filePath: "/c"),
        )
        let shared = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/clam/share/base.sb")
        let own = try SeatbeltRules.forClam(policy, proxyPort: 9, base: shared, terminal: "/dev/ttys007").text
        #expect(own.contains(#"(allow file-read* file-write* file-ioctl (literal "/dev/ttys007"))"#))
        #expect(!own.contains("ttys[0-9]"))
        let none = try SeatbeltRules.forClam(policy, proxyPort: 9, base: shared, terminal: nil).text
        #expect(!none.contains("/dev/ttys"))
    }

    /// Runs real programs under the rules: the walls a clam relies on.
    @Test func enforcesTheWalls() async throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "clam-walls-\(UUID())")
        let project = base.appending(path: "project")
        let clamRoot = base.appending(path: "clam")
        let home = clamRoot.appending(path: "p/home")
        let bin = clamRoot.appending(path: "p/bin")
        let installed = base.appending(path: "versions/1.0")
        let program = installed.appending(path: "tool")
        let link = base.appending(path: "local-bin/tool")
        for folder in [project.appending(path: ".git/hooks"), home, bin, installed, link.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("{}".utf8).write(to: clamRoot.appending(path: "p/clam.json"))
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path())
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: program)
        try ToolLinks.sync(["tool": link], in: bin)
        let policy = try ClamPolicy.resolve(
            config: ClamConfig(
                folder: project.path(), profiles: [], folders: .init(write: [], read: []), tools: [:],
                network: .init(domains: [], ports: []), mainRepository: nil, worktree: nil, branch: nil,
            ),
            profiles: [], toolPaths: [link, installed], hookFolders: [], home: home, bin: bin, userHome: URL(filePath: "/Users/nobody"), clamRoot: clamRoot,
        )
        let shared = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/clam/share/base.sb")
        let rules = try SeatbeltRules.forClam(policy, proxyPort: 9, base: shared, terminal: nil)
        func run(_ command: String...) async throws -> Int32 {
            try await Sandbox.run(command, rules: rules, environment: ["PATH": "/usr/bin:/bin"], output: .discarded)
        }
        #expect(try await run("/usr/bin/touch", project.appending(path: "ok").path()) == 0)
        #expect(try await run("/usr/bin/touch", home.appending(path: "ok").path()) == 0)
        #expect(try await run("/usr/bin/touch", project.appending(path: ".git/hooks/pre-commit").path()) != 0)
        #expect(try await run("/bin/mv", project.appending(path: ".git").path(), project.appending(path: "g").path()) != 0)
        #expect(try await run("/bin/cat", clamRoot.appending(path: "p/clam.json").path()) != 0)
        #expect(try await run("/usr/bin/touch", base.appending(path: "outside").path()) != 0)
        #expect(try await run(bin.appending(path: "tool").path(), "linked tools run") == 0)
        #expect(try await run("/bin/ls", link.deletingLastPathComponent().path()) != 0)
        if Self.commandLineToolsSelected {
            #expect(try await run("/usr/bin/git", "--version") == 0)
        }
    }

    /// Where xcode-select picks Xcode.app, base rules don't open the toolchain that /usr/bin/git runs.
    static let commandLineToolsSelected = URL(filePath: "/private/var/select/developer_dir")
        .resolvingSymlinksInPath().path(percentEncoded: false).hasPrefix("/Library/Developer/CommandLineTools")

    /// A worktree's clam commits to its own branch, and leaves the main checkout, other branches and hooks alone.
    @Test func keepsAWorktreeToItsOwnBranch() async throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "clam-worktree-\(UUID())")
        let main = base.appending(path: "main")
        let project = base.appending(path: "wt")
        let clamRoot = base.appending(path: "clam")
        let home = clamRoot.appending(path: "p/home")
        let bin = clamRoot.appending(path: "p/bin")
        for folder in [main, home, bin] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try git(in: main, "init", "-q", "-b", "main")
        try git(in: main, "commit", "-q", "--allow-empty", "-m", "first")
        try git(in: main, "worktree", "add", "-q", "-b", "feature", project.path())
        try git(in: project, "config", "core.hooksPath", ".husky/_")
        try FileManager.default.createDirectory(at: project.appending(path: ".husky/_"), withIntermediateDirectories: true)
        let policy = try ClamPolicy.resolve(
            config: ClamConfig(
                folder: project.path(), profiles: [], folders: .init(write: [], read: []), tools: [:],
                network: .init(domains: [], ports: []), mainRepository: main.path(), worktree: "wt", branch: "feature",
            ),
            profiles: [], toolPaths: [], hookFolders: [project.appending(path: ".husky")],
            home: home, bin: bin, userHome: URL(filePath: "/Users/nobody"), clamRoot: clamRoot,
        )
        let shared = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/clam/share/base.sb")
        let rules = try SeatbeltRules.forClam(policy, proxyPort: 9, base: shared, terminal: nil)
        let environment = Self.gitIdentity.merging(
            ["PATH": "/usr/bin:/bin", "HOME": home.path(), "TMPDIR": home.path(), "xcrun_db": home.appending(path: "xcrun_db").path()],
        ) { _, new in new }
        func run(_ command: String...) async throws -> Int32 {
            try await Sandbox.run(command, rules: rules, environment: environment, output: .discarded)
        }
        let mainGit = main.appending(path: ".git")
        // The sandbox opens the Command Line Tools only; /usr/bin/git runs Xcode's git where xcode-select picks Xcode.
        let toolsGit = "/Library/Developer/CommandLineTools/usr/bin/git"
        if FileManager.default.isExecutableFile(atPath: toolsGit) {
            #expect(try await run(toolsGit, "-C", project.path(), "commit", "-q", "--allow-empty", "-m", "in the clam") == 0)
        }
        #expect(try await run("/usr/bin/touch", mainGit.appending(path: "HEAD").path()) != 0)
        #expect(try await run("/usr/bin/touch", mainGit.appending(path: "index").path()) != 0)
        #expect(try await run("/usr/bin/touch", mainGit.appending(path: "refs/heads/main").path()) != 0)
        #expect(try await run("/usr/bin/touch", mainGit.appending(path: "packed-refs").path()) != 0)
        #expect(try await run("/usr/bin/touch", project.appending(path: ".husky/pre-commit").path()) != 0)
        #expect(try await run("/bin/mv", project.appending(path: ".husky").path(), project.appending(path: "h").path()) != 0)
        #expect(try await run("/usr/bin/touch", project.appending(path: "ok").path()) == 0)
    }

    static let gitIdentity = [
        "GIT_AUTHOR_NAME": "a", "GIT_AUTHOR_EMAIL": "a@b", "GIT_COMMITTER_NAME": "a", "GIT_COMMITTER_EMAIL": "a@b",
    ]

    func git(in folder: URL, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = ["-C", folder.path()] + arguments
        process.environment = Self.gitIdentity.merging(["PATH": "/usr/bin:/bin"]) { _, new in new }
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
