import Foundation

public enum GitError: Error, CustomStringConvertible {
    case unreadableGitFile(URL)
    case couldNotSet(String, URL)

    public var description: String {
        switch self {
        case .unreadableGitFile(let file): "\(file.path(percentEncoded: false)) has no gitdir line"
        case .couldNotSet(let key, let file): "git couldn't set \(key) in \(file.path(percentEncoded: false))"
        }
    }
}

/// A linked worktree: its `.git` is a file naming `<main>/.git/worktrees/<name>`.
public struct GitWorktree: Equatable, Sendable {
    public let mainRepository: URL
    /// The worktree's folder under `<main>/.git/worktrees`.
    public let name: String
    /// The branch checked out in it, nil when its HEAD is detached.
    public let branch: String?

    public static func find(in project: URL) throws -> GitWorktree? {
        let dotGit = project.appending(path: ".git")
        guard FileManager.default.fileExists(atPath: dotGit.path(percentEncoded: false)),
              try dotGit.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == false
        else {
            return nil
        }
        let text = try String(contentsOf: dotGit, encoding: .utf8)
        let prefix = "gitdir: "
        guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix(prefix) }) else {
            throw GitError.unreadableGitFile(dotGit)
        }
        let projectFolder = URL(filePath: project.path(percentEncoded: false), directoryHint: .isDirectory)
        let gitDir = URL(filePath: String(line.dropFirst(prefix.count)), relativeTo: projectFolder).standardizedFileURL
        let worktrees = gitDir.deletingLastPathComponent()
        let mainGitDir = worktrees.deletingLastPathComponent()
        guard worktrees.lastPathComponent == "worktrees", mainGitDir.lastPathComponent == ".git" else {
            return nil
        }
        return GitWorktree(
            mainRepository: mainGitDir.deletingLastPathComponent(),
            name: gitDir.lastPathComponent,
            branch: try branch(in: gitDir),
        )
    }

    static func branch(in gitDir: URL) throws -> String? {
        let head = try String(contentsOf: gitDir.appending(path: "HEAD"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "ref: refs/heads/"
        return head.hasPrefix(prefix) ? String(head.dropFirst(prefix.count)) : nil
    }
}

public enum GitHooks {
    /// The folder whose hooks git runs for the repo at `folder`, as git itself works it out: `core.hooksPath` or `.git/hooks`.
    /// Husky 9 sets `core.hooksPath` to `.husky/_`, whose scripts run the hooks in `.husky`, so that case returns `.husky`.
    /// Nil when `folder` isn't in a git repo.
    public static func folder(of folder: URL) throws -> URL? {
        let git = Process()
        git.executableURL = URL(filePath: "/usr/bin/git")
        git.arguments = ["-C", folder.path(percentEncoded: false), "rev-parse", "--path-format=absolute", "--git-path", "hooks"]
        let output = Pipe()
        git.standardOutput = output
        git.standardError = FileHandle.nullDevice
        try git.run()
        let data = try output.fileHandleForReading.readToEnd()
        git.waitUntilExit()
        guard git.terminationStatus == 0, let data else {
            return nil
        }
        let hooks = URL(filePath: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)).standardizedFileURL
        return hooks.lastPathComponent == "_" ? hooks.deletingLastPathComponent() : hooks
    }
}

public enum GitIdentity {
    /// Sets your `user.name` and `user.email` in `.gitconfig` in the clam's home. git does the quoting,
    /// and every other setting there, such as the credential helper from `gh auth setup-git`, stays.
    public static func copy(into home: URL) throws {
        let file = home.appending(path: ".gitconfig")
        for key in ["user.name", "user.email"] {
            guard let value = try globalValue(key) else {
                continue
            }
            let git = Process()
            git.executableURL = URL(filePath: "/usr/bin/git")
            git.arguments = ["config", "--file", file.path(percentEncoded: false), key, value]
            try git.run()
            git.waitUntilExit()
            guard git.terminationStatus == 0 else {
                throw GitError.couldNotSet(key, file)
            }
        }
    }

    private static func globalValue(_ key: String) throws -> String? {
        let git = Process()
        git.executableURL = URL(filePath: "/usr/bin/git")
        git.arguments = ["config", "--global", "--get", key]
        let output = Pipe()
        git.standardOutput = output
        try git.run()
        let data = try output.fileHandleForReading.readToEnd()
        git.waitUntilExit()
        guard git.terminationStatus == 0, let data else {
            return nil
        }
        let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
