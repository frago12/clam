import Config
import Foundation
import Profiles
import Testing
@testable import Policy

struct PolicyTests {
    let home = URL(filePath: "/Users/me")
    let root = URL(filePath: "/Users/me/.clam")

    func resolve(
        write: [String] = [],
        read: [String] = [],
        profiles: [Profile] = [],
        ports: [Int] = [],
        worktree: String? = "a",
        branch: String? = "feature/a",
    ) throws -> ClamPolicy {
        try ClamPolicy.resolve(
            config: ClamConfig(
                folder: "~/code/a", profiles: [], folders: .init(write: write, read: read), tools: [:],
                network: .init(domains: ["b.com", "a.com"], ports: ports), mainRepository: "~/code/main",
                worktree: worktree, branch: branch,
            ),
            profiles: profiles,
            toolPaths: [URL(filePath: "/opt/homebrew/Cellar/node/26")],
            hookFolders: [],
            home: root.appending(path: "a-1/home"),
            bin: root.appending(path: "a-1/bin"),
            userHome: home,
            clamRoot: root,
        )
    }

    @Test func mergesSettingsProfilesAndTools() throws {
        let policy = try resolve(
            write: ["~/shared"],
            profiles: [Profile(description: "", read: ["/opt/homebrew/lib"], path: ["/opt/homebrew/bin"], domains: ["a.com", "c.com"], ports: [3000])],
        )
        let mainGit = "/Users/me/code/main/.git/"
        #expect(policy.writable.map { $0.path() } == ["/Users/me/code/a"] + [
            "objects", "logs", "refs/remotes", "refs/tags", "refs/stash", "refs/stash.lock", "packed-refs.lock", "worktrees/a",
            "refs/heads/feature/a", "refs/heads/feature/a.lock",
        ].map { mainGit + $0 } + ["/Users/me/shared", "/Users/me/.clam/a-1/home"])
        #expect(policy.readable.map { $0.path() } == [
            "/opt/homebrew/lib", "/Users/me/code/main/.git", "/opt/homebrew/Cellar/node/26", "/Users/me/.clam/a-1/bin",
        ])
        #expect(policy.domains == ["a.com", "b.com", "c.com"])
        #expect(policy.ports == [3000])
        #expect(policy.branchRef?.path() == mainGit + "refs/heads/feature/a")
        #expect(policy.searchPath.map { $0.path() }.prefix(2) == ["/Users/me/.clam/a-1/bin", "/opt/homebrew/bin"])
    }

    @Test(arguments: ["~", "/Users", "/", "~/.clam", "~/.clam/other"])
    func refusesFoldersThatReachTheSettings(folder: String) {
        #expect(throws: PolicyError.self) { try resolve(write: [folder]) }
        #expect(throws: PolicyError.self) { try resolve(read: [folder]) }
        #expect(throws: PolicyError.self) {
            try ClamPolicy.refuseUnsafe(HomePath.expand(folder, home: home), userHome: home, clamRoot: root)
        }
    }

    @Test func letsSetupOpenAProjectUnderHome() throws {
        try ClamPolicy.refuseUnsafe(home.appending(path: "code/a"), userHome: home, clamRoot: root)
    }

    @Test func refusesALinkToTheHomeFolder() throws {
        let scratch = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let realHome = scratch.appending(path: "home")
        let link = scratch.appending(path: "link")
        try FileManager.default.createDirectory(at: realHome, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realHome)
        defer { removeScratch(scratch) }
        #expect(throws: PolicyError.self) {
            try ClamPolicy.refuseUnsafe(link, home: HomePath.normalized(realHome), root: HomePath.normalized(realHome.appending(path: ".clam")))
        }
    }

    func removeScratch(_ scratch: URL) {
        do {
            try FileManager.default.removeItem(at: scratch)
        } catch {
            Issue.record(error)
        }
    }

    @Test func needsTheWorktreeOfAMainRepo() {
        #expect(throws: PolicyError.self) { try resolve(worktree: nil, branch: nil) }
    }

    @Test(arguments: ["../../packed-refs", "a//b", "", "a/./b"])
    func refusesBranchesThatLeaveRefsHeads(branch: String) {
        #expect(throws: PolicyError.self) { try resolve(branch: branch) }
    }

    @Test func opensNoBranchForADetachedHead() throws {
        #expect(try !resolve(branch: nil).writable.contains { $0.path().contains("refs/heads") })
        #expect(try resolve(branch: nil).branchRef == nil)
    }

    @Test func refusesBadPorts() {
        #expect(throws: PolicyError.self) { try resolve(ports: [70_000]) }
    }
}
