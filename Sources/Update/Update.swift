import CryptoKit
import Foundation

public struct Version: Comparable, Sendable, CustomStringConvertible {
    let parts: [Int]

    public init?(_ text: String) {
        let pieces = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
        let parts = pieces.compactMap { Int($0) }
        guard pieces.count == 3, parts.count == 3 else {
            return nil
        }
        self.parts = parts
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    public static func < (lhs: Version, rhs: Version) -> Bool {
        lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }
}

public enum UpdateError: Error, CustomStringConvertible {
    case notInstalled
    case badSignature(String)
    case badReleaseKey(String)
    case replacedReleaseKey(Int, seen: Int)
    case badVersion(String)
    case notNewer(Version, installed: Version)
    case unsafeEntry(String)
    case tarFailed(String)
    case wrongVersion(Version, reported: String)

    public var description: String {
        switch self {
        case .notInstalled: "this clam wasn't installed with install.sh, so it can't update itself"
        case .badSignature(let file): "the signature of \(file) doesn't match the key that should have signed it"
        case .badReleaseKey(let text): "\"\(text)\" isn't a generation and a release key"
        case .replacedReleaseKey(let offered, let seen):
            "the server offers release key \(offered), but clam has seen key \(seen), which replaced it"
        case .badVersion(let text): "\"\(text)\" isn't a version"
        case .notNewer(let offered, let installed): "the server offers \(offered), which isn't newer than \(installed)"
        case .unsafeEntry(let entry): "the release holds \(entry), which is a link or leaves its folder"
        case .tarFailed(let output): "tar failed: \(output)"
        case .wrongVersion(let version, let reported):
            "the release named \(version) reports \"\(reported)\" from `clam version`, so it isn't that version"
        }
    }
}

/// Owns `~/.clam/versions/`, the `current` link and the release signatures.
/// A new release is unpacked beside the one in use, checked, then put in use by switching `current` in one step.
///
/// The root key, kept offline, signs `release-key`: a generation and the key CI signs releases with.
/// Once clam has seen a generation it refuses older ones, so a leaked release key can be replaced.
public struct Updater: Sendable {
    let versions: URL
    let current: URL
    let keyGeneration: URL
    let server: URL
    let rootKey: Curve25519.Signing.PublicKey

    public init(versions: URL, current: URL, keyGeneration: URL, server: URL, rootKey: Data) throws {
        self.versions = versions
        self.current = current
        self.keyGeneration = keyGeneration
        self.server = server
        self.rootKey = try Curve25519.Signing.PublicKey(rawRepresentation: rootKey)
    }

    public func installed() throws -> Version {
        guard FileManager.default.fileExists(atPath: current.path(percentEncoded: false)) else {
            throw UpdateError.notInstalled
        }
        let target = try FileManager.default.destinationOfSymbolicLink(atPath: current.path(percentEncoded: false))
        let name = URL(filePath: target).lastPathComponent
        guard let version = Version(name) else {
            throw UpdateError.badVersion(name)
        }
        return version
    }

    /// The newest version, from a signed `latest` file, so an old release can't be passed off as new.
    public func newest() async throws -> Version {
        try await newest(signedBy: releaseKey())
    }

    /// Downloads, verifies and unpacks the newest release beside the installed ones. It isn't in use yet.
    public func stage() async throws -> StagedRelease {
        let installed = try installed()
        let releaseKey = try await releaseKey()
        let version = try await newest(signedBy: releaseKey)
        guard installed < version else {
            throw UpdateError.notNewer(version, installed: installed)
        }
        let archive = versions.appending(path: ".clam-\(version).tar.gz")
        try await verifiedDownload("clam-\(version).tar.gz", signedBy: releaseKey).write(to: archive)
        let folder = versions.appending(path: version.description)
        let unpacked = Result { try Self.unpack(archive, into: folder) }
        try FileManager.default.removeItem(at: archive)
        try unpacked.get()
        try Self.refuseWrongVersion(in: folder, expected: version)
        return StagedRelease(version: version, folder: folder)
    }

    /// Puts a staged release in use and deletes every other version.
    /// Programs already running from an old version keep running: they hold their files open.
    public func activate(_ staged: StagedRelease) throws {
        try Links.point(current, at: "versions/\(staged.version)")
        let folders = try FileManager.default.contentsOfDirectory(at: versions, includingPropertiesForKeys: nil)
        for folder in folders where folder.lastPathComponent != staged.version.description {
            try FileManager.default.removeItem(at: folder)
        }
    }

