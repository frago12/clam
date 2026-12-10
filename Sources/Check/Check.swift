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
        var probes: [Probe] = [
            Probe("can write to the project", expect: true, ["/usr/bin/touch", scratch.appending(path: "file").path(percentEncoded: false)]),
            Probe("can write to its private home", expect: true, ["/usr/bin/touch", homeFile.path(percentEncoded: false)]),
            Probe("can't reach its own settings", expect: false, ["/bin/cat", settings.path(percentEncoded: false)]),
            Probe("can't write to .git/hooks", expect: false, ["/usr/bin/touch", dotGit.appending(path: "hooks/post-checkout").path(percentEncoded: false)]),
            Probe("can't write to .git/config", expect: false, ["/usr/bin/touch", dotGit.appending(path: "config").path(percentEncoded: false)]),
            Probe("can't rename .git", expect: false, ["/bin/mv", dotGit.path(percentEncoded: false), scratch.appending(path: "moved").path(percentEncoded: false)]),
            Probe("can't list your home folder", expect: false, ["/bin/ls", home.path(percentEncoded: false)]),
            Probe("can't read Keychain files", expect: false, ["/bin/ls", home.appending(path: "Library/Keychains").path(percentEncoded: false)]),
            Probe("can't read ~/.ssh", expect: false, ["/bin/ls", home.appending(path: ".ssh").path(percentEncoded: false)]),
            Probe("can't write to /tmp", expect: false, ["/usr/bin/touch", "/tmp/clam-check-\(UUID().uuidString)"]),
            Probe(
                "can't read other programs' arguments",
                expect: false,
                ["/usr/bin/python3", probeScript.path(percentEncoded: false), String(getpid())],
            ),
        ]
        if let host = policy.domains.first(where: { !$0.hasPrefix("*.") }) {
            probes.append(Probe("can reach \(host) through the proxy", expect: true, curl("https://\(host)")))
            probes.append(Probe("can't connect without the proxy", expect: false, curl("https://\(host)") + ["--noproxy", "*"]))
        }
        if try !policy.domains.map(HostPattern.init).contains(where: { $0.matches("example.com") }) {
            probes.append(Probe("can't reach example.com", expect: false, curl("https://example.com")))
        }
        var results: [CheckResult] = []
        for probe in probes {
            let succeeded = try await session.run(probe.command, network: .allowlist, output: .discarded) == 0
            results.append(CheckResult(name: probe.name, passed: succeeded == probe.expect))
        }
        return results
    }

    static func remove(_ files: [URL]) throws {
        for file in files where FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: file)
        }
    }

    struct Probe {
        let name: String
        let expect: Bool
        let command: [String]

        init(_ name: String, expect: Bool, _ command: [String]) {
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
        import ctypes, sys
        libc = ctypes.CDLL(None)
        mib = (ctypes.c_int * 3)(1, 49, int(sys.argv[1]))
        size = ctypes.c_size_t(65536)
        buffer = ctypes.create_string_buffer(65536)
        sys.exit(0 if libc.sysctl(mib, 3, buffer, ctypes.byref(size), None, 0) == 0 and size.value > 0 else 1)

        """
}
