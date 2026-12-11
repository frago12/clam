import Foundation
import Testing
@testable import Config

struct ConfigTests {
    @Test func readsCommentsAndTrailingCommas() throws {
        let text = """
            {
              // the folder
              "folder": "~/code/a", // trailing comment
              "profiles": ["github",],
              "folders": { "write": [], "read": ["http://not-a-comment"], },
              "tools": {},
              "network": { "domains": ["a.com"], "ports": [5432,], },
            }
            """
        let config = try JSONC.decode(ClamConfig.self, from: Data(text.utf8))
        #expect(config.folder == "~/code/a")
        #expect(config.profiles == ["github"])
        #expect(config.folders.read == ["http://not-a-comment"])
        #expect(config.network.ports == [5432])
        #expect(config.mainRepository == nil)
    }

    @Test func writesAndReadsBack() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "clam-\(UUID()).json")
        let config = ClamConfig(
            folder: "~/code/a",
            profiles: ["npm"],
            folders: .init(write: ["~/shared"], read: []),
            tools: ["node": "/opt/homebrew/bin/node"],
            network: .init(domains: [], ports: [3000]),
            mainRepository: "~/code/main",
            worktree: "a",
            branch: "feature/a",
        )
        try config.write(to: file)
        #expect(try ClamConfig.read(from: file) == config)
    }

    @Test func expandsAndAbbreviatesHome() {
        let home = URL(filePath: "/Users/me")
        #expect(HomePath.expand("~/code/a", home: home).path() == "/Users/me/code/a")
        #expect(HomePath.expand("/opt/x", home: home).path() == "/opt/x")
        #expect(HomePath.abbreviate(URL(filePath: "/Users/me/code/a/"), home: home) == "~/code/a")
        #expect(HomePath.abbreviate(URL(filePath: "/Users/meow"), home: home) == "/Users/meow")
    }
}