    func newest(signedBy releaseKey: Curve25519.Signing.PublicKey) async throws -> Version {
        let text = String(decoding: try await verifiedDownload("latest", signedBy: releaseKey), as: UTF8.self)
        guard let version = Version(text) else {
            throw UpdateError.badVersion(text)
        }
        return version
    }

    /// The key in the root-signed `release-key`. A newer generation is remembered, so the key it replaced is refused from then on.
    func releaseKey() async throws -> Curve25519.Signing.PublicKey {
        let text = String(decoding: try await verifiedDownload("release-key", signedBy: rootKey), as: UTF8.self)
        let lines = text.split(separator: "\n")
        guard lines.count == 2, let generation = Int(lines[0]), let raw = Data(base64Encoded: String(lines[1])) else {
            throw UpdateError.badReleaseKey(text)
        }
        let seen = try seenGeneration()
        guard generation >= seen else {
            throw UpdateError.replacedReleaseKey(generation, seen: seen)
        }
        let releaseKey = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
        if generation > seen {
            try Data("\(generation)\n".utf8).write(to: keyGeneration, options: .atomic)
        }
        return releaseKey
    }

    func seenGeneration() throws -> Int {
        guard FileManager.default.fileExists(atPath: keyGeneration.path(percentEncoded: false)) else {
            return 0
        }
        let text = try String(contentsOf: keyGeneration, encoding: .utf8)
        guard let generation = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw UpdateError.badReleaseKey(text)
        }
        return generation
    }

    func verifiedDownload(_ name: String, signedBy key: Curve25519.Signing.PublicKey) async throws -> Data {
        async let download = URLSession.shared.data(from: server.appending(path: name))
        async let signatureDownload = URLSession.shared.data(from: server.appending(path: "\(name).sig"))
        let (data, _) = try await download
        let (signature, _) = try await signatureDownload
        guard key.isValidSignature(signature, for: data) else {
            throw UpdateError.badSignature(name)
        }
        return data
    }

    /// tar refuses paths with `..` or a leading `/`. Links are refused after unpacking, and the folder is removed.
    static func unpack(_ archive: URL, into folder: URL) throws {
        if FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let output = try tar(["-xzf", archive.path(percentEncoded: false), "-C", folder.path(percentEncoded: false)])
            guard output.isEmpty else {
                throw UpdateError.tarFailed(output)
            }
            try refuseLinks(in: folder)
        } catch {
            try FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// The signatures don't name the version, so an old signed archive could be served under a new name.
    /// The unpacked program must report the version `latest` named. Otherwise the folder is removed.
    static func refuseWrongVersion(in folder: URL, expected version: Version) throws {
        do {
            let program = Process()
            program.executableURL = folder.appending(path: "clam")
            program.arguments = ["version"]
            let output = Pipe()
            program.standardOutput = output
            program.standardError = output
            try program.run()
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            program.waitUntilExit()
            let reported = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard program.terminationStatus == 0, reported == "clam \(version)" else {
                throw UpdateError.wrongVersion(version, reported: reported)
            }
        } catch {
            try FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Only plain files and folders: a symbolic or hard link could reach outside the version folder.
    static func refuseLinks(in folder: URL) throws {
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else {
            throw UpdateError.unsafeEntry(folder.path(percentEncoded: false))
        }
        for case let file as URL in files {
            let values = try file.resourceValues(forKeys: Set(keys))
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))
            let isHardLink = values.isRegularFile == true && (attributes[.referenceCount] as? Int).map { $0 > 1 } == true
            if values.isSymbolicLink == true || isHardLink {
                throw UpdateError.unsafeEntry(file.lastPathComponent)
            }
        }
    }

    static func tar(_ arguments: [String]) throws -> String {
        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = arguments
        let output = Pipe()
        tar.standardOutput = output
        tar.standardError = output
        try tar.run()
        let data = try output.fileHandleForReading.readToEnd()
        tar.waitUntilExit()
        var text = ""
        if let data {
            text = String(decoding: data, as: UTF8.self)
        }
        guard tar.terminationStatus == 0 else {
            throw UpdateError.tarFailed("status \(tar.terminationStatus): \(text)")
        }
        return text
    }
}

public struct StagedRelease: Sendable {
    public let version: Version
    public let folder: URL
}

enum Links {
    /// Replaces the link in one step, so `current` always names a whole version.
    static func point(_ link: URL, at target: String) throws {
        let staging = link.deletingLastPathComponent().appending(path: ".\(link.lastPathComponent).new")
        if FileManager.default.fileExists(atPath: staging.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: staging)
        }
        try FileManager.default.createSymbolicLink(atPath: staging.path(percentEncoded: false), withDestinationPath: target)
        guard unsafe rename(staging.path(percentEncoded: false), link.path(percentEncoded: false)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
