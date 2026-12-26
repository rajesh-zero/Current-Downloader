import Foundation
import CryptoKit

let folder = URL.applicationSupportDirectory.appending(path:"Current Release Signing")
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
let path = folder.appending(path:"update.key")
if !FileManager.default.fileExists(atPath:path.path) {
    let fd = open(path.path,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,0o600)
    guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
    let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    try handle.write(contentsOf:Curve25519.Signing.PrivateKey().rawRepresentation)
    try handle.close()
}
let key = try Curve25519.Signing.PrivateKey(rawRepresentation:Data(contentsOf:path))
let pub = key.publicKey.rawRepresentation.base64EncodedString()
if CommandLine.arguments.count == 1 { print(pub); exit(0) }
guard CommandLine.arguments.count == 2,
      try String(contentsOfFile:"Sources/SignedUpdates.swift",encoding:.utf8).contains("\""+pub+"\"") else { throw CocoaError(.fileReadCorruptFile) }
let version = CommandLine.arguments[1]
let file = try FileHandle(forReadingFrom:URL(filePath:"Current-\(version)-arm64.dmg"))
var h = SHA256()
while let chunk = try file.read(upToCount:1048576), !chunk.isEmpty { h.update(data:chunk) }
let digest = Data(h.finalize()).base64EncodedString()
let signature = try key.signature(for:Data("Current-arm64\n\(version)\n\(digest)\n".utf8))
let manifest = ["version":version,"digest":digest,"signature":signature.base64EncodedString()]
try JSONEncoder().encode(manifest).write(to:URL(filePath:"Current-update.json"),options:.atomic)
