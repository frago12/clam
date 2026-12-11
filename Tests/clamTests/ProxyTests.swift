import Foundation
import Network
import ProxyContract
import Testing
@testable import Proxy

struct ProxyTests {
    func launch(_ mode: ProxyMode) throws -> ProxyLaunch {
        ProxyLaunch(allow: [try HostPattern("*.github.com")], mode: mode, log: URL(filePath: "/x"), audit: URL(filePath: "/y"))
    }

    @Test func decidesByAllowlistAndMode() throws {
        #expect(ProxyDecision.decide(host: "api.github.com", port: 443, tunnel: true, launch: try launch(.allowlist)).allowed)
        #expect(ProxyDecision.decide(host: "api.github.com", port: 80, tunnel: false, launch: try launch(.allowlist)).allowed)
        #expect(!ProxyDecision.decide(host: "example.com", port: 443, tunnel: true, launch: try launch(.allowlist)).allowed)
        #expect(ProxyDecision.decide(host: "example.com", port: 443, tunnel: true, launch: try launch(.audit)).allowed)
        #expect(!ProxyDecision.decide(host: "example.com", port: 80, tunnel: false, launch: try launch(.audit)).allowed)
        #expect(!ProxyDecision.decide(host: "[::1]", port: 443, tunnel: true, launch: try launch(.audit)).allowed)
    }

    @Test(arguments: [(22, true), (80, true), (8443, true), (443, false), (8080, false)])
    func refusesOtherPortsOnAllowedHosts(port: Int, tunnel: Bool) throws {
        #expect(!ProxyDecision.decide(host: "api.github.com", port: port, tunnel: tunnel, launch: try launch(.allowlist)).allowed)
        #expect(!ProxyDecision.decide(host: "api.github.com", port: port, tunnel: tunnel, launch: try launch(.audit)).allowed)
    }

    @Test func readsTheServerNameOfATLSHello() {
        let hello = Self.clientHello(serverName: "API.github.com")
        #expect(TLSClientHello.serverName(in: hello) == .found("api.github.com"))
        #expect(TLSClientHello.serverName(in: hello.prefix(hello.count - 1)) == .incomplete)
        #expect(TLSClientHello.serverName(in: hello.prefix(3)) == .incomplete)
        #expect(TLSClientHello.serverName(in: Self.clientHello(serverName: nil)) == .missing)
        #expect(TLSClientHello.serverName(in: Data("GET / HTTP/1.1\r\n\r\n".utf8)) == .missing)
    }

    /// A TLS 1.2-style hello: one cipher, no compression, a padding extension and, if given, a server name.
    static func clientHello(serverName: String?) -> Data {
        func vector(_ bytes: [UInt8], lengthBytes: Int) -> [UInt8] {
            (0..<lengthBytes).reversed().map { UInt8(truncatingIfNeeded: bytes.count >> ($0 * 8)) } + bytes
        }
        var extensions: [UInt8] = [0x00, 0x15] + vector([0, 0, 0], lengthBytes: 2)
        if let serverName {
            let entry: [UInt8] = [0x00] + vector(Array(serverName.utf8), lengthBytes: 2)
            extensions += [0x00, 0x00] + vector(vector(entry, lengthBytes: 2), lengthBytes: 2)
        }
        let body: [UInt8] = [0x03, 0x03] + [UInt8](repeating: 7, count: 32)
            + vector([], lengthBytes: 1) + vector([0x13, 0x01], lengthBytes: 2) + vector([0x00], lengthBytes: 1)
            + vector(extensions, lengthBytes: 2)
        let handshake: [UInt8] = [0x01] + vector(body, lengthBytes: 3)
        return Data([0x16, 0x03, 0x01] + vector(handshake, lengthBytes: 2))
    }

    @Test func readsATunnelRequest() throws {
        let request = try ProxyRequest(head: Data("CONNECT Example.com:443 HTTP/1.1\r\nHost: example.com\r\n\r\n".utf8))
        #expect(request.host == "example.com" && request.port == 443 && request.forwardedHead == nil)
    }

