import Foundation

enum TerminalError: Error, CustomStringConvertible {
    case editorFailed(String, Int32)

    var description: String {
        switch self {
        case .editorFailed(let editor, let status): "\(editor) exited with status \(status)"
        }
    }
}

/// The only place that prints, asks and opens your editor.
struct Terminal {
    /// Writes straight to stdout, so nothing waits in a buffer while a command in the clam prints.
    func say(_ text: String) {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }

    /// Prints the last line of a command that succeeded.
    func done(_ text: String) -> Int32 {
        say(text)
        return 0
    }

    func ask(_ question: String) -> String? {
        FileHandle.standardOutput.write(Data(question.utf8))
        return readLine()?.trimmingCharacters(in: .whitespaces)
    }

    /// The words of the answer. Nothing when input has ended.
    func askWords(_ question: String) -> [String] {
        guard let answer = ask(question) else {
            return []
        }
        return answer.split(separator: " ").map(String.init)
    }

    /// Opens `$EDITOR`, or vi when it isn't set, and waits for it to close.
    func openEditor(_ file: URL) throws {
        var command = ["vi"]
        if let editor = ProcessInfo.processInfo.environment["EDITOR"], !editor.isEmpty {
            command = editor.split(separator: " ").map(String.init)
        }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = command + [file.path(percentEncoded: false)]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw TerminalError.editorFailed(command.joined(separator: " "), process.terminationStatus)
        }
    }
}
