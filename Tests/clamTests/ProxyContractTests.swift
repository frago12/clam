import Foundation
import Testing
@testable import ProxyContract

struct ProxyContractTests {
    @Test func matchesHostsAndWildcards() throws {
        #expect(try HostPattern("GitHub.com").matches("github.com"))
        #expect(try !HostPattern("github.com").matches("api.github.com"))
        let wildcard = try HostPattern("*.githubusercontent.com")
        #expect(wildcard.matches("raw.githubusercontent.com"))
        #expect(!wildcard.matches("githubusercontent.com"))
        #expect(!wildcard.matches("evilgithubusercontent.com"))
    }

    @Test(arguments: ["", "a b", "a/b", "*", "ex\"ample.com", "ünicode.com"])
    func refusesWhatIsNotAHost(text: String) {
        #expect(throws: ProxyContractError.self) { try HostPattern(text) }
    }

    @Test func launchArgumentsRoundTrip() throws {
        let launch = ProxyLaunch(
            allow: [try HostPattern("a.com"), try HostPattern("*.b.com")], mode: .audit,
            log: URL(filePath: "/x/proxy.log"), audit: URL(filePath: "/x/audit.jsonl"),
        )
        #expect(try ProxyLaunch(arguments: launch.arguments) == launch)
        #expect(throws: ProxyContractError.self) { try ProxyLaunch(arguments: ["--mode"]) }
    }

    @Test func readsThePortLine() async throws {
        let pipe = Pipe()
        pipe.fileHandleForWriting.write(Data(ProxyLaunch.portLine(51_234).utf8))
        try pipe.fileHandleForWriting.close()
        #expect(try await ProxyLaunch.readPort(from: pipe.fileHandleForReading) == 51_234)
    }

    @Test func recordsCountsAndClearsHosts() throws {
        let audit = AuditFile(at: FileManager.default.temporaryDirectory.appending(path: "audit-\(UUID()).jsonl"))
        try audit.record("api.example.com")
        try audit.record("API.example.com")
        try audit.record("evil host\n")
        try audit.record("b.com")
        #expect(try audit.hosts().map(\.host) == ["api.example.com", "b.com"])
        #expect(try audit.hosts().first?.requests == 2)
        try audit.clear()
        #expect(try audit.hosts().isEmpty)
    }
}
