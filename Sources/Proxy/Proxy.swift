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
            let decision = ProxyDecision.decide(host: request.host, port: request.port, tunnel: request.isTunnel, launch: launch)
            guard decision.allowed else {
                return try await refuse(request, reason: decision.reason)
            }
            let addresses = try await Resolver.allowedAddresses(host: request.host)
            guard !addresses.isEmpty else {
                return try await refuse(request, reason: "resolves only to local or private addresses")
            }
            let firstData: Data
            if let forwardedHead = request.forwardedHead {
                firstData = forwardedHead + rest
            } else {
                try await client.send(Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8))
                firstData = try await readClientHello(startingWith: rest)
                // Another name here would reach another site on the same servers, such as a CDN.
                guard TLSClientHello.serverName(in: firstData) == .found(request.host) else {
                    return try record(request, allowed: false, reason: "the TLS server name isn't \(request.host)")
                }
            }
            try record(request, allowed: true, reason: decision.reason)
            if launch.mode == .audit {
                try AuditFile(at: launch.audit).record(request.host)
            }
            let upstream = try await Resolver.connect(to: addresses, port: request.port)
            try await upstream.send(firstData)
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

    /// The data a tunnel starts with, up to the end of the first TLS record, or less if the client stops sending.
    func readClientHello(startingWith rest: Data) async throws -> Data {
        var buffer = Data(rest)
        while TLSClientHello.serverName(in: buffer) == .incomplete, buffer.count < Self.headLimit {
            let message = try await client.receive(atMost: Self.headLimit)
            buffer += message.content
            if message.metadata.endOfStream {
                break
            }
        }
        return buffer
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
    /// Nil for a tunnel. For plain HTTP: the head to send to the server, with a path-only target and `Connection: close`,
    /// so every request on a connection is checked.
    let forwardedHead: Data?

    var isTunnel: Bool { forwardedHead == nil }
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
            self.init(host: host, port: port, forwardedHead: nil)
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
            return !line.isEmpty && !["host", "connection", "proxy-connection", "proxy-authorization", "keep-alive"].contains(name)
        }
        let host = authority.lowercased()
        let port = try Self.port(url.port ?? 80)
        // The Host header is the checked host, so a shared server can't be asked for another site.
        let hostHeader = "Host: " + (port == 80 ? host : "\(host):\(port)")
        let requestLine = "\(method) \(path) \(parts[2])"
        let forwarded = ([requestLine, hostHeader] + headers + ["Connection: close", "", ""]).joined(separator: "\r\n")
        self.init(host: host, port: port, forwardedHead: Data(forwarded.utf8))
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

    /// Tunnels go to port 443 only, where the TLS server name is checked; plain HTTP goes to port 80 only.
    static func decide(host: String, port: Int, tunnel: Bool, launch: ProxyLaunch) -> ProxyDecision {
        guard HostPattern.isHostName(host) else {
            return ProxyDecision(allowed: false, reason: "not a host name")
        }
        guard port == (tunnel ? 443 : 80) else {
            return ProxyDecision(allowed: false, reason: tunnel ? "tunnels go to port 443 only" : "plain HTTP goes to port 80 only")
        }
        if launch.allow.contains(where: { $0.matches(host) }) {
            return ProxyDecision(allowed: true, reason: "allowlist")
        }
        if launch.mode == .audit {
            return tunnel
                ? ProxyDecision(allowed: true, reason: "audit")
                : ProxyDecision(allowed: false, reason: "audit allows HTTPS only")
        }
        return ProxyDecision(allowed: false, reason: "not on the allowlist")
    }
}
