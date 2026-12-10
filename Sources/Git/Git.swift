import Foundation

public enum GitError: Error, CustomStringConvertible {
    case unreadableGitFile(URL)

    public var description: String {
        switch self {
        case .unreadableGitFile(let file): "\(file.path(percentEncoded: false)) has no gitdir line"
        }
    }
}

public enum GitWorktree {
    /// The main repo when the project is a linked worktree: its `.git` is a file naming `<main>/.git/worktrees/<name>`.
    public static func mainRepository(of project: URL) throws -> URL? {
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
        let gitDir = URL(filePath: String(line.dropFirst(prefix.count)), relativeTo: project).standardizedFileURL
        let worktrees = gitDir.deletingLastPathComponent()
        let mainGitDir = worktrees.deletingLastPathComponent()
        guard worktrees.lastPathComponent == "worktrees", mainGitDir.lastPathComponent == ".git" else {
            return nil
        }
        return mainGitDir.deletingLastPathComponent()
    }
}

public enum GitIdentity {
    /// Writes your `user.name` and `user.email` to `.gitconfig` in the clam's home.
    public static func copy(into home: URL) throws {
        var lines = ["[user]"]
        for key in ["name", "email"] {
            if let value = try globalValue("user.\(key)") {
                lines.append("\t\(key) = \(value)")
            }
        }
        guard lines.count > 1 else {
            return
        }
        try (lines.joined(separator: "\n") + "\n").write(to: home.appending(path: ".gitconfig"), atomically: true, encoding: .utf8)
    }

    static func globalValue(_ key: String) throws -> String? {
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
