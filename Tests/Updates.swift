import Foundation
@main struct TestUpdates {
    static func main() throws {
        let release = try JSONDecoder().decode(SignedRelease.self,from:Data(contentsOf:URL(filePath:"Current-update.json")))
        let file = URL(filePath:release.filename)
        precondition(release.newer(than:"0.9.9") && !release.newer(than:release.version) && !release.newer(than:"99.0.0"))
        precondition(!SignedRelease(version:"99.1.2",digest:release.digest,signature:release.signature).authentic())
        try release.verify(file)
        let other = URL.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:other) }
        try Data("changed".utf8).write(to:other)
        precondition((try? release.verify(other)) == nil)
        print("Verified signature, version ordering and file integrity")
    }
}
