import CryptoKit
import Foundation

struct SignError: Error, CustomStringConvertible {
    let description: String
}

guard let encoded = ProcessInfo.processInfo.environment["CLAM_SIGNING_KEY"],
      let raw = Data(base64Encoded: encoded.trimmingCharacters(in: .whitespacesAndNewlines)) else {
    throw SignError(description: "CLAM_SIGNING_KEY is missing or not base64")
}
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
let releaseKeyFile = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "release-key")
let releaseKey = try String(contentsOf: releaseKeyFile, encoding: .utf8)
guard releaseKey.split(separator: "\n").last == Substring(key.publicKey.rawRepresentation.base64EncodedString()) else {
    throw SignError(description: "CLAM_SIGNING_KEY isn't the key in .github/release-key. Sign a new release-key with the root key first.")
}
for path in CommandLine.arguments.dropFirst() {
    try key.signature(for: Data(contentsOf: URL(filePath: path))).write(to: URL(filePath: path + ".sig"))
}
