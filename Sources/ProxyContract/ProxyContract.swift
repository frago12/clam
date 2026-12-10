import Foundation

public enum ProxyMode: String, Sendable {
    /// Only hosts on the allowlist.
    case allowlist
    /// Also any host on port 443, each one recorded in `audit.jsonl`.
    case audit
}

public enum ProxyContractError: Error, CustomStringConvertible {
    case badHostPattern(String)
    case badArguments([String])
    case noPort

    public var description: String {
        switch self {
        case .badHostPattern(let text):
            "\"\(text)\" isn't a host: use letters, digits, dots and hyphens, optionally starting with \"*.\""
        case .badArguments(let arguments): "the proxy can't read its arguments: \(arguments.joined(separator: " "))"
        case .noPort: "the proxy stopped before it said which port it listens on"
        }
    }
}

/// A host name, or `*.example.com` for every name below `example.com`.
public struct HostPattern: Equatable, Sendable, CustomStringConvertible {
    public let description: String

    public init(_ text: String) throws {
        let lowered = text.lowercased()
        let name = lowered.hasPrefix("*.") ? String(lowered.dropFirst(2)) : lowered
        guard Self.isHostName(name) else {
            throw ProxyContractError.badHostPattern(text)
        }
        description = lowered
    }

    public func matches(_ host: String) -> Bool {
        let host = host.lowercased()
        if description.hasPrefix("*.") {
            return host.hasSuffix(description.dropFirst())
        }
        return host == description
    }

    /// Host names that came from inside a clam are recorded only when they pass this.
    public static func isHostName(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 253 && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
    }
}

public struct ProxyLaunch: Equatable, Sendable {
    /// The hidden `clam` subcommand that runs the proxy.
    public static let subcommand = "__proxy"

    public let allow: [HostPattern]
    public let mode: ProxyMode
    public let log: URL
    public let audit: URL

    public init(allow: [HostPattern], mode: ProxyMode, log: URL, audit: URL) {
        self.allow = allow
        self.mode = mode
        self.log = log
        self.audit = audit
    }

    /// What the proxy reads back with `init(arguments:)`.
    public var arguments: [String] {
        ["--mode", mode.rawValue, "--log", log.path(percentEncoded: false), "--audit", audit.path(percentEncoded: false)]
            + allow.flatMap { ["--allow", $0.description] }
    }

    public init(arguments: [String]) throws {
        var allow: [HostPattern] = []
        var mode: ProxyMode?
        var log: URL?
        var audit: URL?
        var remaining = arguments[...]
        while let flag = remaining.popFirst() {
            guard let value = remaining.popFirst() else {
                throw ProxyContractError.badArguments(arguments)
            }
            switch flag {
            case "--mode": mode = ProxyMode(rawValue: value)
            case "--log": log = URL(filePath: value)
            case "--audit": audit = URL(filePath: value)
            case "--allow": allow.append(try HostPattern(value))
            default: throw ProxyContractError.badArguments(arguments)
            }
        }
        guard let mode, let log, let audit else {
            throw ProxyContractError.badArguments(arguments)
        }
        self.init(allow: allow, mode: mode, log: log, audit: audit)
    }

    static let portPrefix = "port "

    /// The first line the proxy prints.
    public static func portLine(_ port: Int) -> String {
        "\(portPrefix)\(port)\n"
    }

    public static func readPort(from output: FileHandle) async throws -> Int {
        var lines = output.bytes.lines.makeAsyncIterator()
        guard let line = try await lines.next(), line.hasPrefix(portPrefix), let port = Int(line.dropFirst(portPrefix.count)) else {
            throw ProxyContractError.noPort
        }
        return port
    }
}

struct AuditEntry: Codable, Equatable, Sendable {
    let time: Date
    let host: String
}

/// `audit.jsonl`: one line per request made in audit mode.
public struct AuditFile: Sendable {
    let file: URL

    public init(at file: URL) {
        self.file = file
    }

    /// Each recorded host and how many requests went to it.
    public func hosts() throws -> [(host: String, requests: Int)] {
        let entries: [AuditEntry] = try JSONLines.read(file)
        let counts = entries.reduce(into: [String: Int]()) { $0[$1.host, default: 0] += 1 }
        return counts.map { (host: $0.key, requests: $0.value) }.sorted { $0.host < $1.host }
    }

    public func record(_ host: String) throws {
        guard HostPattern.isHostName(host) else {
            return
        }
        try JSONLines.append(AuditEntry(time: .now, host: host.lowercased()), to: file)
    }

    public func clear() throws {
        if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: file)
        }
    }
}

public struct ProxyLogEntry: Codable, Equatable, Sendable {
    public let time: Date
    public let host: String
    public let port: Int
    public let allowed: Bool
    public let reason: String

    public init(time: Date, host: String, port: Int, allowed: Bool, reason: String) {
        self.time = time
        self.host = host
        self.port = port
        self.allowed = allowed
        self.reason = reason
    }
}

/// `proxy.log`: one line per request, allowed or denied.
public struct ProxyLog: Sendable {
    let file: URL

    public init(at file: URL) {
        self.file = file
    }

    public func entries() throws -> [ProxyLogEntry] {
        try JSONLines.read(file)
    }

    /// Keeps only entries whose host is a name, so a request can't write anything else into the log.
    public func append(_ entry: ProxyLogEntry) throws {
        guard HostPattern.isHostName(entry.host) else {
            return
        }
        try JSONLines.append(entry, to: file)
    }
}

enum JSONLines {
    static let decoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static let encoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    static func read<Entry: Decodable>(_ file: URL) throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
            return []
        }
        return try String(contentsOf: file, encoding: .utf8)
            .split(separator: "\n")
            .map { try Self.decoder.decode(Entry.self, from: Data($0.utf8)) }
    }

    /// One `write` on a file opened for appending, so two proxies can share the file.
    static func append(_ entry: some Encodable, to file: URL) throws {
        let line = try encoder.encode(entry) + Data("\n".utf8)
        let descriptor = unsafe open(file.path(percentEncoded: false), O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: line)
        try handle.close()
    }
}
