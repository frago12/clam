// The root key signs `.github/release-key`, which names the key CI signs releases with.
// Keep the root key offline. Run this on your Mac, never in CI:
//   swift .github/root-key.swift new <file>      writes a new private key to <file>, prints its public key
//   swift .github/root-key.swift sign <file> <generation> <release public key>
//                                                writes .github/release-key and .github/release-key.sig
import CryptoKit
import Foundation

struct RootKeyError: Error, CustomStringConvertible {
    let description: String
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch (arguments.first, arguments.count) {
case ("new", 2):
    let file = arguments[1]
    guard !FileManager.default.fileExists(atPath: file) else {
        throw RootKeyError(description: "\(file) exists; pick a new file so an existing root key isn't overwritten")
    }
    let key = Curve25519.Signing.PrivateKey()
    let saved = FileManager.default.createFile(
        atPath: file,
        contents: Data(key.rawRepresentation.base64EncodedString().utf8),
        attributes: [.posixPermissions: 0o600],
    )
    guard saved else {
        throw RootKeyError(description: "couldn't write \(file)")
    }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case ("sign", 4):
    let encoded = try String(contentsOfFile: arguments[1], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let raw = Data(base64Encoded: encoded) else {
        throw RootKeyError(description: "\(arguments[1]) doesn't hold a base64 key")
    }
    let rootKey = try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    guard let generation = Int(arguments[2]), generation > 0 else {
        throw RootKeyError(description: "the generation must be a whole number above 0")
    }
    guard let releaseKey = Data(base64Encoded: arguments[3]),
          (try Curve25519.Signing.PublicKey(rawRepresentation: releaseKey)).rawRepresentation == releaseKey else {
        throw RootKeyError(description: "the release public key must be a base64 Curve25519 key")
    }
    let data = Data("\(generation)\n\(arguments[3])\n".utf8)
    let folder = URL(filePath: #filePath).deletingLastPathComponent()
    try data.write(to: folder.appending(path: "release-key"))
    try rootKey.signature(for: data).write(to: folder.appending(path: "release-key.sig"))
    print("Signed release key \(generation). Commit .github/release-key and .github/release-key.sig.")
default:
    throw RootKeyError(description: "usage: swift .github/root-key.swift new <file> | sign <file> <generation> <release public key>")
}
