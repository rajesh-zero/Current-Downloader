import Foundation
import CryptoKit

enum PhoneInbox {
    struct Request {
        let digest:String
        let url:URL
    }
    static func requests(in directory:URL, excluding seen:Set<String>, capacity:Int) throws -> [Request] {
        guard capacity > 0 else { return [] }
        let keys:Set<URLResourceKey> = [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey,.isUbiquitousItemKey,.ubiquitousItemDownloadingStatusKey]
        let entries = try FileManager.default.contentsOfDirectory(at:directory, includingPropertiesForKeys:Array(keys))
        var skip = seen
        var result = [Request]()
        for file in entries.sorted(by:{ $0.lastPathComponent < $1.lastPathComponent }) {
            let name = file.lastPathComponent
            guard name.range(of:#"^Current-[0-9]{8}-[0-9]{6}-[0-9]{3}( [0-9]+)?\.txt$"#,options:.regularExpression) != nil,
                  let values = try? file.resourceValues(forKeys:keys), values.isSymbolicLink != true,
                  values.isRegularFile == true, let size = values.fileSize, (1...32768).contains(size),
                  let changed = values.contentModificationDate, changed.timeIntervalSinceNow < -2 else { continue }
            if values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus == .notDownloaded {
                try? FileManager.default.startDownloadingUbiquitousItem(at:file)
                continue
            }
            guard let data = try? Data(contentsOf:file), data.count == size,
                  let string = String(data:data,encoding:.utf8) else { continue }
            let text = string.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.contains(where: { $0.isWhitespace }), let url = URL(string:text),
                  ["https","http"].contains(url.scheme), url.host != nil, url.user == nil, url.password == nil else { continue }
            let digest = Data(SHA256.hash(data:Data(text.utf8))).base64EncodedString()
            guard skip.insert(digest).inserted else { continue }
            result.append(Request(digest:digest,url:url))
            if result.count >= capacity { break }
        }
        return result
    }
}