    @Test func rewritesAPlainRequestToOneRequestPerConnection() throws {
        let head = "GET http://example.com:8080/a?b=1 HTTP/1.1\r\nHost: example.com\r\nProxy-Connection: Keep-Alive\r\nProxy-Authorization: x\r\n\r\n"
        let request = try ProxyRequest(head: Data(head.utf8))
        #expect(request.host == "example.com" && request.port == 8080)
        #expect(request.forwardedHead.map { String(decoding: $0, as: UTF8.self) }
            == "GET /a?b=1 HTTP/1.1\r\nHost: example.com:8080\r\nConnection: close\r\n\r\n")
    }

    @Test func sendsTheCheckedHostAsTheHostHeader() throws {
        let request = try ProxyRequest(head: Data("GET http://allowed.com/ HTTP/1.1\r\nhost: other.com\r\n\r\n".utf8))
        #expect(request.forwardedHead.map { String(decoding: $0, as: UTF8.self) }
            == "GET / HTTP/1.1\r\nHost: allowed.com\r\nConnection: close\r\n\r\n")
    }

    @Test func refusesOtherRequests() {
        #expect(throws: ProxyRequestError.self) { try ProxyRequest(head: Data("GET /local HTTP/1.1\r\n\r\n".utf8)) }
        #expect(throws: ProxyRequestError.self) { try ProxyRequest(head: Data("GET https://a.com/ HTTP/1.1\r\n\r\n".utf8)) }
    }

    @Test(arguments: [
        [127, 0, 0, 1], [10, 1, 2, 3], [192, 168, 1, 1], [172, 20, 0, 1], [169, 254, 169, 254], [0, 0, 0, 0], [224, 0, 0, 1],
        [100, 64, 0, 1],
    ] as [[UInt8]])
    func refusesLocalIPv4(address: [UInt8]) {
        #expect(AddressRules.isForbidden(address))
    }

    @Test func refusesLocalIPv6AndItsIPv4Forms() {
        let loopback = [UInt8](repeating: 0, count: 15) + [1]
        let mapped = [UInt8](repeating: 0, count: 10) + [0xFF, 0xFF, 127, 0, 0, 1]
        let nat64 = [0x00, 0x64, 0xFF, 0x9B] + [UInt8](repeating: 0, count: 8) + [10, 0, 0, 1]
        let sixToFour = [0x20, 0x02, 192, 168, 0, 1] + [UInt8](repeating: 0, count: 10)
        let linkLocal = [0xFE, 0x80] + [UInt8](repeating: 0, count: 14)
        for address in [loopback, mapped, nat64, sixToFour, linkLocal] {
            #expect(AddressRules.isForbidden(address))
        }
    }

    @Test func allowsPublicAddresses() {
        #expect(!AddressRules.isForbidden([140, 82, 112, 3]))
        #expect(!AddressRules.isForbidden([0x26, 0x06, 0x47, 0x00] + [UInt8](repeating: 0, count: 11) + [1]))
    }

    @Test func refusesPortsOutOfRange() {
        #expect(throws: ProxyRequestError.self) { try ProxyRequest(head: Data("CONNECT a.com:99999 HTTP/1.1\r\n\r\n".utf8)) }
        #expect(throws: ProxyRequestError.self) { try ProxyRequest(head: Data("CONNECT a.com:0 HTTP/1.1\r\n\r\n".utf8)) }
    }

    @Test func fallsBackToTheNextAddress() async throws {
        let port = Int.random(in: 40_000...60_000)
        let listener = Process()
        listener.executableURL = URL(filePath: "/usr/bin/nc")
        listener.arguments = ["-l", "127.0.0.1", String(port)]
        try listener.run()
        defer { listener.terminate() }
        try await Task.sleep(for: .milliseconds(300))
        let start = ContinuousClock.now
        let connection = try await Resolver.connect(to: [.ipv6(.loopback), .ipv4(.loopback)], port: port)
        #expect(ContinuousClock.now - start < Resolver.connectTimeout)
        #expect(connection.remoteEndpoint == .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(integerLiteral: UInt16(port))))
    }
}
