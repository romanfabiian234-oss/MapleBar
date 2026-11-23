import CryptoKit
import Darwin
import Foundation

enum KeyError: Error { case unsafeFile, invalidCommand, writeFailed }

func readKey(_ path: String) throws -> Curve25519.Signing.PrivateKey {
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW)
    guard descriptor >= 0 else { throw KeyError.unsafeFile }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    var attributes = stat()
    guard fstat(descriptor, &attributes) == 0,
          attributes.st_uid == geteuid(), attributes.st_mode & 0o077 == 0,
          attributes.st_mode & S_IFMT == S_IFREG, attributes.st_size <= 256,
          let encoded = try String(data: handle.readToEnd() ?? Data(), encoding: .utf8),
          let data = Data(base64Encoded: encoded.trimmingCharacters(in: .whitespacesAndNewlines)),
          data.count == 32 else { throw KeyError.unsafeFile }
    return try Curve25519.Signing.PrivateKey(rawRepresentation: data)
}

func main() throws {
    if CommandLine.arguments.count == 2, CommandLine.arguments[1] == "thermal" {
        print(ProcessInfo.processInfo.thermalState.rawValue)
        return
    }
    guard CommandLine.arguments.count == 3,
          ["generate", "public"].contains(CommandLine.arguments[1]) else { throw KeyError.invalidCommand }
    let path = CommandLine.arguments[2]
    if CommandLine.arguments[1] == "generate", !FileManager.default.fileExists(atPath: path) {
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attributes = try FileManager.default.attributesOfItem(atPath: parent.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid(),
              (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700 else { throw KeyError.unsafeFile }
        let key = Curve25519.Signing.PrivateKey()
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw KeyError.writeFailed }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: Data((key.rawRepresentation.base64EncodedString() + "\n").utf8))
        try handle.synchronize()
        try handle.close()
    }
    // The private seed is never printed or passed as a command-line value.
    try print(readKey(path).publicKey.rawRepresentation.base64EncodedString())
}

do { try main() } catch {
    fputs("MapleBar signing key operation failed; check ownership and permissions.\n", stderr)
    exit(1)
}
