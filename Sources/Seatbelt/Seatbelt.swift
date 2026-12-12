import Foundation
import Policy

public enum SeatbeltError: Error, CustomStringConvertible {
    case unsafeText(String)
    case missingSandboxExec

    public var description: String {
        switch self {
        case .unsafeText(let text): "clam can't put \(text) into a rule: it holds a quote, a backslash or a line break"
        case .missingSandboxExec: "/usr/bin/sandbox-exec is missing, so clam can't sandbox anything and won't start"
        }
    }
}

public struct SeatbeltRules: Sendable {
    public let text: String

    /// `terminal` is the session's own terminal device, such as `/dev/ttys007`; no other terminal opens.
    public static func forClam(_ policy: ClamPolicy, proxyPort: Int, base: URL, terminal: String?) throws -> SeatbeltRules {
        var rules = [try String(contentsOf: base, encoding: .utf8)]
        if let terminal {
            rules.append(";; this session's terminal")
            rules.append("(allow file-read* file-write* file-ioctl (literal \(try string(terminal))))")
        }
        rules.append(";; folders")
        for folder in policy.writable {
            rules.append("(allow file-read* file-write* (subpath \(try string(folder))))")
        }
        // A readable path that is a link, like `~/.local/bin/claude`, also needs the link itself.
        var readRules: Set<String> = []
        for folder in policy.readable {
            let real = realPath(folder)
            let link = realPath(folder.deletingLastPathComponent()) + "/" + folder.lastPathComponent
            var folderRules = ["(allow file-read* (subpath \(try string(real))))"]
            if link != real {
                folderRules.append("(allow file-read* (literal \(try string(link))))")
            }
            rules += folderRules.filter { readRules.insert($0).inserted }
        }
        rules.append(";; services")
        for service in policy.services {
            rules.append("(allow mach-lookup (global-name \(try string(service))))")
        }
        rules.append(";; network: only the proxy and the ports in \"ports\"")
        rules.append("(allow network-outbound (remote ip \"localhost:\(proxyPort)\"))")
        for port in policy.ports {
            rules.append("(allow network-bind (local ip \"localhost:\(port)\"))")
            rules.append("(allow network-inbound (local ip \"localhost:\(port)\"))")
            rules.append("(allow network-outbound (remote ip \"localhost:\(port)\"))")
        }
        rules.append(";; profile rules")
        rules += policy.rawRules
        rules.append(";; protections: these come last, so nothing above can open them again")
        for repository in policy.repositories {
            rules += try gitDenies(below: repository)
        }
        for folder in policy.hookFolders {
            rules += try hookDenies(folder, writable: policy.writable)
        }
        rules.append("""
            (deny file-read-data file-read-xattr file-write*
              (require-all (subpath \(try string(policy.clamRoot)))
                (require-not (subpath \(try string(policy.home))))
                (require-not (subpath \(try string(policy.bin))))))
            """)
        return SeatbeltRules(text: rules.joined(separator: "\n") + "\n")
    }

    /// The proxy may use the network and write its two log files, and nothing else.
    public static func forProxy(executable: URL, writing logs: [URL]) throws -> SeatbeltRules {
        let logRules = try logs.map { "(allow file-read* file-write* (literal \(try string($0))))" }
        let text = """
            (version 1)
            (deny default (with message "clam-proxy"))
            (allow process-exec (literal \(try string(executable))))
            (allow file-read-metadata)
            (allow file-read*
              (literal "/")
              (subpath "/usr/lib")
              (subpath "/usr/share")
              (subpath "/System")
              (subpath "/private/etc")
              (subpath "/private/var/db/timezone")
              (literal "/dev/urandom")
              (literal "/dev/random")
              (literal "/dev/null")
              (subpath \(try string(URL(filePath: realPath(executable)).deletingLastPathComponent()))))
            (allow file-write-data (literal "/dev/null"))
            (allow sysctl-read)
            (allow mach-lookup
              (global-name "com.apple.dnssd.service")
              (global-name "com.apple.SystemConfiguration.configd")
              (global-name "com.apple.SystemConfiguration.DNSConfiguration")
              (global-name "com.apple.networkd")
              (global-name "com.apple.nehelper")
              (global-name "com.apple.logd")
              (global-name "com.apple.system.logger")
              (global-name "com.apple.system.notification_center"))
            (allow system-socket)
            (allow network*)
            \(logRules.joined(separator: "\n"))

            """
        return SeatbeltRules(text: text)
    }

