import Config
import Foundation
import Testing
@testable import Store

struct StoreTests {
    let state = FileManager.default.temporaryDirectory.appending(path: "clam-state-\(UUID())")
    let home = URL(filePath: "/Users/me")

    func config(_ folder: String) -> ClamConfig {
        ClamConfig(
            folder: folder, profiles: [], folders: .init(write: [], read: []), tools: [:],
            network: .init(domains: [], ports: []), mainRepository: nil, worktree: nil, branch: nil,
        )
    }

    @Test func findsTheClamOfAFolderOrOneAbove() throws {
        let store = ClamStore(state: state, userHome: home)
        let clam = try store.create(for: URL(filePath: "/Users/me/code/a"), config: config("~/code/a"))
        #expect(clam.name.hasPrefix("a-"))
        #expect(try store.clam(for: URL(filePath: "/Users/me/code/a/src/deep"))?.name == clam.name)
        #expect(try store.clam(for: URL(filePath: "/Users/me/code/b")) == nil)
        #expect(FileManager.default.fileExists(atPath: clam.home.path()))
        let permissions = try FileManager.default.attributesOfItem(atPath: clam.envFile.path())[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }

    @Test func refusesASecondClamAndRemoves() throws {
        let store = ClamStore(state: state, userHome: home)
        let clam = try store.create(for: URL(filePath: "/Users/me/code/a"), config: config("~/code/a"))
        #expect(throws: StoreError.self) {
            try store.create(for: URL(filePath: "/Users/me/code/a/"), config: config("~/code/a"))
        }
        try store.remove(clam)
        #expect(try store.all().isEmpty)
    }
}
