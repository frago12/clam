import Foundation
import Testing
import Git

struct GitTests {
    let project = FileManager.default.temporaryDirectory.appending(path: "clam-git-\(UUID())/wt")

    init() throws {
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    }

    @Test func findsTheMainRepoOfAWorktree() throws {
        try "gitdir: /work/main/.git/worktrees/wt\n".write(to: project.appending(path: ".git"), atomically: true, encoding: .utf8)
        #expect(try GitWorktree.mainRepository(of: project)?.path() == "/work/main/")
    }

    @Test func ignoresReposAndSubmodules() throws {
        #expect(try GitWorktree.mainRepository(of: project) == nil)
        try "gitdir: ../.git/modules/wt\n".write(to: project.appending(path: ".git"), atomically: true, encoding: .utf8)
        #expect(try GitWorktree.mainRepository(of: project) == nil)
    }
}
