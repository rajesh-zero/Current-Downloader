import SQLite3
import Foundation

@main struct Smoke {
    @MainActor static func main() async throws {
        let tmp = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let history = tmp.appending(path: "queue.json")
        precondition(QueueStore.connectionShare(files:12,budget:24) == 2)
        precondition(QueueStore.connectionShare(files:1,budget:24) == 16)
        precondition(QueueStore.connectionShare(files:3,budget:24) == 8)
        for flags in 0..<8 {
            let interval = QueueStore.tickInterval(busy:flags & 1 != 0, clipboard:flags & 2 != 0, scheduled:flags & 4 != 0)
            precondition(interval == (flags == 0 ? 5 : 1))
        }
        do {
            let history = history.deletingLastPathComponent().appending(path:"delta/queue.json")
            try FileManager.default.createDirectory(at:history.deletingLastPathComponent(),withIntermediateDirectories:true)
            let db = try TransferHistory(legacy:history)
            _ = try db.load()
            var items = (0..<1000).map { Job(url:"",kind:"File",quality:"",folder:"",name:String($0)) }
            try db.save(items)
            items[400].done = 100
            items.removeLast()
            try db.save(items)
            let restored = try db.load()
            precondition(restored == items)
            items[400].id = items[20].id
            do { try db.save(items); fatalError("Duplicate ID accepted") } catch {}
            let unchanged = try db.load()
            precondition(unchanged == restored)
        }
        let store = QueueStore(history: history, monitor:false)
        defer { try? FileManager.default.removeItem(at: tmp) }
        // A cancelled worker can exit before reading the request.
        let pipe = Pipe()
        try pipe.fileHandleForReading.close()
        sendPayload(Data("cancelled".utf8), to:pipe.fileHandleForWriting)
        store.rememberCapacity(for:"https://cdn.example.org/file?sig=123", count:2)
        precondition(store.capacity(for:"https://cdn.example.org/other") == 2)
        precondition(store.capacity(for:"https://other.example.org/file") == nil)
        precondition(store.capacity(for:"https://cdn.example.org/other",now:Date().addingTimeInterval(1801)) == nil)
        store.receive(URL(string:"currentdl://batch?url=https%3A%2F%2Fexample.org%2Fa.pdf&url=file%3A%2F%2F%2Ftmp%2Flocal&url=https%3A%2F%2Fexample.org%2Fa.pdf")!)
        precondition(store.batchRequested && store.jobs.isEmpty && store.browserBatch == "https://example.org/a.pdf")
        store.batchRequested = false
        let legacy = tmp.appending(path:"legacy.json")
        let secret = "https://example.org/?signature=private-token"
        var oldJob = Job(url:secret,kind:"File",quality:"Best",folder:tmp.path,name:"test")
        try await checkHistory(tmp:tmp,oldJob:oldJob,secret:secret)
        oldJob.state = "Active"
        try JSONEncoder().encode([oldJob]).write(to:legacy)
        let migrated = QueueStore(history:legacy,monitor:false)
        precondition(!migrated.offerHistoryEncryption && migrated.jobs.first?.url == secret && migrated.jobs.first?.state == "Paused")
        precondition(!migrated.diagnostics.contains(secret) && !migrated.diagnostics.contains(tmp.path))
        let database = try Data(contentsOf:tmp.appending(path:"legacy.sqlite3"))
        precondition(database.range(of:Data("private-token".utf8)) == nil)
        let recovery = QueueStore(history:legacy,monitor:false,recover:true)
        precondition(recovery.jobs.first?.state == "Queued")
        recovery.quit()
        migrated.jobs = []; migrated.save()
        precondition(QueueStore(history:legacy,monitor:false).jobs.isEmpty)
        let damaged = tmp.appending(path:"damaged.json")
        try Data("unreadable".utf8).write(to:damaged)
        let rejected = QueueStore(history:damaged,monitor:false)
        precondition(!rejected.warning.isEmpty)
        rejected.save()
        let originalBytes = try Data(contentsOf:damaged)
        precondition(originalBytes == Data("unreadable".utf8))
        print("Encrypted SQLite migration, empty history and invalid legacy protections passed")
        let largeHistory = tmp.appending(path:"large.json")
        let records = try TransferHistory(legacy:largeHistory)
        _ = try records.load()
        var samples = (0..<2000).map { Job(url:"",kind:"File",quality:"Best",folder:tmp.path,name:"Item " + String($0)) }
        try records.save(samples)
        let beforeEdit = Date()
        for count in 1...10 {
            samples[1500].done = count
            try records.save(samples)
        }
        print("Ten edits in 2000 rows",Date().timeIntervalSince(beforeEdit))
        samples.remove(at:1999)
        try records.save(samples)
        let reopened = try TransferHistory(legacy:largeHistory).load()
        precondition(samples == reopened)
        precondition(QueueStore.uniqueAdditions([oldJob],existing:[oldJob],skip:true).isEmpty)
        oldJob.state = "Failed"
        precondition(QueueStore.uniqueAdditions([oldJob],existing:[oldJob],skip:true).count == 1)
        let torrentStore = QueueStore(history:tmp.appending(path:"selection.json"),monitor:false)
        var pausedTorrent = Job(url:"magnet:?test",kind:"Torrent",quality:"Best",folder:tmp.path,name:"album")
        pausedTorrent.state = "Active"
        precondition(QueueStore.badge([pausedTorrent]) == "↓1")
        pausedTorrent.total = 10; pausedTorrent.done = 7
        precondition(QueueStore.badge([pausedTorrent]) == "70%")
        pausedTorrent.state = "Paused"
        precondition(QueueStore.badge([pausedTorrent]) == nil)
        pausedTorrent.selectedFiles = [0]
        torrentStore.jobs = [pausedTorrent]
        let info = TorrentInfo(title:"album",fingerprint:"abc",files:[TorrentEntry(id:0,size:1,name:"a"),TorrentEntry(id:1,size:1,name:"b")])
        torrentStore.updateSelection(pausedTorrent.id,info:info,files:[0,1],urgent:[1])
        precondition(torrentStore.jobs[0].selectedFiles == [0,1] && torrentStore.jobs[0].highPriorityFiles == [1])
        torrentStore.updateSelection(pausedTorrent.id,info:info,files:[2],urgent:[])
        precondition(!torrentStore.warning.isEmpty && torrentStore.jobs[0].selectedFiles == [0,1])
        var a = pausedTorrent, b = pausedTorrent
        a.state = "Queued"; b.state = "Queued"; b.id = UUID().uuidString
        torrentStore.jobs = [a,b]
        precondition(torrentStore.move(b.id,before:a.id))
        precondition(torrentStore.jobs[0].id == b.id)
        torrentStore.jobs[0].queueName = "Priority"
        precondition(!torrentStore.move(a.id,before:b.id))
        torrentStore.quit()
        let rss = Data(#"<rss><item><link>magnet:?xt=urn:btih:abc</link><enclosure url="https://example.org/demo.mp3"/><enclosure url="file:///tmp/no"/></item></rss>"#.utf8)
        precondition(DownloadFeed.parse(rss,filter:"")?.count == 2)
        precondition(DownloadFeed.parse(rss,filter:"mp3") == ["https://example.org/demo.mp3"])
        precondition(DownloadFeed.parse(Data("<!DOCTYPE rss><rss/>".utf8),filter:"") == nil)
        precondition(TransferPolicy.allowed(23,start:22,end:7))
        precondition(TransferPolicy.allowed(3,start:22,end:7))
        precondition(!TransferPolicy.allowed(7,start:22,end:7))
        precondition(TransferPolicy.allowed(15,start:0,end:0))
        precondition(!TransferPolicy.allowed(8,start:9,end:17))
        precondition(QueueStore.clipboardLink("https://example.org/f.mp4") != nil)
        precondition(QueueStore.clipboardLink("file:///tmp/demo") == nil)
        precondition(QueueStore.clipboardLink("https://user:pass@example.org/") == nil)
        precondition(QueueStore.clipboardLink("https://example.org/ additional text") == nil)
        precondition(QueueStore.shortcutArguments("My Shortcut",file:tmp) == ["run","My Shortcut","--input-path",tmp.path])
        precondition(QueueStore.shortcutArguments("--help",file:tmp) == nil)
        precondition(!store.sleepAfterQueue)
        let suiteID = UUID().uuidString
        let settings = UserDefaults(suiteName:suiteID)!
        settings.set(["Videos":"/tmp/videos","host:example.org":"/tmp/site"],forKey:"destinationRules")
        precondition(DownloadRules.folder("https://example.org/a.mp4",kind:"File",quality:"Best",defaults:settings)?.path == "/tmp/site")
        precondition(DownloadRules.folder("https://example.net/a.MKV?q=x",kind:"File",quality:"Best",defaults:settings)?.path == "/tmp/videos")
        precondition(DownloadRules.category("",kind:"Media",quality:"MP3") == "Music")
        settings.set(tmp.path,forKey:"syncFolder")
        settings.set("compact",forKey:"videoProfile")
        settings.set("secret-url",forKey:"downloadFeed")
        let sync = PreferenceSync()
        try sync.refresh(settings)
        let data = try Data(contentsOf:tmp.appending(path:"Current-Preferences-v1.json"))
        precondition(data.range(of:Data("secret-url".utf8)) == nil && data.range(of:Data("/tmp/site".utf8)) == nil)
        settings.set("copy",forKey:"videoProfile")
        try PreferenceSync().refresh(settings)
        precondition(settings.string(forKey:"videoProfile") == "compact")
        settings.removePersistentDomain(forName:suiteID)
        let incoming = tmp.appending(path:"phone")
        try FileManager.default.createDirectory(at:incoming,withIntermediateDirectories:true)
        let urls = ["https://example.org/one.mp4?x=1&y=2","file:///tmp/ignored","https://user:pass@example.org","https://example.org/one.mp4?x=1&y=2","http://example.org/two"]
        for (n,url) in urls.enumerated() {
            let item = incoming.appending(path:"Current-20261220-101203-00" + String(n) + ".txt")
            try Data(url.utf8).write(to:item)
            try FileManager.default.setAttributes([.modificationDate:Date().addingTimeInterval(-10)],ofItemAtPath:item.path)
        }
        let phone = try PhoneInbox.requests(in:incoming,excluding:[],capacity:20)
        precondition(phone.count == 2 && phone[0].url.absoluteString == urls[0])
        let again = try PhoneInbox.requests(in:incoming,excluding:Set(phone.map(\.digest)),capacity:20)
        precondition(again.isEmpty)
        var watch = TorrentWatch()
        let torrentURL = tmp.appending(path:"test.torrent")
        let baselineFiles = TorrentWatch.scan(tmp)!
        precondition(watch.changes(baselineFiles,capacity:2).isEmpty)
        try Data("metadata".utf8).write(to:torrentURL)
        try FileManager.default.createSymbolicLink(at:tmp.appending(path:"other.torrent"),withDestinationURL:torrentURL)
        let snapshot = TorrentWatch.scan(tmp)!
        precondition(watch.changes(snapshot,capacity:2).isEmpty)
        precondition(watch.changes(snapshot,capacity:0).isEmpty)
        precondition(watch.changes(snapshot,capacity:2).map(\.lastPathComponent) == [torrentURL.lastPathComponent])
        precondition(watch.changes(snapshot,capacity:2).isEmpty)
        let inspector = MediaInspector()
        let story = "https://www.facebook.com/stories/123/abc==/"
        let clip = "https://video.example.fbcdn.net/demo.mp4?x=2&sig=abc"
        let handoff = URL(string:"currentdl://add?mode=media&url=" + story.addingPercentEncoding(withAllowedCharacters:.alphanumerics)! + "&clip=" + clip.addingPercentEncoding(withAllowedCharacters:.alphanumerics)!)!
        precondition(QueueStore.incoming(URL(string:handoff.absoluteString+"&quality=1440")!)?.quality == "1440")
        precondition(QueueStore.incoming(URL(string:handoff.absoluteString+"&quality=unexpected")!)?.quality == "Best")
        let captured = QueueStore.incoming(handoff)!
        precondition(!QueueStore.requiresLinkCheck(captured))
        precondition(SocialAccess.grants[captured.socialGrant!]?.video == clip)
        let saved = try JSONEncoder().encode(captured)
        precondition(!String(decoding:saved,as:UTF8.self).contains("fbcdn"))
        for url in ["https://www.youtube.com/watch?v=demo","https://www.instagram.com/stories/example/123/","https://www.facebook.com/reel/123/"] {
            precondition(!QueueStore.requiresLinkCheck(QueueStore.incoming(URL(string:url)!)))
        }
        for url in ["https://www.facebook.com/logout","http://localhost/test","https://127.0.0.1/index"] {
            precondition(QueueStore.requiresLinkCheck(QueueStore.incoming(URL(string:url)!)))
        }
        print("Automatic browser inspection and temporary Story source passed")
        let page = CommandLine.arguments[1]
        let file = URL(string: page)!.deletingLastPathComponent().appendingPathComponent("binary").absoluteString
        // Verify ordering synchronously before the local workers can report back.
        let laneFolder = tmp.appending(path:"lane-tests")
        try FileManager.default.createDirectory(at:laneFolder, withIntermediateDirectories:true)
        let lanes = QueueStore(history:tmp.appending(path:"lanes.json"),monitor:false)
        let oldLimit = lanes.maxConcurrent
        lanes.maxConcurrent = 3
        let waiting = ["Main","Background","Background","Priority","Main","Main"].enumerated().map { i,lane in
            Job(url:file+"?job=\(i)", kind:"File", quality:"Best", folder:laneFolder.path,
                name:"fixture", queueName:lane, priority:i == 5)
        }
        lanes.addBatch(waiting)
        precondition(lanes.jobs.map(\.state) == ["Active","Queued","Queued","Active","Queued","Active"])
        for _ in 0..<150 where lanes.jobs.contains(where: { $0.running }) {
            precondition(lanes.jobs.filter { $0.lane == "Background" && $0.state == "Active" }.count <= 1)
            try await Task.sleep(for:.milliseconds(100))
        }
        lanes.maxConcurrent = oldLimit
        lanes.quit()
        precondition(lanes.jobs.allSatisfy { $0.state == "Completed" })
        print("Queue ranks, FIFO and background concurrency passed")
        inspector.inspect(page, automatic: true, debounce: true)
        inspector.inspect(file, automatic: true)
        for _ in 0..<150 where inspector.loading { try await Task.sleep(for: .milliseconds(100)) }
        precondition(inspector.direct && inspector.info == nil && inspector.error == nil)
        store.add(Job(url: page, kind: "File", quality: "Best", folder: tmp.path, name: "redirect"))
        for _ in 0..<150 where store.mediaRequests.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        precondition(store.mediaRequests.first?.url == page && store.jobs.isEmpty)
        inspector.inspect(page, automatic: true, debounce: true)
        for _ in 0..<150 where inspector.loading { try await Task.sleep(for: .milliseconds(100)) }
        guard let info = inspector.info, info.audio, info.title.contains("Fixture") else {
            fatalError(inspector.error ?? "Missing audio metadata")
        }
        let job = Job(url: CommandLine.arguments[1], kind: "Media", quality: "MP3", folder: tmp.path, name: "test")
        store.add(job)
        for _ in 0..<150 {
            try await Task.sleep(for: .milliseconds(100))
            if store.jobs[0].state == "Completed" { break }
        }
        let result = store.jobs[0]
        guard result.state == "Completed", FileManager.default.fileExists(atPath: result.path),
              QueueStore(history: history).jobs.first?.path == result.path else {
            store.quit()
            fatalError("Transfer failed: \(result.detail)")
        }
        precondition(result.downloadLink == job.url && result.url.isEmpty)
        precondition(QueueStore(history:history, monitor:false).jobs.first?.downloadLink == job.url)
        let stream = "https://example.org/video.mp4/master.m3u8?sig=a+b%3D&token=1"
        let failed = Job(url:stream,kind:"Media",quality:"Best",folder:tmp.path,name:"stream",state:"Failed")
        precondition(failed.downloadLink == stream)
        precondition(store.validReplacement(failed, stream + "2"))
        precondition(!store.validReplacement(failed, stream.replacingOccurrences(of:"example.org",with:"other.org")))
        precondition(!store.validReplacement(failed, stream.replacingOccurrences(of:"video.mp4",with:"other.mp4")))
        print("Completed source persistence and HLS link replacement passed")
        let source = "https://example.org/test?q=a+b&sig=123%23"
        let encoded = source.addingPercentEncoding(withAllowedCharacters:.alphanumerics)!
        let routed = QueueStore.incoming(URL(string:"currentdl://add?url=" + encoded)!)
        precondition(routed?.url == source && routed?.external == true)
        precondition(QueueStore.incoming(URL(string:"currentdl://add?url=file%3A%2F%2F%2Ftmp%2Ftest")!) == nil)
        let signed = "https://example.org/Long.Movie.MKV?X-Amz-Signature=abc%2Bdef&response-content-disposition=attachment%3Bfilename%3Dx.mkv"
        precondition(QueueStore.isDirectFile(signed))
        precondition(QueueStore.isDirectFile("https://example.org/a.mp4?x=1"))
        precondition(QueueStore.isDirectFile("https://example.org/get?response-content-disposition=attachment%3Bfilename%3Dx"))
        precondition(!QueueStore.isDirectFile("https://www.youtube.com/watch?v=abc"))
        precondition(!QueueStore.isDirectFile("https://example.org/video.m3u8"))
        let overlay = QueueStore.incoming(URL(string:"currentdl://add?mode=media&title=Part%201%3A%20A%2BB%20%26%20C%2FTest&url=" + encoded)!)
        precondition(overlay?.kind == "Media" && overlay?.url == source && overlay?.external == true)
        precondition(overlay?.tabTitle == "Part 1 A+B & C Test")
        precondition(routed?.kind == "File" && routed?.tabTitle == nil)
        let later = Date().addingTimeInterval(60)
        var first = Job(url:file,kind:"File",quality:"Best",folder:tmp.path,name:"fixture",startAt:later)
        first.checksum = String(repeating:"0",count:64)
        var second = Job(url:file,kind:"File",quality:"Best",folder:tmp.path,name:"fixture2",startAt:later)
        second.priority = true
        store.addBatch([first,second])
        precondition(store.jobs.suffix(2).allSatisfy { $0.state == "Scheduled" })
        store.bulk([first.id], action:"Pause")
        precondition(store.jobs[1].state == "Paused" && store.jobs[2].state == "Scheduled")
        store.bulk([first.id], action:"Resume")
        precondition(store.jobs[1].state == "Scheduled")
        store.pauseAll()
        precondition(store.jobs.suffix(2).allSatisfy { $0.state == "Paused" })
        store.resumeAll()
        store.connectivity(offline:true)
        store.runNow(first)
        precondition(store.jobs[1].state == "Queued" && store.jobs[1].detail.contains("network"))
        store.connectivity(asleep:true)
        store.connectivity(offline:false)
        precondition(store.jobs[1].state == "Queued")
        store.toggle(store.jobs[1])
        store.connectivity(asleep:false)
        precondition(store.jobs[1].state == "Paused")
        store.runNow(first)
        store.connectivity(asleep:true)
        precondition(store.jobs[1].state == "Queued")
        store.connectivity(asleep:false)
        for _ in 0..<50 where store.jobs[1].state == "Queued" { try await Task.sleep(for:.milliseconds(100)) }
        print("Offline queue, manual pause and wake recovery passed")
        for _ in 0..<120 where store.jobs[1].state == "Active" { try await Task.sleep(for:.milliseconds(100)) }
        precondition(store.jobs[1].state == "Failed" && store.jobs[1].detail.contains("SHA-256"))
        precondition(!FileManager.default.fileExists(atPath:tmp.appending(path:"binary").path))
        store.jobs[2].startAt = Date().addingTimeInterval(-1)
        store.tick()
        for _ in 0..<120 where store.jobs[2].state == "Active" { try await Task.sleep(for:.milliseconds(100)) }
        precondition(store.jobs[2].state == "Completed")
        for _ in 0..<50 where store.jobs[2].outputIdentity == nil { try await Task.sleep(for:.milliseconds(20)) }
        try await Task.sleep(for:.milliseconds(300))
        let retained = store.jobs[2]
        store.remove(retained)
        precondition(!store.jobs.contains { $0.id == retained.id } && FileManager.default.fileExists(atPath:retained.path))
        let folder = tmp.appending(path:"Current-Smoke-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let fileInFolder = folder.appending(path:"example.txt")
        try Data("temporary fixture".utf8).write(to:fileInFolder)
        var trashJob = Job(url:"",kind:"Torrent",quality:"Best",folder:tmp.path,name:folder.lastPathComponent,state:"Completed",path:folder.path)
        trashJob.outputIdentity = Job.identity(folder)
        store.jobs.append(trashJob)
        store.remove(trashJob,trash:true)
        precondition(!FileManager.default.fileExists(atPath:fileInFolder.path) && !store.jobs.contains { $0.id == trashJob.id },store.warning)
        let missing = tmp.appending(path:"deleted-in-finder.mp4")
        var deleted = Job(url:"",kind:"Media",quality:"Best",folder:tmp.path,name:missing.lastPathComponent,state:"Completed",path:missing.path)
        try Data("fixture".utf8).write(to:missing)
        deleted.outputIdentity = Job.identity(missing)
        deleted.refreshLocation()
        let renamed = tmp.appending(path:"moved-in-finder.mp4")
        try FileManager.default.moveItem(at:missing,to:renamed)
        deleted.refreshLocation()
        precondition(deleted.name == renamed.lastPathComponent && deleted.missing == false)
        try FileManager.default.moveItem(at:renamed,to:missing)
        deleted.refreshLocation()
        store.jobs.append(deleted)
        precondition(!store.removeIfMissing(deleted))
        try FileManager.default.removeItem(at:missing)
        precondition(store.removeIfMissing(deleted))
        precondition(!store.jobs.contains { $0.id == deleted.id } && store.warning.isEmpty)
        store.jobs.append(deleted)
        store.remove(deleted,trash:true)
        precondition(!QueueStore(history:history).jobs.contains { $0.id == deleted.id } && store.warning.isEmpty)
        print("Missing file before and after Trash confirmation passed")
        let original = URL(filePath:result.path)
        try FileManager.default.moveItem(at:original,to:tmp.appending(path:"original"))
        try Data("replacement".utf8).write(to:original)
        store.remove(result,trash:true)
        precondition(FileManager.default.fileExists(atPath:result.path) && store.jobs.contains { $0.id == result.id })
        store.jobs.append(retained)
        store.clearCompleted()
        precondition(store.jobs.map(\.id) == [first.id])
        precondition(QueueStore(history:history).jobs.map(\.id) == [first.id])
        precondition(FileManager.default.fileExists(atPath:retained.path) && FileManager.default.fileExists(atPath:result.path))
        print("Clear All, persistence, direct file detection and explicit browser media mode passed")
        print("List-only removal, folder Trash and replacement guard passed")
        print("Swift queue, scheduling, browser URLs, checksum rejection, media extraction and persistence passed")
    }

    @MainActor static func checkHistory(tmp:URL,oldJob:Job,secret:String) async throws {
        let optional = tmp.appending(path:"optional.json")
        let file = tmp.appending(path:"optional.sqlite3")
        let plain = QueueStore(history:optional, monitor:false)
        precondition(plain.historyEncrypted == false && plain.offerHistoryEncryption)
        plain.jobs = [oldJob]
        plain.save()
        let plainBytes = try Data(contentsOf:file)
        precondition(plainBytes.range(of:Data("private-token".utf8)) != nil)
        try await plain.changeHistoryEncryption(true) { false }
        let cancelled = try Data(contentsOf:file)
        precondition(cancelled == plainBytes && plain.historyEncrypted == false)
        try await plain.changeHistoryEncryption(true) { true }
        let protected = try Data(contentsOf:file)
        precondition(plain.historyEncrypted == true && protected.range(of:Data("private-token".utf8)) == nil)
        let locked = QueueStore(history:optional, monitor:false)
        precondition(!locked.offerHistoryEncryption && locked.historyEncrypted == true && locked.jobs.first?.url == secret)
        do {
            try await locked.changeHistoryEncryption(false) { throw CancellationError() }
            preconditionFailure("Authorization failure ignored")
        } catch is CancellationError {}
        precondition(locked.historyEncrypted == true && !locked.changingProtection)
        // Force a failure after one row has been rewritten and check the whole transaction rolls back.
        locked.jobs.append(Job(url:secret,kind:"File",quality:"Best",folder:tmp.path,name:"second"))
        locked.save()
        var connection: OpaquePointer?
        precondition(sqlite3_open(file.path,&connection) == SQLITE_OK)
        let trigger = "CREATE TRIGGER interrupt BEFORE INSERT ON transfers WHEN NEW.position=1 BEGIN SELECT RAISE(ABORT,'test'); END"
        precondition(sqlite3_exec(connection,trigger,nil,nil,nil) == SQLITE_OK)
        do {
            try await locked.changeHistoryEncryption(false) { true }
            preconditionFailure("Unexpected conversion")
        } catch TransferHistory.Failure.database {}
        let reopened = QueueStore(history:optional, monitor:false)
        precondition(locked.historyEncrypted == true && reopened.historyEncrypted == true && reopened.jobs.count == 2)
        precondition(sqlite3_exec(connection,"DROP TRIGGER interrupt",nil,nil,nil) == SQLITE_OK)
        sqlite3_close(connection)
        try await locked.changeHistoryEncryption(false) { true }
        let restored = QueueStore(history:optional, monitor:false)
        precondition(!restored.offerHistoryEncryption && restored.historyEncrypted == false && restored.jobs.first?.url == secret)
        plain.jobs = []
        plain.save()
        precondition(!plain.warning.isEmpty && QueueStore(history:optional,monitor:false).jobs.count == 2)
        print("Optional history encryption, cancellation, reopening and stale writer checks passed")
    }
}
