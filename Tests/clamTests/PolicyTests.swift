import Config
import Foundation
import Profiles
import Testing
@testable import Policy

struct PolicyTests {
    let home = URL(filePath: "/Users/me")
    let root = URL(filePath: "/Users/me/.clam")

    func resolve(write: [String] = [], read: [String] = [], profiles: [Profile] = [], ports: [Int] = []) throws -> ClamPolicy {
        try ClamPolicy.resolve(
            config: ClamConfig(
                folder: "~/code/a", profiles: [], folders: .init(write: write, read: read), tools: [:],
                network: .init(domains: ["b.com", "a.com"], ports: ports), mainRepository: "~/code/main",
            ),
            profiles: profiles,
            toolPaths: [URL(filePath: "/opt/homebrew/Cellar/node/26")],
            home: root.appending(path: "state/a-1/home"),
            bin: root.appending(path: "state/a-1/bin"),
            userHome: home,
            clamRoot: root,
        )
    }

    @Test func mergesSettingsProfilesAndTools() throws {
        let policy = try resolve(
            write: ["~/shared"],
            profiles: [Profile(description: "", read: ["/opt/homebrew/lib"], path: ["/opt/homebrew/bin"], domains: ["a.com", "c.com"], ports: [3000])],
        )
        #expect(policy.writable.map { $0.path() } == [
            "/Users/me/code/a", "/Users/me/code/main/.git", "/Users/me/shared", "/Users/me/.clam/state/a-1/home",
        ])
        #expect(policy.readable.map { $0.path() } == [
            "/opt/homebrew/lib", "/opt/homebrew/Cellar/node/26", "/Users/me/.clam/state/a-1/bin",
        ])
        #expect(policy.domains == ["a.com", "b.com", "c.com"])
        #expect(policy.ports == [3000])
        #expect(policy.searchPath.map { $0.path() }.prefix(2) == ["/Users/me/.clam/state/a-1/bin", "/opt/homebrew/bin"])
    }

    @Test(arguments: ["~", "/Users", "/", "~/.clam", "~/.clam/state/other"])
    func refusesFoldersThatReachTheSettings(folder: String) {
        #expect(throws: PolicyError.self) { try resolve(write: [folder]) }
        #expect(throws: PolicyError.self) { try resolve(read: [folder]) }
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

    @Test func refusesBadPorts() {
        #expect(throws: PolicyError.self) { try resolve(ports: [70_000]) }
    }
}
