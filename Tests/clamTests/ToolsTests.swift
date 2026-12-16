import Foundation
import Testing
@testable import Seatbelt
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

    /// Codex's standalone install: `~/.local/bin/codex` → `current/bin/codex`, and `current` → `releases/<version>`.
    @Test func opensEveryLinkOnTheWayToATool() throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "clam-links-\(UUID())")
        let release = base.appending(path: "releases/1.0")
        let program = release.appending(path: "bin/mytool")
        let current = base.appending(path: "current")
        let link = base.appending(path: "local-bin/mytool")
        for folder in [program.deletingLastPathComponent(), link.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try "#!/bin/sh\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: current.path(), withDestinationPath: "releases/1.0")
        try FileManager.default.createSymbolicLink(atPath: link.path(), withDestinationPath: "../current/bin/mytool")
        let realCurrent = SeatbeltRules.realPath(base) + "/current"
        #expect(try ToolFiles.links(toward: link).map { $0.path() } == [link.path(), realCurrent])
        #expect(try ToolFiles.links(toward: program).map { $0.path() } == [program.path()])
        let missing = base.appending(path: "missing")
        #expect(try ToolFiles.links(toward: missing) == [missing])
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
}
