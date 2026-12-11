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
