import CryptoKit
import Foundation
import Testing
@testable import Update

struct UpdateTests {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "clam-update-\(UUID())")
    let key = Curve25519.Signing.PrivateKey()

    var server: URL { root.appending(path: "server") }
    var versions: URL { root.appending(path: "versions") }

    func updater() throws -> Updater {
        try Updater(
            versions: versions, current: root.appending(path: "current"), previous: root.appending(path: "previous"),
            server: server, publicKey: key.publicKey.rawRepresentation,
        )
    }

    func publish(_ name: String, _ data: Data, signedBy signer: Curve25519.Signing.PrivateKey? = nil) throws {
        try FileManager.default.createDirectory(at: server, withIntermediateDirectories: true)
        try data.write(to: server.appending(path: name))
        try (signer ?? key).signature(for: data).write(to: server.appending(path: "\(name).sig"))
    }

    func release(_ version: String) throws {
        let staging = root.appending(path: "build-\(version)")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try "clam \(version)".write(to: staging.appending(path: "clam"), atomically: true, encoding: .utf8)
        let archive = root.appending(path: "clam-\(version).tar.gz")
        #expect(try Updater.tar(["-czf", archive.path(), "-C", staging.path(), "."]).isEmpty)
        try publish("clam-\(version).tar.gz", Data(contentsOf: archive))
        try publish("latest", Data(version.utf8))
    }

    func install(_ version: String) throws {
        try FileManager.default.createDirectory(at: versions.appending(path: version), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: root.appending(path: "current").path(), withDestinationPath: "versions/\(version)")
    }

    @Test func comparesVersions() throws {
        #expect(try #require(Version("0.4.0")) < #require(Version("0.10.0")))
        #expect(Version("1.2") == nil)
    }

    @Test func stagesActivatesAndRollsBack() async throws {
        try install("0.4.0")
        try release("0.5.0")
        let updater = try updater()
        #expect(try await updater.newest().description == "0.5.0")
        let staged = try await updater.stage()
        #expect(try updater.installed().description == "0.4.0")
        try updater.activate(staged)
        #expect(try updater.installed().description == "0.5.0")
        #expect(try String(contentsOf: versions.appending(path: "0.5.0/clam"), encoding: .utf8) == "clam 0.5.0")
        #expect(try updater.rollback().description == "0.4.0")
    }

    @Test func refusesABadSignatureAndOlderVersions() async throws {
        try install("0.5.0")
        try publish("latest", Data("0.6.0".utf8), signedBy: Curve25519.Signing.PrivateKey())
        await #expect(throws: UpdateError.self) { try await updater().newest() }
        try publish("latest", Data("0.4.0".utf8))
        await #expect(throws: UpdateError.self) { try await updater().stage() }
    }

    @Test(arguments: ["symbolic link", "hard link", "dot dot"])
    func refusesLinksAndEscapingPaths(kind: String) throws {
        let staging = root.appending(path: "build")
        try FileManager.default.createDirectory(at: staging.appending(path: "sub"), withIntermediateDirectories: true)
        let program = staging.appending(path: "clam")
        try "clam".write(to: program, atomically: true, encoding: .utf8)
        var entries = ["."]
        switch kind {
        case "symbolic link":
            try FileManager.default.createSymbolicLink(at: staging.appending(path: "evil"), withDestinationURL: URL(filePath: "/etc"))
        case "hard link":
            try FileManager.default.linkItem(at: program, to: staging.appending(path: "hard"))
        default:
            entries = ["sub/../clam"]
        }
        let archive = root.appending(path: "bad.tar.gz")
        #expect(try Updater.tar(["-czf", archive.path(), "-C", staging.path()] + entries).isEmpty)
        let folder = root.appending(path: "unpacked")
        #expect(throws: UpdateError.self) { try Updater.unpack(archive, into: folder) }
        #expect(!FileManager.default.fileExists(atPath: folder.path()))
    }
}
