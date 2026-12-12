import CryptoKit
import Foundation
import Testing
@testable import Update

struct UpdateTests {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "clam-update-\(UUID())")
    let rootKey = Curve25519.Signing.PrivateKey()
    let key = Curve25519.Signing.PrivateKey()

    var server: URL { root.appending(path: "server") }
    var versions: URL { root.appending(path: "versions") }

    func updater() throws -> Updater {
        try Updater(
            versions: versions, current: root.appending(path: "current"),
            keyGeneration: root.appending(path: "release-key-generation"),
            server: server, rootKey: rootKey.publicKey.rawRepresentation,
        )
    }

    func publishReleaseKey(_ generation: Int, _ releaseKey: Curve25519.Signing.PrivateKey, signedBy signer: Curve25519.Signing.PrivateKey? = nil) throws {
        let data = Data("\(generation)\n\(releaseKey.publicKey.rawRepresentation.base64EncodedString())\n".utf8)
        try publish("release-key", data, signedBy: signer ?? rootKey)
    }

    func publish(_ name: String, _ data: Data, signedBy signer: Curve25519.Signing.PrivateKey? = nil) throws {
        try FileManager.default.createDirectory(at: server, withIntermediateDirectories: true)
        try data.write(to: server.appending(path: name))
        try (signer ?? key).signature(for: data).write(to: server.appending(path: "\(name).sig"))
    }

    /// Publishes a release whose `clam` prints `clam <reports>`, served as `clam-<version>.tar.gz`.
    func release(_ version: String, reports: String? = nil, executable: Bool = true, signedBy signer: Curve25519.Signing.PrivateKey? = nil) throws {
        let staging = root.appending(path: "build-\(version)")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let program = staging.appending(path: "clam")
        try "#!/bin/sh\necho 'clam \(reports ?? version)'\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: program.path())
        let archive = root.appending(path: "clam-\(version).tar.gz")
        #expect(try Updater.tar(["-czf", archive.path(), "-C", staging.path(), "."]).isEmpty)
        try publish("clam-\(version).tar.gz", Data(contentsOf: archive), signedBy: signer)
        try publish("latest", Data(version.utf8), signedBy: signer)
    }

    func reportedVersion(_ program: URL) throws -> String {
        let process = Process()
        process.executableURL = program
        process.arguments = ["version"]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func install(_ version: String) throws {
        try FileManager.default.createDirectory(at: versions.appending(path: version), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: root.appending(path: "current").path(), withDestinationPath: "versions/\(version)")
    }

    @Test func comparesVersions() throws {
        #expect(try #require(Version("0.4.0")) < #require(Version("0.10.0")))
        #expect(Version("1.2") == nil)
    }

    @Test func stagesActivatesAndKeepsOnlyTheNewVersion() async throws {
        try FileManager.default.createDirectory(at: versions.appending(path: "0.3.0"), withIntermediateDirectories: true)
        try install("0.4.0")
        try publishReleaseKey(1, key)
        try release("0.5.0")
        let updater = try updater()
        #expect(try await updater.newest().description == "0.5.0")
        let staged = try await updater.stage()
        #expect(try updater.installed().description == "0.4.0")
        try updater.activate(staged)
        #expect(try updater.installed().description == "0.5.0")
        #expect(try reportedVersion(versions.appending(path: "0.5.0/clam")) == "clam 0.5.0")
        #expect(try FileManager.default.contentsOfDirectory(atPath: versions.path()) == ["0.5.0"])
    }

    @Test func refusesAnOldReleaseServedUnderANewName() async throws {
        try install("0.4.0")
        try publishReleaseKey(1, key)
        try release("0.6.0", reports: "0.5.0")
        await #expect(throws: UpdateError.self) { try await updater().stage() }
        #expect(!FileManager.default.fileExists(atPath: versions.appending(path: "0.6.0").path()))
    }

    @Test func refusesAReleaseThatDoesntRun() async throws {
        try install("0.4.0")
        try publishReleaseKey(1, key)
        try release("0.5.0", executable: false)
        await #expect(throws: (any Error).self) { try await updater().stage() }
        #expect(!FileManager.default.fileExists(atPath: versions.appending(path: "0.5.0").path()))
    }

    @Test func refusesABadSignatureAndOlderVersions() async throws {
        try install("0.5.0")
        try publishReleaseKey(1, key)
        try publish("latest", Data("0.6.0".utf8), signedBy: Curve25519.Signing.PrivateKey())
        await #expect(throws: UpdateError.self) { try await updater().newest() }
        try publish("latest", Data("0.4.0".utf8))
        await #expect(throws: UpdateError.self) { try await updater().stage() }
    }

    @Test func refusesAReleaseKeyTheRootKeyDidntSign() async throws {
        try install("0.4.0")
        try publishReleaseKey(1, key, signedBy: key)
        try release("0.5.0")
        await #expect(throws: UpdateError.self) { try await updater().newest() }
    }

    @Test func refusesAReplacedReleaseKey() async throws {
        try install("0.4.0")
        let newKey = Curve25519.Signing.PrivateKey()
        try publishReleaseKey(2, newKey)
        try release("0.5.0", signedBy: newKey)
        #expect(try await updater().newest().description == "0.5.0")

        try publishReleaseKey(1, key)
        try release("0.6.0")
        await #expect(throws: UpdateError.self) { try await updater().newest() }
        try publishReleaseKey(2, newKey)
        await #expect(throws: UpdateError.self) { try await updater().newest() }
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
