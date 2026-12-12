import Foundation
import Testing
@testable import Tools

struct ToolsTests {
    @Test func findsBuiltInFoundAndMissingTools() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "clam-tools-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let program = folder.appending(path: "mytool")
        try "#!/bin/sh\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path())
        let finder = ToolFinder(searchPath: [folder, URL(filePath: "/usr/bin")])
        #expect(try finder.find("git") == .builtIn)
        #expect(try finder.find("mytool") == .found(program))
        #expect(try finder.find("no-such-tool") == .notFound)
        #expect(try finder.find("../mytool") == .notFound)
        let paths = try ToolFiles.readPaths(for: program).map { $0.path() }
        #expect(paths == [program.path(), program.deletingLastPathComponent().path()])
    }

    @Test func readsTheLibrariesOutsideTheSystem() {
        let output = """
            /opt/homebrew/bin/node:
            \t/opt/homebrew/opt/icu4c/lib/libicui18n.78.dylib (compatibility version 78.0.0, current version 78.1.0)
            \t@rpath/libnode.dylib (compatibility version 0.0.0)
            \t/usr/lib/libc++.1.dylib (compatibility version 1.0.0, current version 1900.180.0)
            \t/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation (compatibility version 150.0.0)
            """
        #expect(ToolFiles.parseLibraries(output) == [URL(filePath: "/opt/homebrew/opt/icu4c/lib/libicui18n.78.dylib")])
    }

    @Test func installFolderSkipsBinAndLibOnlyForLinks() {
        let keg = URL(filePath: "/opt/homebrew/Cellar/node/26/bin/node")
        #expect(ToolFiles.installFolder(of: keg, linkedFrom: URL(filePath: "/opt/homebrew/bin/node")).path() == "/opt/homebrew/Cellar/node/26/")
        let local = URL(filePath: "/usr/local/bin/tool")
        #expect(ToolFiles.installFolder(of: local, linkedFrom: local).path() == "/usr/local/bin/")
    }

    @Test func linksExactlyTheTools() throws {
        let bin = FileManager.default.temporaryDirectory.appending(path: "clam-bin-\(UUID())")
        try ToolLinks.sync(["a": URL(filePath: "/bin/ls"), "b": URL(filePath: "/bin/cat")], in: bin)
        try ToolLinks.sync(["a": URL(filePath: "/bin/echo")], in: bin)
        #expect(try FileManager.default.contentsOfDirectory(atPath: bin.path()) == ["a"])
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: bin.appending(path: "a").path()) == "/bin/echo")
    }

    @Test func leavesMatchingLinksAlone() throws {
        let bin = FileManager.default.temporaryDirectory.appending(path: "clam-bin-\(UUID())")
        let tools = ["a": URL(filePath: "/bin/ls")]
        try ToolLinks.sync(tools, in: bin)
        let before = try FileManager.default.attributesOfItem(atPath: bin.appending(path: "a").path())[.systemFileNumber] as? Int
        try ToolLinks.sync(tools, in: bin)
        let after = try FileManager.default.attributesOfItem(atPath: bin.appending(path: "a").path())[.systemFileNumber] as? Int
        #expect(before != nil && before == after)
    }

    @Test func startsTogetherOnceLinked() async throws {
        let bin = FileManager.default.temporaryDirectory.appending(path: "clam-bin-\(UUID())")
        let tools = ["a": URL(filePath: "/bin/ls"), "b": URL(filePath: "/bin/cat")]
        try ToolLinks.sync(tools, in: bin)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask { try ToolLinks.sync(tools, in: bin) }
            }
            try await group.waitForAll()
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: bin.path()).sorted() == ["a", "b"])
    }
}
