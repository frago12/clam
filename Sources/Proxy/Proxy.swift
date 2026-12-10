import Foundation
import Network
import ProxyContract

public enum ProxyServer {
    /// Prints its port on the first line of stdout, then serves until the task is cancelled
    /// or the process that started it exits.
    public static func run(_ launch: ProxyLaunch) async throws {
        let listener = try NetworkListener(
            using: .parameters { TCP() }.localEndpoint(.hostPort(host: .ipv4(.loopback), port: .any)),
        )
        listener.onStateUpdate { listener, state in
            if state == .ready, let port = listener.port {
                FileHandle.standardOutput.write(Data(ProxyLaunch.portLine(Int(port.rawValue)).utf8))
            }
        }
        let parent = getppid()
        try await withThrowingTaskGroup { group in
            group.addTask {
                try await listener.run { client in
                    await ProxyConnection(client: client, launch: launch).serve()
                }
            }
            group.addTask {
                while getppid() == parent {
                    try await Task.sleep(for: .seconds(1))
                }
            }
            try await group.next()
            group.cancelAll()
        }
    }
}

struct ProxyConnection {
    /// The most read at once: the request head must fit, and relayed data moves in pieces this size.
    static let headLimit = 64 * 1024

    let client: NetworkConnection<TCP>
    let launch: ProxyLaunch

    func serve() async {
        do {
            let (head, rest) = try await readHead()
            let request = try ProxyRequest(head: head)
            let decision = ProxyDecision.decide(host: request.host, port: request.port, launch: launch)
            guard decision.allowed else {
                return try await refuse(request, reason: decision.reason)
            }
            guard let address = try Resolver.firstAllowedAddress(host: request.host) else {
                return try await refuse(request, reason: "resolves only to local or private addresses")
            }
            try record(request, allowed: true, reason: decision.reason)
            if launch.mode == .audit {
                try AuditFile(at: launch.audit).record(request.host)
            }
            let upstream = NetworkConnection(to: .hostPort(host: address, port: NWEndpoint.Port(integerLiteral: UInt16(request.port)))) { TCP() }
            if request.isTunnel {
                try await client.send(Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8))
                if !rest.isEmpty {
                    try await upstream.send(rest)
                }
            } else {
                try await upstream.send(request.forwardedHead + rest)
            }
            try await relay(to: upstream)
        } catch {
            return
        }
    }

    func refuse(_ request: ProxyRequest, reason: String) async throws {
        try record(request, allowed: false, reason: reason)
        try await client.send(Data("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), endOfStream: true)
    }

    func record(_ request: ProxyRequest, allowed: Bool, reason: String) throws {
        try ProxyLog(at: launch.log).append(
            ProxyLogEntry(time: .now, host: request.host, port: request.port, allowed: allowed, reason: reason),
        )
    }

    func readHead() async throws -> (head: Data, rest: Data) {
        var buffer = Data()
        let end = Data("\r\n\r\n".utf8)
        while buffer.count < Self.headLimit {
            let message = try await client.receive(atMost: Self.headLimit)
            buffer += message.content
            if let range = buffer.firstRange(of: end) {
                return (buffer[..<range.upperBound], buffer[range.upperBound...])
            }
            if message.metadata.endOfStream {
                break
            }
        }
        throw ProxyRequestError.badHead
    }

    func relay(to upstream: NetworkConnection<TCP>) async throws {
        try await withThrowingTaskGroup { group in
            group.addTask { try await pump(from: client, to: upstream) }
            group.addTask { try await pump(from: upstream, to: client) }
            try await group.waitForAll()
        }
    }

    func pump(from source: NetworkConnection<TCP>, to destination: NetworkConnection<TCP>) async throws {
        while true {
            let message = try await source.receive(atMost: Self.headLimit)
            try await destination.send(message.content, endOfStream: message.metadata.endOfStream)
            if message.metadata.endOfStream {
                return
            }
        }
    }
}

enum ProxyRequestError: Error {
    case badHead
}

/// The first request on a connection: a `CONNECT host:port` tunnel, or a plain HTTP request to an absolute URL.
struct ProxyRequest {
    let host: String
    /// Always 1 to 65535.
    let port: Int
    let isTunnel: Bool
    /// For plain HTTP: the head to send to the server, with a path-only target and `Connection: close`,
    /// so every request on a connection is checked.
    let forwardedHead: Data
}

extension ProxyRequest {
    init(head: Data) throws {
        let lines = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count == 3 else {
            throw ProxyRequestError.badHead
        }
        let method = String(parts[0])
        let target = String(parts[1])
        if method == "CONNECT" {
            let (host, port) = try Self.hostAndPort(target)
            self.init(host: host, port: port, isTunnel: true, forwardedHead: Data())
            return
        }
        guard let url = URLComponents(string: target), url.scheme == "http", let authority = url.percentEncodedHost else {
            throw ProxyRequestError.badHead
        }
        var path = url.percentEncodedPath.isEmpty ? "/" : url.percentEncodedPath
        if let query = url.percentEncodedQuery {
            path += "?" + query
        }
        let headers = lines.dropFirst().filter { line in
            let name = line.split(separator: ":").first.map { $0.lowercased() }
            return !line.isEmpty && !["connection", "proxy-connection", "proxy-authorization", "keep-alive"].contains(name)
        }
        let requestLine = "\(method) \(path) \(parts[2])"
        let forwarded = ([requestLine] + headers + ["Connection: close", "", ""]).joined(separator: "\r\n")
        self.init(
            host: authority.lowercased(),
            port: try Self.port(url.port ?? 80),
            isTunnel: false,
            forwardedHead: Data(forwarded.utf8),
        )
    }

    static func hostAndPort(_ authority: String) throws -> (String, Int) {
        guard let colon = authority.lastIndex(of: ":"), let number = Int(authority[authority.index(after: colon)...]) else {
            throw ProxyRequestError.badHead
        }
        return (authority[..<colon].lowercased(), try port(number))
    }

    /// A port outside 1 to 65535 is a bad request, not a crash.
    static func port(_ number: Int) throws -> Int {
        guard (1...65_535).contains(number) else {
            throw ProxyRequestError.badHead
        }
        return number
    }
}

/// Whether a request may go out. A pure function of the request, the allowlist and the mode.
struct ProxyDecision {
    let allowed: Bool
    let reason: String

    static func decide(host: String, port: Int, launch: ProxyLaunch) -> ProxyDecision {
        guard HostPattern.isHostName(host) else {
            return ProxyDecision(allowed: false, reason: "not a host name")
        }
        if launch.allow.contains(where: { $0.matches(host) }) {
            return ProxyDecision(allowed: true, reason: "allowlist")
        }
        if launch.mode == .audit {
            return port == 443
                ? ProxyDecision(allowed: true, reason: "audit")
                : ProxyDecision(allowed: false, reason: "audit allows port 443 only")
        }
        return ProxyDecision(allowed: false, reason: "not on the allowlist")
    }
}
