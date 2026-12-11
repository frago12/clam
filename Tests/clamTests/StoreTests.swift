import Config
import Foundation
import Testing
@testable import Store

struct StoreTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "clam-root-\(UUID())")
    let home = URL(filePath: "/Users/me")

    func config(_ folder: String) -> ClamConfig {
        ClamConfig(
            folder: folder, profiles: [], folders: .init(write: [], read: []), tools: [:],
            network: .init(domains: [], ports: []), mainRepository: nil, worktree: nil, branch: nil,
        )
    }

    @Test func findsTheClamOfAFolderOrOneAbove() throws {
        let store = ClamStore(root: root, userHome: home)
        let clam = try store.create(for: URL(filePath: "/Users/me/code/a"), config: config("~/code/a"))
        #expect(clam.name.hasPrefix("a-"))
        #expect(try store.clam(for: URL(filePath: "/Users/me/code/a/src/deep"))?.name == clam.name)
        #expect(try store.clam(for: URL(filePath: "/Users/me/code/b")) == nil)
        #expect(FileManager.default.fileExists(atPath: clam.home.path()))
        let permissions = try FileManager.default.attributesOfItem(atPath: clam.envFile.path())[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }

    @Test func refusesASecondClamAndRemoves() throws {
        let store = ClamStore(root: root, userHome: home)
        let clam = try store.create(for: URL(filePath: "/Users/me/code/a"), config: config("~/code/a"))
        #expect(throws: StoreError.self) {
            try store.create(for: URL(filePath: "/Users/me/code/a/"), config: config("~/code/a"))
        }
        try store.remove(clam)
        #expect(try store.all().isEmpty)
    }

    @Test func skipsClamsOwnFolders() throws {
        for folder in ["versions/0.6.0", "profiles"] {
            try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(atPath: root.appending(path: "current").path(), withDestinationPath: "versions/0.6.0")
        let store = ClamStore(root: root, userHome: home)
        let clam = try store.create(for: URL(filePath: "/Users/me/code/a"), config: config("~/code/a"))
        #expect(clam.directory.path() == root.appending(path: clam.name).path())
        #expect(try store.all().map(\.name) == [clam.name])
    }
}
