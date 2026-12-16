import Foundation
import Policy
import ProxyContract
import Seatbelt

public enum SessionError: Error, CustomStringConvertible {
    case badSecret(line: Int)
    case proxyStopped(Int32)

    public var description: String {
        switch self {
        case .badSecret(let line): "line \(line) of env isn't NAME=value. Fix it with `clam env`"
        case .proxyStopped(let status): "the proxy stopped (status \(status)), so clam stopped the command"
        }
    }
}

/// Runs commands inside one clam, each with its own proxy.
public struct ClamSession: Sendable {
    public let policy: ClamPolicy
    let secrets: URL
    let proxyLog: URL
    let audit: URL
    let executable: URL
    let baseRules: URL

    public init(policy: ClamPolicy, secrets: URL, proxyLog: URL, audit: URL, executable: URL, baseRules: URL) {
        self.policy = policy
        self.secrets = secrets
        self.proxyLog = proxyLog
        self.audit = audit
        self.executable = executable
        self.baseRules = baseRules
    }

    /// Returns the command's exit status. The proxy stops when this returns or throws,
    /// and the command stops if the proxy dies first.
    public func run(_ command: [String], network: ProxyMode, output: SandboxOutput = .terminal) async throws -> Int32 {
        try FileManager.default.createDirectory(at: temporaryFolder, withIntermediateDirectories: true)
        let launch = ProxyLaunch(
            allow: try policy.domains.map(HostPattern.init),
            mode: network,
            log: proxyLog,
            audit: audit,
        )
        let proxyRules = try SeatbeltRules.forProxy(executable: executable, writing: [proxyLog, audit])
        let proxyCommand = [executable.path(percentEncoded: false), ProxyLaunch.subcommand] + launch.arguments
        let secrets = try readSecrets()
        let portOutput = Pipe()
        return try await withThrowingTaskGroup(of: Exit.self) { group in
            group.addTask {
                .proxy(try await Sandbox.run(proxyCommand, rules: proxyRules, environment: [:], output: .pipe(portOutput)))
            }
            let port = try await ProxyLaunch.readPort(from: portOutput.fileHandleForReading)
            let rules = try SeatbeltRules.forClam(policy, proxyPort: port, base: baseRules, terminal: Self.terminal)
            let environment = environment(network: network, proxyPort: port).merging(secrets) { _, secret in secret }
            group.addTask {
                .command(try await Sandbox.run(command, rules: rules, environment: environment, output: output))
            }
            let first = try await group.next()
            group.cancelAll()
            switch first {
            case .command(let status): return status
            case .proxy(let status): throw SessionError.proxyStopped(status)
            case nil: throw SessionError.proxyStopped(-1)
            }
        }
    }

    enum Exit {
        case command(Int32)
        case proxy(Int32)
    }

    var temporaryFolder: URL { policy.home.appending(path: "tmp") }

    /// The terminal this session runs in: the first of stdin, stdout and stderr that is one,
    /// so `cat prompt | clam -- agent` still gets the terminal on stdout.
    public static var terminal: String? {
        for descriptor in [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO] {
            if let name = unsafe ttyname(descriptor) {
                return unsafe String(cString: name)
            }
        }
        return nil
    }

    /// Built from nothing: the clam's home and PATH, the proxy, a few terminal settings and the secrets in `env`.
    func environment(network: ProxyMode, proxyPort: Int) -> [String: String] {
        let outside = ProcessInfo.processInfo.environment
        let home = policy.home.path(percentEncoded: false)
        let tmp = temporaryFolder.path(percentEncoded: false)
        let name = policy.project.lastPathComponent
        var environment = [
            "HOME": home,
            "PATH": policy.pathVariable,
            "SHELL": "/bin/zsh",
            "TMPDIR": tmp,
            "CLAUDE_CODE_TMPDIR": tmp,
            "xcrun_db": tmp + "/xcrun_db",
            "NODE_USE_ENV_PROXY": "1",
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
            "CLAM": network == .audit ? "\(name) audit" : name,
        ]
        for name in ["HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "https_proxy", "http_proxy", "all_proxy"] {
            environment[name] = "http://127.0.0.1:\(proxyPort)"
        }
        for name in ["NO_PROXY", "no_proxy"] {
            environment[name] = "localhost,127.0.0.1,::1"
        }
        for name in ["TERM", "COLORTERM", "LANG", "LC_ALL", "USER", "LOGNAME"] {
            environment[name] = outside[name]
        }
        return environment
    }

    /// `env`: one NAME=value per line. Blank lines and lines starting with # are skipped.
    func readSecrets() throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: secrets.path(percentEncoded: false)) else {
            return [:]
        }
        var found: [String: String] = [:]
        let lines = try String(contentsOf: secrets, encoding: .utf8).components(separatedBy: .newlines)
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }
            guard let equals = trimmed.firstIndex(of: "="),
                  trimmed[..<equals].wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) != nil
            else {
                throw SessionError.badSecret(line: index + 1)
            }
            found[String(trimmed[..<equals])] = String(trimmed[trimmed.index(after: equals)...])
        }
        return found
    }
}
