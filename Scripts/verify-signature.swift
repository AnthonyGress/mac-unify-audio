// Checks an update signature the way the app will, with its public key.
// Usage: swift verify-signature.swift <public key> <signature> <file>
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4,
      let keyData = Data(base64Encoded: arguments[1]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
      let signature = Data(base64Encoded: arguments[2]),
      let file = try? Data(contentsOf: URL(fileURLWithPath: arguments[3])),
      key.isValidSignature(signature, for: file)
else { exit(1) }
