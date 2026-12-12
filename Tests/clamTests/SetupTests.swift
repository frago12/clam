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
            network: .init(domains: ["api.openai.com"], ports: [5432]), mainRepository: nil, worktree: nil, branch: nil,
        )
        let plan = try SetupPlan.make(
            folder: folder, toolNames: ["git", "no-such-tool"], profileNames: ["github"], offered: ["github", "npm"], keeping: current,
            finder: ToolFinder(searchPath: []), userHome: URL(filePath: "/Users/nobody"),
        )
        #expect(plan.tools.map(\.location) == [.builtIn, .notFound])
        #expect(plan.config.tools.isEmpty)
        #expect(plan.config.profiles == ["github"])
        #expect(plan.config.folders == current.folders)
        #expect(plan.config.network == current.network)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()).isEmpty)
    }

    @Test func keepsTheProfilesItDidNotOffer() throws {
        let current = ClamConfig(
            folder: "/tmp", profiles: ["npm", "dev-server", "github"], folders: .init(write: [], read: []), tools: [:],
            network: .init(domains: [], ports: []), mainRepository: nil, worktree: nil, branch: nil,
        )
        let plan = try SetupPlan.make(
            folder: URL(filePath: "/tmp"), toolNames: [], profileNames: ["github"], offered: ["github", "npm"],
            keeping: current, finder: ToolFinder(searchPath: []), userHome: URL(filePath: "/Users/nobody"),
        )
        #expect(plan.config.profiles == ["github", "dev-server"])
    }

    @Test func picksOnlyTheChosenProfilesTheFirstTime() throws {
        let plan = try SetupPlan.make(
            folder: URL(filePath: "/tmp"), toolNames: [], profileNames: ["npm"], offered: ["github", "npm"],
            keeping: nil, finder: ToolFinder(searchPath: []), userHome: URL(filePath: "/Users/nobody"),
        )
        #expect(plan.config.profiles == ["npm"])
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/rg")))
    func addsTheHomebrewProfileForHomebrewTools() throws {
        let plan = try SetupPlan.make(
            folder: URL(filePath: "/tmp"), toolNames: ["rg"], profileNames: [], offered: [], keeping: nil,
            finder: ToolFinder(searchPath: [URL(filePath: "/opt/homebrew/bin")]), userHome: URL(filePath: "/Users/nobody"),
        )
        #expect(plan.config.profiles == ["homebrew"])
        #expect(plan.config.tools == ["rg": "/opt/homebrew/bin/rg"])
    }
}
