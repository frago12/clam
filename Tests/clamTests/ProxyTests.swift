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
        #expect(ProxyDecision.decide(host: "api.github.com", port: 22, launch: try launch(.allowlist)).allowed)
        #expect(!ProxyDecision.decide(host: "example.com", port: 443, launch: try launch(.allowlist)).allowed)
        #expect(ProxyDecision.decide(host: "example.com", port: 443, launch: try launch(.audit)).allowed)
        #expect(!ProxyDecision.decide(host: "example.com", port: 80, launch: try launch(.audit)).allowed)
        #expect(!ProxyDecision.decide(host: "[::1]", port: 443, launch: try launch(.audit)).allowed)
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
            == "GET /a?b=1 HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n")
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
