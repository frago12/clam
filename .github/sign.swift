import CryptoKit
import Foundation

guard let encoded = ProcessInfo.processInfo.environment["CLAM_SIGNING_KEY"],
      let raw = Data(base64Encoded: encoded.trimmingCharacters(in: .whitespacesAndNewlines)) else {
    print("CLAM_SIGNING_KEY is missing or not base64")
    exit(1)
}
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
for path in CommandLine.arguments.dropFirst() {
    try key.signature(for: Data(contentsOf: URL(filePath: path))).write(to: URL(filePath: path + ".sig"))
}
