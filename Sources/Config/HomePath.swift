import Foundation

public enum HomePath {
    /// Whether `path` is `folder` itself or inside it. Both are normalized paths.
    public static func contains(_ folder: String, _ path: String) -> Bool {
        path == folder || folder == "/" || path.hasPrefix(folder + "/")
    }

    public static func expand(_ path: String, home: URL) -> URL {
        if path == "~" {
            return home
        }
        if path.hasPrefix("~/") {
            return home.appending(path: String(path.dropFirst(2))).standardizedFileURL
        }
        return URL(filePath: path).standardizedFileURL
    }

    public static func abbreviate(_ url: URL, home: URL) -> String {
        let path = normalized(url)
        let homePath = normalized(home)
        if path == homePath {
            return "~"
        }
        if contains(homePath, path) {
            return "~/" + path.dropFirst(homePath.count + 1)
        }
        return path
    }

    /// One spelling per folder: no trailing slash, no `..`, `/tmp` rather than `/private/tmp`.
    public static func normalized(_ url: URL) -> String {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
