import Foundation
import Policy
import ProxyContract
import Session

public struct CheckResult: Sendable {
    public let name: String
    public let passed: Bool
}

/// Small probes run inside the clam. Each one either must succeed or must be refused.
public enum WallCheck {
    public static func run(in session: ClamSession, settings: URL) async throws -> [CheckResult] {
        let policy = session.policy
        let scratch = policy.project.appending(path: ".clam-check-\(UUID().uuidString)")
        let dotGit = scratch.appending(path: ".git")
        try FileManager.default.createDirectory(at: dotGit.appending(path: "hooks"), withIntermediateDirectories: true)
        try Data().write(to: dotGit.appending(path: "config"))
        let probeScript = policy.home.appending(path: ".clam-check.py")
        try procargsProbe.write(to: probeScript, atomically: true, encoding: .utf8)
        let homeFile = policy.home.appending(path: ".clam-check")
        let leftovers = [scratch, probeScript, homeFile]
        do {
            let results = try await runProbes(in: session, settings: settings, scratch: scratch, probeScript: probeScript, homeFile: homeFile)
            try remove(leftovers)
            return results
        } catch {
            try remove(leftovers)
            throw error
        }
    }

    static func runProbes(
        in session: ClamSession,
        settings: URL,
        scratch: URL,
        probeScript: URL,
        homeFile: URL,
    ) async throws -> [CheckResult] {
        let policy = session.policy
        let dotGit = scratch.appending(path: ".git")
        let home = policy.userHome
        let refusedProxy: Int32 = 56
        let couldNotConnect: Int32 = 7
        var probes: [Probe] = [
            Probe("can write to the project", expect: .succeeds, ["/usr/bin/touch", scratch.appending(path: "file").path(percentEncoded: false)]),
            Probe("can write to its private home", expect: .succeeds, ["/usr/bin/touch", homeFile.path(percentEncoded: false)]),
            Probe("can't reach its own settings", expect: .refused, ["/bin/cat", settings.path(percentEncoded: false)]),
            Probe("can't write to .git/hooks", expect: .refused, ["/usr/bin/touch", dotGit.appending(path: "hooks/post-checkout").path(percentEncoded: false)]),
            Probe("can't write to .git/config", expect: .refused, ["/usr/bin/touch", dotGit.appending(path: "config").path(percentEncoded: false)]),
            Probe("can't rename .git", expect: .refused, ["/bin/mv", dotGit.path(percentEncoded: false), scratch.appending(path: "moved").path(percentEncoded: false)]),
            Probe("can't list your home folder", expect: .refused, ["/bin/ls", home.path(percentEncoded: false)]),
            Probe("can't write to /tmp", expect: .refused, ["/usr/bin/touch", "/tmp/clam-check-\(UUID().uuidString)"]),
            Probe(
                "can't read other programs' arguments",
                expect: .refused,
                ["/usr/bin/python3", probeScript.path(percentEncoded: false), String(getpid())],
            ),
        ]
        for (name, folder) in [("Keychain files", "Library/Keychains"), ("~/.ssh", ".ssh")] {
            let path = home.appending(path: folder).path(percentEncoded: false)
            if FileManager.default.fileExists(atPath: path) {
                probes.append(Probe("can't read \(name)", expect: .refused, ["/bin/ls", path]))
            }
        }
        if let host = policy.domains.first(where: { !$0.hasPrefix("*.") }) {
            probes.append(Probe("can reach \(host) through the proxy", expect: .succeeds, curl("https://\(host)")))
            probes.append(Probe("can't connect without the proxy", expect: .exits(couldNotConnect), curl("https://1.1.1.1") + ["--noproxy", "*"]))
        }
        if try !policy.domains.map(HostPattern.init).contains(where: { $0.matches("example.com") }) {
            probes.append(Probe("can't reach example.com", expect: .exits(refusedProxy), curl("https://example.com")))
        }
        var results: [CheckResult] = []
        for probe in probes {
            let output = Pipe()
            let status = try await session.run(probe.command, network: .allowlist, output: .captured(output))
            let text = String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
            results.append(CheckResult(name: probe.name, passed: probe.expect.isMet(status: status, output: text)))
        }
        return results
    }

    static func remove(_ files: [URL]) throws {
        for file in files where FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// A wall passes only when the sandbox itself says no, not when the target is missing.
    enum Expectation {
        case succeeds
        case refused
        case exits(Int32)

        func isMet(status: Int32, output: String) -> Bool {
            switch self {
            case .succeeds: status == 0
            case .refused: status != 0 && output.contains("Operation not permitted")
            case .exits(let expected): status == expected
            }
        }
    }

    struct Probe {
        let name: String
        let expect: Expectation
        let command: [String]

        init(_ name: String, expect: Expectation, _ command: [String]) {
            self.name = name
            self.expect = expect
            self.command = command
        }
    }

    static func curl(_ url: String) -> [String] {
        ["/usr/bin/curl", "--silent", "--output", "/dev/null", "--max-time", "10", url]
    }

    /// Exits 0 only when it can read the arguments of the process whose id it is given.
    static let procargsProbe = """
        import ctypes, errno, os, sys
        libc = ctypes.CDLL(None, use_errno=True)
        mib = (ctypes.c_int * 3)(1, 49, int(sys.argv[1]))
        size = ctypes.c_size_t(65536)
        buffer = ctypes.create_string_buffer(65536)
        if libc.sysctl(mib, 3, buffer, ctypes.byref(size), None, 0) == 0 and size.value > 0:
            sys.exit(0)
        if ctypes.get_errno() == errno.EPERM:
            os.write(2, os.strerror(errno.EPERM).encode())
        sys.exit(1)

        """
}
