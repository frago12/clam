import Config
import Foundation

public struct Profile: Codable, Sendable {
    public let description: String
    public let read: [String]
    public let write: [String]
    public let path: [String]
    public let domains: [String]
    public let ports: [Int]
    public let services: [String]
    public let rules: [String]

    public init(
        description: String,
        read: [String] = [],
        write: [String] = [],
        path: [String] = [],
        domains: [String] = [],
        ports: [Int] = [],
        services: [String] = [],
        rules: [String] = [],
    ) {
        self.description = description
        self.read = read
        self.write = write
        self.path = path
        self.domains = domains
        self.ports = ports
        self.services = services
        self.rules = rules
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        description = try container.decode(String.self, forKey: .description)
        read = try container.list(.read)
        write = try container.list(.write)
        path = try container.list(.path)
        domains = try container.list(.domains)
        ports = try container.list(.ports)
        services = try container.list(.services)
        rules = try container.list(.rules)
    }
}

public enum ProfileError: Error, CustomStringConvertible {
    case unknown(String)
    case badName(String)
    case taken(String)

    public var description: String {
        switch self {
        case .unknown(let name): "no profile named \"\(name)\". `clam profiles` lists them"
        case .badName(let name): "\"\(name)\" can't be a profile name: use lowercase letters, digits and hyphens"
        case .taken(let name): "a profile named \"\(name)\" already exists. Pick another name"
        }
    }
}

public struct ProfileCatalog: Sendable {
    let shipped: URL
    let user: URL

    public init(shipped: URL, user: URL) {
        self.shipped = shipped
        self.user = user
    }

    /// Your own profiles replace shipped ones with the same name.
    public func all() throws -> [String: Profile] {
        try profiles(in: shipped).merging(profiles(in: user)) { _, own in own }
    }

    /// Reads only the profiles asked for, so a broken one you don't use can't stop a start.
    public func named(_ names: [String]) throws -> [Profile] {
        try names.map { name in
            let file = [user, shipped]
                .map { $0.appending(path: "\(name).json") }
                .first { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
            guard let file else {
                throw ProfileError.unknown(name)
            }
            return try JSONC.read(Profile.self, from: file)
        }
    }

    public func save(_ profile: Profile, as name: String) throws {
        guard name.wholeMatch(of: /[a-z0-9][a-z0-9-]*/) != nil else {
            throw ProfileError.badName(name)
        }
        // Other clams may use a profile of that name, so saving must not change it.
        if [user, shipped].contains(where: { FileManager.default.fileExists(atPath: $0.appending(path: "\(name).json").path(percentEncoded: false)) }) {
            throw ProfileError.taken(name)
        }
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        try JSONC.write(profile, to: user.appending(path: "\(name).json"))
    }

    private func profiles(in folder: URL) throws -> [String: Profile] {
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else {
            return [:]
        }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        var found: [String: Profile] = [:]
        for file in files where file.pathExtension == "json" {
            found[file.deletingPathExtension().lastPathComponent] = try JSONC.read(Profile.self, from: file)
        }
        return found
    }
}

extension KeyedDecodingContainer {
    /// A field a profile leaves out adds nothing.
    fileprivate func list<Element: Decodable>(_ key: Key) throws -> [Element] {
        guard contains(key) else {
            return []
        }
        return try decode([Element].self, forKey: key)
    }
}