    /// Nothing planted in `.git` may run later on your Mac: hooks, config, commondir, in submodules and worktrees too,
    /// and `.git` itself can't be renamed, replaced or linked around these rules.
    static func gitDenies(below folder: URL) throws -> [String] {
        let prefix = "^" + NSRegularExpression.escapedPattern(for: try checked(realPath(folder))) + "/(.*/)?\\.git"
        return [
            "(deny file-write* (regex #\"\(prefix)/(modules/.+/|worktrees/[^/]+/)?(hooks|config|commondir|config\\.worktree)(/.*)?$\"))",
            "(deny file-write* (regex #\"\(prefix)$\"))",
            "(deny file-write* (regex #\"\(prefix)/(modules|worktrees)(/[^/]+)?$\"))",
        ]
    }

    /// A hooks folder outside `.git`, such as `.husky`, and each folder above it inside the clam's folders,
    /// so it can't be moved aside and replaced.
    static func hookDenies(_ folder: URL, writable: [URL]) throws -> [String] {
        let roots = writable.map(realPath)
        var rules = ["(deny file-write* (subpath \(try string(folder))))"]
        var parent = (realPath(folder) as NSString).deletingLastPathComponent
        while roots.contains(where: { parent.hasPrefix($0 + "/") }) {
            rules.append("(deny file-write* (literal \(try string(parent))))")
            parent = (parent as NSString).deletingLastPathComponent
        }
        return rules
    }

    static func string(_ url: URL) throws -> String {
        try string(realPath(url))
    }

    /// Seatbelt matches the path a write lands on after links are followed, such as `/private/tmp` for `/tmp`.
    /// For a path that doesn't exist yet, such as a lock file, the links in the part that exists are followed.
    static func realPath(_ url: URL) -> String {
        let written = url.standardizedFileURL.path(percentEncoded: false)
        let path = written.count > 1 && written.hasSuffix("/") ? String(written.dropLast()) : written
        if let resolved = unsafe realpath(path, nil) {
            defer { unsafe free(resolved) }
            return unsafe String(cString: resolved)
        }
        let parent = url.standardizedFileURL.deletingLastPathComponent()
        guard parent.path(percentEncoded: false) != "/" else {
            return path
        }
        return realPath(parent) + "/" + url.lastPathComponent
    }

    static func string(_ text: String) throws -> String {
        "\"\(try checked(text))\""
    }

    static func checked(_ text: String) throws -> String {
        guard !text.contains(where: { $0 == "\"" || $0 == "\\" || $0.isNewline }) else {
            throw SeatbeltError.unsafeText(text)
        }
        return text
    }
}

/// Where a program's output goes.
public enum SandboxOutput: Sendable {
    case terminal
    case pipe(Pipe)
    /// Standard output and standard error into one pipe.
    case captured(Pipe)
    case discarded
}

public enum Sandbox {
    static let sandboxExec = URL(filePath: "/usr/bin/sandbox-exec")

    /// Runs one program under the rules and returns its exit status. Cancelling the task stops the program.
    /// A program writing to the terminal gets it while it runs, so an interactive shell works and Ctrl-C reaches it alone.
    public static func run(
        _ command: [String],
        rules: SeatbeltRules,
        environment: [String: String],
        output: SandboxOutput,
    ) async throws -> Int32 {
        guard FileManager.default.isExecutableFile(atPath: sandboxExec.path(percentEncoded: false)) else {
            throw SeatbeltError.missingSandboxExec
        }
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = sandboxExec
        process.arguments = ["-p", rules.text] + command
        process.environment = environment
        let foreground: Bool
        switch output {
        case .terminal:
            foreground = true
        case .pipe(let pipe):
            process.standardOutput = pipe
            foreground = false
        case .captured(let pipe):
            process.standardOutput = pipe
            process.standardError = pipe
            foreground = false
        case .discarded:
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            foreground = false
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { finished in
                    if foreground {
                        ForegroundTerminal.takeBack()
                    }
                    let status = finished.terminationStatus
                    continuation.resume(returning: finished.terminationReason == .uncaughtSignal ? 128 + status : status)
                }
                do {
                    try process.run()
                    if foreground {
                        ForegroundTerminal.handOver(to: process.processIdentifier)
                    }
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }
}

/// `Process` starts each program in a process group of its own, which a shell can't read the terminal from.
enum ForegroundTerminal {
    static func handOver(to group: pid_t) {
        guard isatty(STDIN_FILENO) == 1, tcgetpgrp(STDIN_FILENO) == getpgrp() else {
            return
        }
        tcsetpgrp(STDIN_FILENO, group)
        // A shell that read the terminal before this handover stopped itself; wake it.
        kill(-group, SIGCONT)
    }

    static func takeBack() {
        guard isatty(STDIN_FILENO) == 1 else {
            return
        }
        let previous = signal(SIGTTOU, SIG_IGN)
        tcsetpgrp(STDIN_FILENO, getpgrp())
        signal(SIGTTOU, previous)
    }
}
