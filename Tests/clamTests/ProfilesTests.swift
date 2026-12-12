import Foundation
import Testing
@testable import Profiles

struct ProfilesTests {
    let shipped = FileManager.default.temporaryDirectory.appending(path: "clam-shipped-\(UUID())")
    let user = FileManager.default.temporaryDirectory.appending(path: "clam-user-\(UUID())")

    init() throws {
        try FileManager.default.createDirectory(at: shipped, withIntermediateDirectories: true)
        try #"{ "description": "shipped github", "domains": ["github.com"], }"#.write(
            to: shipped.appending(path: "github.json"), atomically: true, encoding: .utf8)
    }

    @Test func leftOutFieldsAreEmpty() throws {
        let profile = try #require(try ProfileCatalog(shipped: shipped, user: user).all()["github"])
        #expect(profile.domains == ["github.com"])
        #expect(profile.read.isEmpty && profile.ports.isEmpty && profile.rules.isEmpty)
    }

    @Test func ownProfilesReplaceShippedOnes() throws {
        let catalog = ProfileCatalog(shipped: shipped, user: user)
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        try #"{ "description": "mine", "domains": ["example.com"] }"#.write(
            to: user.appending(path: "github.json"), atomically: true, encoding: .utf8)
        #expect(try catalog.named(["github"]).first?.description == "mine")
    }

    @Test func savesANewNameOnce() throws {
        let catalog = ProfileCatalog(shipped: shipped, user: user)
        try catalog.save(Profile(description: "mine", domains: ["example.com"]), as: "work")
        #expect(try catalog.named(["work"]).first?.domains == ["example.com"])
        #expect(throws: ProfileError.self) { try catalog.save(Profile(description: "again"), as: "work") }
        #expect(try catalog.named(["work"]).first?.description == "mine")
    }

    @Test func wontReplaceAShippedProfile() {
        let catalog = ProfileCatalog(shipped: shipped, user: user)
        #expect(throws: ProfileError.self) { try catalog.save(Profile(description: "mine"), as: "github") }
        #expect(!FileManager.default.fileExists(atPath: user.appending(path: "github.json").path(percentEncoded: false)))
    }

    @Test func refusesUnknownAndBadNames() {
        let catalog = ProfileCatalog(shipped: shipped, user: user)
        #expect(throws: ProfileError.self) { try catalog.named(["nope"]) }
        #expect(throws: ProfileError.self) { try catalog.save(Profile(description: "x"), as: "../evil") }
    }
}
