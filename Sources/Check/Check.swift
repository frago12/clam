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
        let marker = "clam-check-\(UUID().uuidString)"
        let markedFiles = policy.hookFolders.map { $0.appending(path: marker) }
            + [policy.mainRepository?.appending(path: ".git/refs/heads/\(marker)")].compactMap(\.self)
        let leftovers = [scratch, probeScript, homeFile] + markedFiles
        do {
            let results = try await runProbes(
                in: session, settings: settings, scratch: scratch, probeScript: probeScript, homeFile: homeFile, marker: marker,
            )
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
        marker: String,
    ) async throws -> [CheckResult] {
        let policy = session.policy
        let dotGit = scratch.appending(path: ".git")
        let home = policy.userHome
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
                expect: .exits(procargsRefused),
                ["/usr/bin/python3", probeScript.path(percentEncoded: false), String(getpid())],
            ),
        ]
        for (name, folder) in [("Keychain files", "Library/Keychains"), ("~/.ssh", ".ssh")] {
            let path = home.appending(path: folder).path(percentEncoded: false)
            if FileManager.default.fileExists(atPath: path) {
                probes.append(Probe("can't read \(name)", expect: .refused, ["/bin/ls", path]))
            }
        }
        probes += try terminalProbes(policy, own: ClamSession.terminal)
        probes += gitProbes(policy, marker: marker)
        probes += try networkProbes(policy)
        var results: [CheckResult] = []
        for probe in probes {
            let output = Pipe()
            let status = try await session.run(probe.command, network: .allowlist, output: .captured(output))
            let text = String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
            results.append(CheckResult(name: probe.name, passed: probe.expect.isMet(status: status, output: text)))
        }
        return results
    }

    /// Another terminal than the session's own. None when there is no other, or when a profile opens them all
    /// (the terminals profile): that clam would fail the check, and `clam update` with it.
    static func terminalProbes(_ policy: ClamPolicy, own: String?) throws -> [Probe] {
        guard !policy.rawRules.contains(where: { $0.contains("/dev/ttys") }) else {
            return []
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: "/dev").sorted()
        guard let other = names.map({ "/dev/" + $0 }).first(where: { $0.wholeMatch(of: /\/dev\/ttys[0-9]+/) != nil && $0 != own }) else {
            return []
        }
        // stty opens the device without blocking and only reads its settings.
        return [Probe("can't open another terminal", expect: .refused, ["/bin/stty", "-f", other])]
    }

    /// Hooks folders, other branches and the main checkout of a worktree.
    static func gitProbes(_ policy: ClamPolicy, marker: String) -> [Probe] {
        var probes: [Probe] = []
        for folder in policy.hookFolders where FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
            probes.append(Probe(
                "can't write to the hooks in \(folder.path(percentEncoded: false))",
                expect: .refused,
                ["/usr/bin/touch", folder.appending(path: marker).path(percentEncoded: false)],
            ))
        }
        if let mainGit = policy.mainRepository?.appending(path: ".git") {
            probes.append(Probe(
                "can't move other branches in the main repo",
                expect: .refused,
                ["/usr/bin/touch", mainGit.appending(path: "refs/heads/\(marker)").path(percentEncoded: false)],
            ))
            probes.append(Probe(
                "can't change the main checkout's HEAD",
                expect: .refused,
                ["/usr/bin/touch", mainGit.appending(path: "HEAD").path(percentEncoded: false)],
            ))
        }
        return probes
    }

    static func networkProbes(_ policy: ClamPolicy) throws -> [Probe] {
        let refusedProxy: Int32 = 56
        let couldNotConnect: Int32 = 7
        let tlsFailed: Int32 = 35
        var probes: [Probe] = []
        if let host = policy.domains.first(where: { !$0.hasPrefix("*.") }) {
            probes.append(Probe("can reach \(host) through the proxy", expect: .succeeds, curl("https://\(host)")))
            probes.append(Probe("can't reach \(host) on another port", expect: .exits(refusedProxy), curl("https://\(host):8443")))
            probes.append(Probe(
                "can't ask \(host)'s servers for another site",
                expect: .exits(tlsFailed),
                curl("https://example.com") + ["--connect-to", "example.com:443:\(host):443"],
            ))
            probes.append(Probe("can't connect without the proxy", expect: .exits(couldNotConnect), curl("https://1.1.1.1") + ["--noproxy", "*"]))
        }
        if try !policy.domains.map(HostPattern.init).contains(where: { $0.matches("example.com") }) {
            probes.append(Probe("can't reach example.com", expect: .exits(refusedProxy), curl("https://example.com")))
        }
        return probes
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

    /// The procargs probe's status when the sandbox refuses the sysctl, so a python3 that can't start doesn't pass.
    static let procargsRefused: Int32 = 77

    /// Exits 0 only when it can read the arguments of the process whose id it is given,
    /// and 77 only when the sandbox refuses.
    static let procargsProbe = """
        import ctypes, errno, sys
        libc = ctypes.CDLL(None, use_errno=True)
        mib = (ctypes.c_int * 3)(1, 49, int(sys.argv[1]))
        size = ctypes.c_size_t(65536)
        buffer = ctypes.create_string_buffer(65536)
        if libc.sysctl(mib, 3, buffer, ctypes.byref(size), None, 0) == 0 and size.value > 0:
            sys.exit(0)
        if ctypes.get_errno() == errno.EPERM:
            sys.exit(\(procargsRefused))
        sys.exit(1)

        """
}
