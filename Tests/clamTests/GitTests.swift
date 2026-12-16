import Config
import Foundation
import Testing
@testable import Git

struct GitTests {
    let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "clam-git-\(UUID())")
    var project: URL { base.appending(path: "wt") }

    init() throws {
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    }

    @Test func findsTheMainRepoWorktreeAndBranch() throws {
        let gitDir = base.appending(path: "main/.git/worktrees/wt")
        try FileManager.default.createDirectory(at: gitDir, withIntermediateDirectories: true)
        try "ref: refs/heads/feature/x\n".write(to: gitDir.appending(path: "HEAD"), atomically: true, encoding: .utf8)
        try "gitdir: ../main/.git/worktrees/wt\n".write(to: project.appending(path: ".git"), atomically: true, encoding: .utf8)
        let worktree = try GitWorktree.find(in: project)
        #expect(worktree?.mainRepository.path() == base.appending(path: "main/").path())
        #expect(worktree?.name == "wt")
        #expect(worktree?.branch == "feature/x")
    }

    @Test func hasNoBranchWhenHeadIsDetached() throws {
        let gitDir = base.appending(path: "main/.git/worktrees/wt")
        try FileManager.default.createDirectory(at: gitDir, withIntermediateDirectories: true)
        try "0123456789abcdef0123456789abcdef01234567\n".write(to: gitDir.appending(path: "HEAD"), atomically: true, encoding: .utf8)
        try "gitdir: \(gitDir.path())\n".write(to: project.appending(path: ".git"), atomically: true, encoding: .utf8)
        #expect(try GitWorktree.find(in: project)?.branch == nil)
    }

    @Test func ignoresReposAndSubmodules() throws {
        #expect(try GitWorktree.find(in: project) == nil)
        try "gitdir: ../.git/modules/wt\n".write(to: project.appending(path: ".git"), atomically: true, encoding: .utf8)
        #expect(try GitWorktree.find(in: project) == nil)
    }

    @Test func findsTheHooksFolderGitUses() throws {
        try git("init", "-q")
        #expect(try real(GitHooks.folder(of: project)) == real(project.appending(path: ".git/hooks")))
        try git("config", "core.hooksPath", "githooks")
        try FileManager.default.createDirectory(at: project.appending(path: "githooks"), withIntermediateDirectories: true)
        #expect(try real(GitHooks.folder(of: project)) == real(project.appending(path: "githooks")))
    }

    @Test func protectsAllOfHuskyNotOnlyItsLaunchers() throws {
        try git("init", "-q")
        try git("config", "core.hooksPath", ".husky/_")
        try FileManager.default.createDirectory(at: project.appending(path: ".husky/_"), withIntermediateDirectories: true)
        #expect(try real(GitHooks.folder(of: project)) == real(project.appending(path: ".husky")))
    }

    @Test func hasNoHooksOutsideARepo() throws {
        #expect(try GitHooks.folder(of: project) == nil)
    }

    func real(_ url: URL?) -> String? {
        url.map { HomePath.normalized($0.resolvingSymlinksInPath()) }
    }

    func git(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = ["-C", project.path()] + arguments
        process.environment = ["PATH": "/usr/bin:/bin"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}

/// `GitIdentity` reads `git config --global`, so each test points `GIT_CONFIG_GLOBAL` at a file of its own.
/// The variable is process-wide, which is why the suite runs one test at a time.
@Suite(.serialized)
struct GitIdentityTests {
    let base = FileManager.default.temporaryDirectory.appending(path: "clam-identity-\(UUID())")
    var home: URL { base.appending(path: "home") }
    var clamConfig: URL { home.appending(path: ".gitconfig") }

    init() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    @Test func keepsTheOtherSettings() throws {
        try "[credential]\n\thelper = !gh auth git-credential\n".write(to: clamConfig, atomically: true, encoding: .utf8)
        try withGlobal("[user]\n\tname = Ana\n\temail = ana@example.com\n") { try GitIdentity.copy(into: home) }
        #expect(try get("user.name") == "Ana")
        #expect(try get("user.email") == "ana@example.com")
        #expect(try get("credential.helper") == "!gh auth git-credential")
    }

    @Test func keepsANameWithCommentCharacters() throws {
        try withGlobal("[user]\n\tname = \"A # B; C\"\n") { try GitIdentity.copy(into: home) }
        #expect(try get("user.name") == "A # B; C")
    }

    @Test func writesNothingWithoutAGlobalIdentity() throws {
        try withGlobal("") { try GitIdentity.copy(into: home) }
        #expect(!FileManager.default.fileExists(atPath: clamConfig.path(percentEncoded: false)))
    }

    func withGlobal(_ contents: String, _ body: () throws -> Void) throws {
        let global = base.appending(path: "global")
        try contents.write(to: global, atomically: true, encoding: .utf8)
        let saved = ProcessInfo.processInfo.environment["GIT_CONFIG_GLOBAL"]
        unsafe setenv("GIT_CONFIG_GLOBAL", global.path(percentEncoded: false), 1)
        defer {
            if let saved {
                unsafe setenv("GIT_CONFIG_GLOBAL", saved, 1)
            } else {
                unsafe unsetenv("GIT_CONFIG_GLOBAL")
            }
        }
        try body()
    }

    func get(_ key: String) throws -> String {
        let git = Process()
        git.executableURL = URL(filePath: "/usr/bin/git")
        git.arguments = ["config", "--file", clamConfig.path(percentEncoded: false), "--get", key]
        let output = Pipe()
        git.standardOutput = output
        try git.run()
        let data = try #require(try output.fileHandleForReading.readToEnd())
        git.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
}
