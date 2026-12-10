import Config
import Foundation
import Store
import Testing
import Tools
@testable import Setup

struct SetupTests {
    @Test func plansWithoutWritingAndKeepsFolders() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "clam-setup-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let current = ClamConfig(
            folder: folder.path(), profiles: ["npm"], folders: .init(write: ["~/shared"], read: []), tools: [:],
            network: .init(domains: ["api.openai.com"], ports: [5432]), mainRepository: nil,
        )
        let plan = try SetupPlan.make(
            folder: folder, toolNames: ["git", "no-such-tool"], profileNames: ["github"], keeping: current,
            finder: ToolFinder(searchPath: []), userHome: URL(filePath: "/Users/nobody"),
        )
        #expect(plan.tools.map(\.location) == [.builtIn, .notFound])
        #expect(plan.config.tools.isEmpty)
        #expect(plan.config.profiles == ["github"])
        #expect(plan.config.folders == current.folders)
        #expect(plan.config.network == current.network)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()).isEmpty)
    }

    @Test func addsTheHomebrewProfileForHomebrewTools() throws {
        guard FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/rg") else {
            return
        }
        let plan = try SetupPlan.make(
            folder: URL(filePath: "/tmp"), toolNames: ["rg"], profileNames: [], keeping: nil,
            finder: ToolFinder(searchPath: [URL(filePath: "/opt/homebrew/bin")]), userHome: URL(filePath: "/Users/nobody"),
        )
        #expect(plan.config.profiles == ["homebrew"])
        #expect(plan.config.tools == ["rg": "/opt/homebrew/bin/rg"])
    }
}
