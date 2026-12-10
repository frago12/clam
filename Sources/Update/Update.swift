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
    case noPrevious
    case badSignature(String)
    case badVersion(String)
    case notNewer(Version, installed: Version)
    case unsafeEntry(String)
    case tarFailed(String)

    public var description: String {
        switch self {
        case .notInstalled: "this clam wasn't installed with install.sh, so it can't update itself"
        case .noPrevious: "there is no previous version to go back to"
        case .badSignature(let file): "the signature of \(file) doesn't match clam's public key"
        case .badVersion(let text): "\"\(text)\" isn't a version"
        case .notNewer(let offered, let installed): "the server offers \(offered), which isn't newer than \(installed)"
        case .unsafeEntry(let entry): "the release holds \(entry), which is a link or leaves its folder"
        case .tarFailed(let output): "tar failed: \(output)"
        }
    }
}

/// Owns `~/.clam/versions/`, the `current` and `previous` links and the release signature.
public struct Updater: Sendable {
    let versions: URL
    let current: URL
    let previous: URL
    let server: URL
    let publicKey: Curve25519.Signing.PublicKey

    public init(versions: URL, current: URL, previous: URL, server: URL, publicKey: Data) throws {
        self.versions = versions
        self.current = current
        self.previous = previous
        self.server = server
        self.publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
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
        let text = String(decoding: try await verifiedDownload("latest"), as: UTF8.self)
        guard let version = Version(text) else {
            throw UpdateError.badVersion(text)
        }
        return version
    }

    /// Downloads, verifies and unpacks the newest release beside the installed ones. It isn't in use yet.
    public func stage() async throws -> StagedRelease {
        let installed = try installed()
        let version = try await newest()
        guard installed < version else {
            throw UpdateError.notNewer(version, installed: installed)
        }
        let archive = versions.appending(path: ".clam-\(version).tar.gz")
        try await verifiedDownload("clam-\(version).tar.gz").write(to: archive)
        let folder = versions.appending(path: version.description)
        let unpacked = Result { try Self.unpack(archive, into: folder) }
        try FileManager.default.removeItem(at: archive)
        try unpacked.get()
        return StagedRelease(version: version, folder: folder)
    }

    /// Switches back to the version before the current one.
    public func rollback() throws -> Version {
        guard FileManager.default.fileExists(atPath: previous.path(percentEncoded: false)) else {
            throw UpdateError.noPrevious
        }
        try switchCurrent(to: FileManager.default.destinationOfSymbolicLink(atPath: previous.path(percentEncoded: false)))
        return try installed()
    }

    /// Puts a staged release in use.
    public func activate(_ staged: StagedRelease) throws {
        try switchCurrent(to: "versions/\(staged.version)")
    }

    /// Points `previous` at the version in use and `current` at `target`.
    private func switchCurrent(to target: String) throws {
        try Links.point(previous, at: FileManager.default.destinationOfSymbolicLink(atPath: current.path(percentEncoded: false)))
        try Links.point(current, at: target)
    }

    func verifiedDownload(_ name: String) async throws -> Data {
        async let download = URLSession.shared.data(from: server.appending(path: name))
        async let signatureDownload = URLSession.shared.data(from: server.appending(path: "\(name).sig"))
        let (data, _) = try await download
        let (signature, _) = try await signatureDownload
        guard publicKey.isValidSignature(signature, for: data) else {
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
