import Config
import Foundation
import Profiles
import ProxyContract

extension Commands {
    func audit(_ arguments: [String]) throws -> Int32 {
        let clam = try currentClam()
        let auditFile = AuditFile(at: clam.auditFile)
        var config = try ClamConfig.read(from: clam.configFile)
        let waiting = { try waitingHosts(auditFile, allowed: policy(for: clam, config: config).domains) }
        switch arguments.first {
        case "ls":
            let waiting = try waiting()
            terminal.say("\(waiting.count) hosts recorded and not allowed yet")
            let width = waiting.reduce(0) { max($0, $1.host.count) }
            for (host, requests) in waiting {
                terminal.say("  \(host.padding(toLength: width, withPad: " ", startingAt: 0)) \(requests) request\(requests == 1 ? "" : "s")")
            }
            return 0
        case "save":
            let hosts = try waiting().map(\.host)
            if let name = arguments.dropFirst().first {
                try catalog.save(Profile(description: "Hosts recorded by clam audit", domains: hosts), as: name)
                config.profiles.append(name)
            } else {
                config.network.domains += hosts
            }
            try config.write(to: clam.configFile)
            try auditFile.clear()
            return terminal.done("Allowed \(hosts.count) hosts.")
        case "clear":
            try auditFile.clear()
            return terminal.done("Forgot the recorded hosts.")
        default:
            return terminal.done("""
                clam audit ls           the hosts recorded so far
                clam audit save         allow the recorded hosts
                clam audit save <name>  the same, saved as a profile other clams can use
                clam audit clear        forget the recorded hosts
                clam --audit-network    a shell with audit on, for this session only
                """)
        }
    }

    /// Recorded hosts that the clam's settings and profiles don't allow yet.
    func waitingHosts(_ auditFile: AuditFile, allowed domains: [String]) throws -> [(host: String, requests: Int)] {
        let allowed = try domains.map(HostPattern.init)
        return try auditFile.hosts().filter { recorded in !allowed.contains { $0.matches(recorded.host) } }
    }
}
