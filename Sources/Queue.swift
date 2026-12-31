import SwiftUI
import UserNotifications
import Network

struct RangeRequest: Codable, Equatable {
    let index: Int
    let host: String
    var slot, speed: Int?
}

struct PeerRate: Codable, Equatable {
    let down, up, percent: Int
    var ip: String?
    var port: Int?

    var endpoint: String? {
        guard let ip, !ip.isEmpty else { return nil }
        guard let port, (1...65535).contains(port) else { return ip }
        return ip.contains(":") ? "[\(ip)]:\(port)" : "\(ip):\(port)"
    }

    // Addresses are live worker data. Never write them to queue history or job payloads.
    func encode(to encoder: Encoder) throws {
        var record = encoder.container(keyedBy:CodingKeys.self)
        try record.encode(down,forKey:.down)
        try record.encode(up,forKey:.up)
        try record.encode(percent,forKey:.percent)
    }
}

struct PieceCell: Codable, Equatable {
    let verified, available, missing: Int
    var downloading: Int?
    var total: Int { verified + available + missing + (downloading ?? 0) }
}

struct PayloadFile: Codable, Equatable, Identifiable {
    let id: Int
    let name: String
    let size: Int
}

struct Swarm: Codable, Equatable {
    let peers, seeds, known, trackers, verified, uploaded: Int
    let health: String
    // Older history has only grouped blocks. Wait for a fresh snapshot on resume.
    var pieceCells: [PieceCell]?
    var pieceLength, torrentBytes: Int?
    let preview: String?
    var torrentEntries: [PayloadFile]?
    var fileDone: [Int]?
}

struct Job: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var url, kind, quality, folder, name: String
    var state = "Queued", detail = "", path = ""
    var done = 0, total = 0, speed = 0
    var addedAt: Date?
    var queueName: String?
    var lane: String { queueName ?? "Main" }
    var videoFormat: String?
    var videoProfile: String?
    var trim: [Double]?
    var recordSeconds: Int?
    var swarm: Swarm?
    var requestsInFlight: [RangeRequest]?
    var peerRates: [PeerRate]?
    var uploaded, uploadSpeed: Int?
    var segmentMap: [[Int]]?
    var torrentStatus: String?
    var subtitle: String?
    var subtitleTracks: [String]?
    var selectedFiles: [Int]?
    var highPriorityFiles: [Int]?
    var fingerprint: String?
    var limitKiB, uploadKiB, seedMinutes, connections: Int?
    var sequential: Bool?
    var unpack: Bool?
    var seedRatio: Double?
    var extraTrackers: [String]?
    var startConnections: Int?
    var checksum: String?
    var mirrors: [String]?
    var startAt: Date?
    var priority: Bool?
    var external: Bool?
    var fromClipboard: Bool?
    var bookmark: Data?
    var missing: Bool?
    var outputIdentity: String?
    var tabTitle: String?
    var saveName: String?
    var namingPattern: String?
    var socialGrant: String?
    var allowSilent: Bool?
    var audioStream:String?
    var audioKbps:Int?
    var audioArtwork:Bool?
    // Keep finished links separate from active queue matching and clipboard detection.
    var refreshPage: String?
    var completedSource: String?
    var downloadLink: String? {
        let link = completedSource ?? url
        return link.isEmpty ? nil : link
    }
    var canRefreshLink: Bool {
        guard ["Paused","Failed"].contains(state) else { return false }
        return kind == "File" || (kind == "Media" && URL(string:url)?.pathExtension.lowercased() == "m3u8" && recordSeconds == nil)
    }


    static func cleanName(_ input: String) -> String {
        let excluded = CharacterSet.controlCharacters.union(CharacterSet(charactersIn:"/:\\\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"))
        return input.components(separatedBy:excluded).joined(separator:" ")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator:" ")
            .trimmingCharacters(in:CharacterSet(charactersIn:". "))
    }

    static func identity(_ file: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath:file.path),
              let volume = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else { return nil }
        return "\(volume):\(inode)"
    }

    var diskItem: URL? {
        guard UUID(uuidString:id) != nil, folder.hasPrefix("/") else { return nil }
        let parent = URL(filePath:folder).standardizedFileURL
        let item = state == "Completed" ? URL(filePath:path).standardizedFileURL : parent.appending(path:".current-" + id)
        guard (state != "Completed" || path.hasPrefix("/")),
              item.deletingLastPathComponent().standardizedFileURL.path == parent.path,
              item.path != parent.path, FileManager.default.fileExists(atPath:item.path) else { return nil }
        return item
    }

    mutating func refreshLocation() {
        guard state == "Completed", path.hasPrefix("/") else { return }
        let file = URL(filePath:path)
        if let id = Job.identity(file), id == outputIdentity {
            missing = false
            if bookmark == nil { bookmark = try? file.bookmarkData() }
            return
        }
        missing = true
        var stale = false
        guard let bookmark, let original = outputIdentity,
              let moved = try? URL(resolvingBookmarkData:bookmark,options:[.withoutUI,.withoutMounting],
                                   relativeTo:nil,bookmarkDataIsStale:&stale),
              !moved.pathComponents.contains(".Trash"), !moved.pathComponents.contains(".Trashes"),
              moved.isFileURL, Job.identity(moved) == original else { return }
        path = moved.path
        folder = moved.deletingLastPathComponent().path
        name = moved.lastPathComponent
        missing = false
        if stale { self.bookmark = try? moved.bookmarkData() }
    }

    var previewURL: URL? {
        guard kind == "Torrent", state == "Active", let file = swarm?.preview,
              let stage = diskItem, stage.resolvingSymlinksInPath().lastPathComponent == ".current-"+id else { return nil }
        let base = stage.resolvingSymlinksInPath().appending(path:"payload")
        let url = base.appending(path:file).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(base.path + "/"), ["mp4","m4v","mov","mp3","m4a"].contains(url.pathExtension.lowercased()),
              FileManager.default.fileExists(atPath:url.path) else { return nil }
        return url
    }

    var running: Bool { state == "Active" || state == "Queued" || state == "Scheduled" }
    var remaining: String? {
        guard state == "Active", total > done, speed > 0 else { return nil }
        let seconds = max(1, (total - done) / speed)
        if seconds >= 3600 { return "\(seconds / 3600)h \(seconds % 3600 / 60)m" }
        return seconds >= 60 ? "\(seconds / 60)m \(seconds % 60)s" : "\(seconds)s"
    }
}

struct Update: Decodable {
    var torrentEntries: [PayloadFile]?
    var fileDone: [Int]?
    var refreshedURL: String?
    var name, error, detail, path: String?
    var mediaPage, direct, paused: Bool?
    var swarm: Swarm?
    var requestsInFlight: [RangeRequest]?
    var peerRates: [PeerRate]?
    var uploaded, uploadSpeed: Int?
    var segmentMap: [[Int]]?
    var torrentStatus: String?
    var suggestedConnections: Int?
    var done, total, speed: Int?
    var pieceCounts: [Int]?

    // Worker messages omit unchanged grids. Keep the existing history schema.
    func resolvedSwarm(previous: Swarm?) -> Swarm? {
        guard var current = swarm else { return previous }
        current.torrentEntries = torrentEntries ?? previous?.torrentEntries
        current.fileDone = fileDone ?? previous?.fileDone
        if let counts = pieceCounts, counts.count <= 4000, counts.count.isMultiple(of: 4) {
            current.pieceCells = stride(from:0, to:counts.count, by:4).map { i in
                PieceCell(verified:counts[i], available:counts[i+1], missing:counts[i+2], downloading:counts[i+3])
            }
        } else if current.pieceCells == nil {
            current.pieceCells = previous?.pieceCells
        }
        return current
    }
}

@MainActor final class SpeedHistory: ObservableObject {
    @Published var rates: [Int] = []
    var uploadRates: [Int] = []
    var transfers: [String:[Int]] = [:]
}

@MainActor final class QueueStore: ObservableObject {
    @Published var jobs: [Job] = [] {
        didSet { cachedActivity = nil }
    }

    // Menu, sidebar, Dock and timer read the same generation. Retain only
    // offsets and counters, so this cache never forces a queue copy on write.
    private struct Activity {
        var running = [Int]()
        var nextStart: Date?
        var down = 0, up = 0
        var total = 0.0, done = 0.0
        var unknownSize = false

        init(_ jobs:[Job]) {
            for i in jobs.indices {
                switch jobs[i].state {
                case "Active":
                    running.append(i)
                    down += jobs[i].speed
                    up += jobs[i].uploadSpeed ?? 0
                    total += Double(jobs[i].total)
                    done += Double(jobs[i].done)
                    if jobs[i].total <= 0 { unknownSize = true }
                case "Scheduled":
                    nextStart = min(nextStart ?? .distantFuture, jobs[i].startAt ?? .distantPast)
                default: break
                }
            }
        }

        var badge: String? {
            guard !running.isEmpty else { return nil }
            if unknownSize { return "↓" + String(running.count) }
            return String(Int(min(100,max(0,done/total*100)))) + "%"
        }
    }
    private var cachedActivity: Activity?
    private var activity: Activity {
        if let cachedActivity { return cachedActivity }
        let result = Activity(jobs)
        cachedActivity = result
        return result
    }
    @Published var mediaRequests: [Job] = []
    @Published var warning = ""
    private var active: [String: Process] = [:] { didSet { distributeRate() } }
    @Published var globalLimit = UserDefaults.standard.integer(forKey:"globalKiB") {
        didSet { UserDefaults.standard.set(globalLimit,forKey:"globalKiB"); distributeRate() }
    }
    private var rateFile: URL { history.deletingLastPathComponent().appending(path:"share.bps") }
    static func connectionShare(files:Int, budget:Int) -> Int {
        max(1,min(16,min(128,max(12,budget)) / max(1,files)))
    }
    private var connectionFile:URL { history.deletingLastPathComponent().appending(path:"connections.max") }

    func distributeRate() {
        let files = active.values.filter { $0.environment?["CURRENT_CONNECTIONS"] != nil }.count
        let budget = UserDefaults.standard.object(forKey:"connectionBudget") as? Int ?? 24
        let connections = Self.connectionShare(files:files,budget:budget)
        do { try Data(String(connections).utf8).write(to:connectionFile,options:.atomic) }
        catch { warning = error.localizedDescription }
        let share = max(0,min(globalLimit,1_000_000)) * 1024 / max(1,active.count)
        do { try Data(String(share).utf8).write(to:rateFile,options:.atomic) }
        catch { warning = error.localizedDescription }
    }
    private var reconnecting = [String:Task<Void,Never>]()
    private let history: URL
    private var database: TransferHistory?
    @Published var offerHistoryEncryption = false
    @Published private(set) var historyEncrypted: Bool?
    @Published private(set) var changingProtection = false

    func changeHistoryEncryption(_ enabled: Bool, authorize: () async throws -> Bool) async throws {
        guard let database, !changingProtection, enabled != database.encrypted else { return }
        changingProtection = true
        defer { changingProtection = false }
        guard try await authorize() else { return }
        try database.setEncryption(enabled, jobs:jobs)
        historyEncrypted = database.encrypted
    }

    @Published var sleepAfterQueue = false { didSet { if sleepAfterQueue { shutdownDialog = false } } }
    @Published var shutdownDialog = false { didSet { if shutdownDialog { sleepAfterQueue = false } } }
    static func shutdownRequest() -> NSAppleEventDescriptor {
        var system = ProcessSerialNumber(highLongOfPSN:0,lowLongOfPSN:UInt32(kSystemProcess))
        let target = NSAppleEventDescriptor(descriptorType:DescType(typeProcessSerialNumber),bytes:&system,length:MemoryLayout.size(ofValue:system))
        return NSAppleEventDescriptor(eventClass:AEEventClass(kCoreEventClass),eventID:AEEventID(kAEShowShutdownDialog),
            targetDescriptor:target,returnID:AEReturnID(kAutoGenerateReturnID),transactionID:AETransactionID(kAnyTransactionID))
    }
    private var stopping = false
    static func shortcutArguments(_ name:String, file:URL) -> [String]? {
        let clean = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.hasPrefix("-"), file.isFileURL else { return nil }
        return ["run",clean,"--input-path",file.path]
    }
    private func completionAction(_ job:Job) {
        guard watchEnabled, !stopping else { return }
        let settings = UserDefaults.standard
        if settings.bool(forKey:"shortcutEnabled"), let file = job.diskItem,
           let args = Self.shortcutArguments(settings.string(forKey:"shortcut") ?? "",file:file) {
            let proc = Process()
            proc.executableURL = URL(filePath:"/usr/bin/shortcuts")
            proc.arguments = args
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            proc.terminationHandler = { [weak self] child in
                Task { @MainActor in
                    if child.terminationStatus != 0 { self?.warning = "Completion Shortcut failed. Check its name and permissions." }
                    self?.sleepIfDone()
                }
            }
            do { try proc.run() } catch { warning = error.localizedDescription }
        } else { sleepIfDone() }
    }
    private func sleepIfDone() {
        guard !stopping, !jobs.contains(where: { $0.running }) else { return }
        if shutdownDialog {
            shutdownDialog = false
            do { _ = try Self.shutdownRequest().sendEvent(options:.noReply,timeout:2) }
            catch { warning = error.localizedDescription }
            return
        }
        guard sleepAfterQueue else { return }
        sleepAfterQueue = false
        let proc = Process()
        proc.executableURL = URL(filePath:"/usr/bin/pmset")
        proc.arguments = ["sleepnow"]
        do { try proc.run() } catch { warning = error.localizedDescription }
    }
    private var hints: [String:(Date,Int)] = [:]
    func rememberCapacity(for url:String, count:Int, now:Date = Date()) {
        guard let host = URL(string:url)?.host?.lowercased(), (1...16).contains(count) else { return }
        hints = hints.filter { now.timeIntervalSince($0.value.0) < 1800 }
        if hints.count >= 128 { hints.removeAll() }
        hints[host] = (now,count)
    }
    func capacity(for url:String, now:Date = Date()) -> Int? {
        guard let host = URL(string:url)?.host?.lowercased(), let hint = hints[host],
              now.timeIntervalSince(hint.0) < 1800 else { return nil }
        return hint.1
    }
    private let network = NWPathMonitor()
    private var powerObservers = [NSObjectProtocol]()
    private var offline = false
    private var asleep = false
    private var meteredPath = false
    private var policy = TransferPolicy()
    private func refreshPolicy() {
        guard watchEnabled else { return }
        let next = TransferPolicy(expensive:meteredPath,saving:ProcessInfo.processInfo.isLowPowerModeEnabled)
        guard next != policy else { return }
        policy = next
        if policy.waiting {
            for i in jobs.indices where jobs[i].state == "Active" && jobs[i].kind == "File" {
                if jobs[i].detail == "Verifying SHA-256…" { continue }
                jobs[i].state = "Queued"
                jobs[i].speed = 0
                if let proc = active[jobs[i].id], proc.isRunning { proc.terminate() }
            }
        }
        pump()
    }

    func connectivity(offline: Bool? = nil, asleep: Bool? = nil) {
        guard !stopping else { return }
        let wasWaiting = self.offline || self.asleep
        if let offline { self.offline = offline }
        if let asleep { self.asleep = asleep }
        guard wasWaiting != (self.offline || self.asleep) else { return }
        if self.offline || self.asleep {
            // Leave local post-processing and peer discovery alone.
            for i in jobs.indices where jobs[i].state == "Active" && jobs[i].kind == "File" {
                guard jobs[i].detail != "Verifying SHA-256…" else { continue }
                jobs[i].state = "Queued"
                jobs[i].speed = 0
                if let proc = active[jobs[i].id], proc.isRunning { proc.terminate() }
            }
        }
        pump()
    }
    private var termination: NSObjectProtocol?
    private var clock: Timer?
    let speedHistory = SpeedHistory()
    @Published var batchRequested = false
    var browserBatch = ""
    @Published var maxConcurrent = max(1, min(12, UserDefaults.standard.object(forKey:"parallel") as? Int ?? 3)) {
        didSet { UserDefaults.standard.set(maxConcurrent, forKey:"parallel"); pump() }
    }
    var speed: Int { activity.down }
    var activeCount: Int { activity.running.count }
    static var destination: String {
        let saved = UserDefaults.standard.string(forKey:"destination") ?? ""
        return saved.isEmpty ? URL.downloadsDirectory.path : saved
    }

    private var watchEnabled = false
    private var watchedPath = ""
    private var nextScan = Date.distantPast
    private var watchState = TorrentWatch()
    private var scanning = false
    private func watchFolders() {
        guard watchEnabled, !scanning, Date() >= nextScan else { return }
        nextScan = Date().addingTimeInterval(5)
        let path = UserDefaults.standard.string(forKey:"watchTorrents") ?? ""
        if path != watchedPath { watchedPath = path; watchState = TorrentWatch() }
        guard !path.isEmpty else { return }
        scanning = true
        Task {
            let files = await Task.detached(priority:.utility) {
                TorrentWatch.scan(URL(filePath:path))
            }.value
            scanning = false
            guard !stopping, let files, UserDefaults.standard.string(forKey:"watchTorrents") == path else { return }
            for url in watchState.changes(files, capacity:max(0,20-mediaRequests.count)) {
                if !jobs.contains(where:{ $0.url == url.path }) { receive(url) }
            }
        }
    }

    private var nextFeed = Date.distantPast
    private var readingFeed = false
    @Published var feedStatus = ""
    func checkFeed(force:Bool = false) {
        guard watchEnabled, !readingFeed, !offline, !asleep, force || Date() >= nextFeed else { return }
        let settings = UserDefaults.standard
        guard let raw = settings.string(forKey:"downloadFeed"), let address = URL(string:raw),
              address.scheme == "https", address.host != nil, address.user == nil, address.password == nil else { return }
        let filter = settings.string(forKey:"feedFilter") ?? ""
        nextFeed = Date().addingTimeInterval(1800)
        readingFeed = true
        feedStatus = "Checking feed…"
        Task {
            defer { readingFeed = false }
            do {
                let session = URLSession(configuration:.ephemeral)
                defer { session.invalidateAndCancel() }
                let (stream,response) = try await session.bytes(from:address)
                guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https" else { throw URLError(.badServerResponse) }
                let data = try await Task.detached { () -> Data in
                    var buffer = Data()
                    for try await byte in stream {
                        guard buffer.count < 2_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
                        buffer.append(byte)
                    }
                    return buffer
                }.value
                guard let links = DownloadFeed.parse(data,filter:filter) else { throw URLError(.cannotParseResponse) }
                guard !stopping, settings.string(forKey:"downloadFeed") == raw else { return }
                var seen = settings.stringArray(forKey:"feedSeen") ?? []
                let first = settings.object(forKey:"feedSeen") == nil
                let fresh = links.filter { !seen.contains($0) }
                if first { seen = links }
                else {
                    for link in fresh.prefix(max(0,20-mediaRequests.count)) {
                        if let url = URL(string:link) { receive(url); seen.append(link) }
                    }
                }
                settings.set(Array(seen.suffix(500)),forKey:"feedSeen")
                feedStatus = first ? "Watching for new items · \(links.count) existing" : "Checked " + Date().formatted(date:.omitted,time:.shortened)
            } catch { feedStatus = "Could not read the feed. Check its HTTPS URL." }
        }
    }

    static func badge(_ jobs:[Job]) -> String? {
        Activity(jobs).badge
    }
    private var nextPhoneScan = Date.distantPast
    private var scanningPhone = false
    @Published var phoneStatus = ""
    func checkPhone(force:Bool = false) {
        let settings = UserDefaults.standard
        guard watchEnabled, !scanningPhone, force || Date() >= nextPhoneScan,
              let path = settings.string(forKey:"phoneInbox"), !path.isEmpty else { return }
        nextPhoneScan = Date().addingTimeInterval(10)
        scanningPhone = true
        let known = Set(settings.stringArray(forKey:"phoneDigests") ?? [])
        let room = max(0,20-mediaRequests.count)
        Task {
            defer { scanningPhone = false }
            do {
                let requests = try await Task.detached(priority:.utility) {
                    try PhoneInbox.requests(in:URL(filePath:path), excluding:known,capacity:room)
                }.value
                guard !stopping, settings.string(forKey:"phoneInbox") == path else { return }
                var digests = known
                for request in requests where mediaRequests.count < 20 {
                    guard var job = Self.incoming(request.url) else { continue }
                    job.fromClipboard = true
                    mediaRequests.append(job)
                    digests.insert(request.digest)
                }
                if digests != known { settings.set(Array(digests),forKey:"phoneDigests") }
                phoneStatus = "Checked " + Date().formatted(date:.omitted,time:.shortened)
            } catch { phoneStatus = "Cannot read this folder. Choose it again." }
        }
    }

    private var lastPasteboardChange: Int?
    static func clipboardLink(_ raw:String) -> URL? {
        let text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.utf8.count < 32768, !text.contains(where: { $0.isWhitespace }),
              let url = URL(string:text), ["http","https","magnet"].contains(url.scheme),
              incoming(url) != nil else { return nil }
        return url
    }
    private func checkClipboard() {
        guard UserDefaults.standard.bool(forKey:"watchLinks") else { lastPasteboardChange = nil; return }
        let board = NSPasteboard.general
        let change = board.changeCount
        defer { lastPasteboardChange = change }
        guard let previous = lastPasteboardChange, previous != change, mediaRequests.isEmpty,
              !(board.types ?? []).contains(where: { $0.rawValue.hasPrefix("org.nspasteboard.") }),
              let string = board.string(forType:.string), let url = Self.clipboardLink(string),
              !jobs.contains(where:{ $0.url == url.absoluteString }),
              var request = Self.incoming(url) else { return }
        request.fromClipboard = true
        mediaRequests.append(request)
    }

    private let preferences = PreferenceSync()
    private var nextSync = Date.distantPast
    @Published var syncError = ""
    static func tickInterval(busy: Bool, clipboard: Bool, scheduled: Bool) -> TimeInterval {
        busy || clipboard || scheduled ? 1 : 5
    }

    private func wakeClock() {
        guard let clock, clock.fireDate.timeIntervalSinceNow > 1 else { return }
        clock.fireDate = Date().addingTimeInterval(1)
    }

    static var browserProgress: URL { URL.applicationSupportDirectory.appending(path:"Current/browser-progress.json") }
    private var publishedProgress = false

    func tick() {
        if watchEnabled, UserDefaults.standard.string(forKey:"chromeID")?.isEmpty == false,
           !active.isEmpty || publishedProgress {
            publishedProgress = !active.isEmpty
            if let data = try? JSONEncoder().encode(["count":active.count,"speed":speed]) {
                try? data.write(to:Self.browserProgress,options:.atomic)
            }
        }
        let scheduled = activity.nextStart != nil
        let busy = !active.isEmpty || speedHistory.rates.contains { $0 > 0 } || speedHistory.uploadRates.contains { $0 > 0 }
        let interval = Self.tickInterval(busy:busy, clipboard:watchEnabled && UserDefaults.standard.bool(forKey:"watchLinks"), scheduled:scheduled)
        if interval > 1 { clock?.fireDate = Date().addingTimeInterval(interval) }
        if watchEnabled {
            if Date() >= nextSync {
                nextSync = Date().addingTimeInterval(20)
                do {
                    try preferences.refresh(.standard)
                    if !syncError.isEmpty { syncError = "" }
                } catch { syncError = "Check the sync folder and settings file." }
            }
            checkPhone()
            checkClipboard()
            let show = UserDefaults.standard.object(forKey:"dockProgress") as? Bool ?? true
            let label = show && !active.isEmpty ? activity.badge : nil
            if NSApp?.dockTile.badgeLabel != label { NSApp?.dockTile.badgeLabel = label }
        }
        refreshPolicy()
        if !policy.waiting { checkFeed() }
        watchFolders()
        if let next = activity.nextStart, next <= Date() { pump() }
        if busy {
            speedHistory.transfers = speedHistory.transfers.filter { active[$0.key] != nil }
            for i in activity.running {
                let job = jobs[i]
                speedHistory.transfers[job.id] = Array((speedHistory.transfers[job.id] ?? []).suffix(59)) + [job.speed]
            }
            let next = Array(speedHistory.rates.suffix(59)) + [speed]
            let up = activity.up
            speedHistory.uploadRates = Array(speedHistory.uploadRates.suffix(59)) + [up]
            speedHistory.rates = next
        }
    }

    func pauseAll() {
        for i in jobs.indices where jobs[i].running {
            jobs[i].state = "Paused"
            jobs[i].speed = 0
            reconnecting[jobs[i].id]?.cancel()
            if let proc = active[jobs[i].id], proc.isRunning { proc.terminate() }
        }
        save()
    }

    func resumeAll() {
        for i in jobs.indices where jobs[i].state == "Paused" {
            jobs[i].state = "Queued"
        }
        pump()
    }

    func validReplacement(_ job: Job, _ text:String) -> Bool {
        guard job.canRefreshLink,
              let old = URLComponents(string:job.url), let new = URLComponents(string:text),
              ["https","http"].contains(new.scheme), new.user == nil, new.password == nil, new.host != nil else { return false }
        return old.scheme == new.scheme && old.host == new.host && old.port == new.port
            && old.percentEncodedPath == new.percentEncodedPath && text != job.url
    }
    func refresh(_ job:Job, with text:String) {
        guard let i = jobs.firstIndex(where: { $0.id == job.id }), validReplacement(jobs[i], text) else { return }
        jobs[i].url = text
        runNow(jobs[i])
    }

    func editSwarm(_ job: Job, trackers: String, destination: URL? = nil) {
        guard let i = jobs.firstIndex(where: { $0.id == job.id }),
              active[job.id] == nil, jobs[i].kind == "Torrent",
              ["Paused","Failed"].contains(jobs[i].state), UUID(uuidString: job.id) != nil else {
            warning = "Wait for the torrent to stop before editing."
            return
        }
        let addresses = trackers.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard addresses.count <= 8, addresses.allSatisfy({ address in
            guard let url = URL(string:address) else { return false }
            return ["https","udp"].contains(url.scheme) && url.host != nil && url.user == nil && url.password == nil
        }) else { warning = "Enter up to eight HTTPS or UDP tracker addresses."; return }
        if let destination, destination.path != jobs[i].folder {
            let src = URL(filePath: jobs[i].folder).appending(path:".current-" + job.id)
            let dst = destination.appending(path:src.lastPathComponent)
            do {
                let values = try src.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink == false,
                      renamex_np(src.path, dst.path, UInt32(RENAME_EXCL)) == 0 else {
                    warning = "Choose a different folder on the same drive without an existing copy."
                    return
                }
                jobs[i].folder = destination.path
            } catch { warning = error.localizedDescription; return }
        }
        jobs[i].extraTrackers = addresses
        jobs[i].detail = "Torrent settings saved. Resume to recheck downloaded pieces."
        save()
    }

    func updateSelection(_ id:String, info:TorrentInfo, files:Set<Int>, urgent:Set<Int>) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].kind == "Torrent",
              ["Paused","Failed"].contains(jobs[index].state), !files.isEmpty,
              files.isSubset(of:Set(info.files.map(\.id))),
              jobs[index].fingerprint.map({ $0 == info.fingerprint }) ?? true else {
            warning = "The torrent changed or is no longer paused."
            return
        }
        jobs[index].fingerprint = info.fingerprint
        jobs[index].selectedFiles = files.sorted()
        jobs[index].highPriorityFiles = urgent.intersection(files).sorted()
        jobs[index].state = "Paused"
        jobs[index].total = 0
        jobs[index].done = 0
        jobs[index].detail = "File selection updated. Resume to verify existing pieces."
        save()
    }

    func retryFailures() {
        for i in jobs.indices where jobs[i].state == "Failed" { jobs[i].state = "Queued" }
        pump()
    }

    func prioritize(_ job: Job) {
        if let i = jobs.firstIndex(where: { $0.id == job.id }) {
            jobs[i].priority = !(job.priority ?? false)
            pump()
        }
    }

    func runNow(_ job: Job) {
        guard let i = jobs.firstIndex(where: { $0.id == job.id }) else { return }
        jobs[i].startAt = nil
        jobs[i].state = "Queued"
        pump()
    }

    static func isDirectFile(_ link: String) -> Bool {
        guard let url = URL(string:link) else { return false }
        switch url.pathExtension.lowercased() {
        case "m3u8", "mpd": return false
        case "dmg","iso","zip","pkg","pdf","7z","gz","rar","exe","tar","torrent",
             "mp4","mkv","webm","mov","m4v","avi","wmv","flv","mpg","mpeg","3gp",
             "mp3","wav","flac","ogg","m4a","opus","aac","aiff","alac","wma","m4b",
             "xz","bz2","zst","deb","rpm","apk","bin","epub","docx","xlsx","pptx",
             "jpg","jpeg","png","gif","webp","heic","srt","vtt": return true
        default:
            return URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.contains {
                $0.name.lowercased() == "response-content-disposition" &&
                $0.value?.lowercased().hasPrefix("attachment") == true
            } == true
        }
    }

    static func requiresLinkCheck(_ job:Job?) -> Bool {
        if job?.fromClipboard == true { return true }
        guard let job, job.external == true, job.kind != "Torrent" else { return false }
        guard let url = URL(string:job.url), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host?.lowercased(), host.contains("."),
              host.range(of:"[a-z]",options:.regularExpression) != nil,
              !host.contains(":"), ![".local",".internal",".localhost",".lan",".home"].contains(where: { host.hasSuffix($0) })
              else { return true }
        if SocialSite.match(job.url) != nil { return !SocialSite.isMediaPage(job.url) }
        return false
    }

    static func incoming(_ url: URL) -> Job? {
        var value = url.absoluteString
        var media = false
        var preferred = "Best"
        var clip:String?
        var title: String?
        if url.scheme == "currentdl" {
            guard url.host == "add", let items = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems,
                  let source = items.first(where: { $0.name == "url" })?.value else { return nil }
            if let preset = items.first(where: { $0.name == "quality" })?.value,
               ["720","1080","1440","2160","MP3","M4A"].contains(preset) { preferred = preset }
            value = source
            clip = items.first(where: { $0.name == "clip" })?.value
            if let raw = items.first(where: { $0.name == "title" })?.value {
                let cleaned = Job.cleanName(String(raw.prefix(512)))
                if !cleaned.isEmpty { title = cleaned }
            }
            media = items.contains {
                $0.name == "mode" && $0.value == "media"
            } == true
        }
        guard value.utf8.count < 32768 else { return nil }
        let kind: String
        if url.isFileURL && url.pathExtension.lowercased() == "torrent" {
            kind = "Torrent"
            value = url.path
        } else if value.hasPrefix("magnet:?") {
            kind = "Torrent"
        } else if let source = URL(string:value), ["http","https"].contains(source.scheme?.lowercased() ?? ""),
                  source.host != nil && source.user == nil && source.password == nil {
            kind = media ? "Media" : "File"
        } else { return nil }
        var job = Job(url:value,kind:kind,quality:kind == "Media" ? preferred : "Best",folder:destination,name:"",external:true,tabTitle:kind == "Torrent" ? nil : title)
        if kind == "Media", let clip, clip.utf8.count < 16384, SocialSite.storyPath(value) != nil,
           let site = SocialSite.match(value), site.acceptsVideo(clip) {
            job.socialGrant = SocialAccess.authorize(page:value,cookies:[],video:clip)
        }
        return job
    }
    func receive(_ url: URL) {
        if url.scheme == "currentdl", url.host == "batch" {
            guard !batchRequested, url.absoluteString.utf8.count <= 32768,
                  let items = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems else { return }
            var seen = Set<String>()
            let links = items.prefix(100).compactMap { item -> String? in
                guard item.name == "url", let text = item.value, !text.contains(where: { $0.isNewline }),
                      let source = URL(string:text), ["https","http"].contains(source.scheme),
                      source.user == nil, source.password == nil, source.host != nil,
                      seen.insert(text).inserted else { return nil }
                return text
            }
            if !links.isEmpty {
                browserBatch = links.joined(separator:"\n")
                batchRequested = true
            }
            return
        }
        if mediaRequests.count < 20, let job = Self.incoming(url) {
            mediaRequests.append(job)
            if url.scheme == "currentdl", let token = URLComponents(url:url,resolvingAgainstBaseURL:false)?
                .queryItems?.first(where: { $0.name == "handoff" })?.value, UUID(uuidString:token) != nil {
                DistributedNotificationCenter.default().postNotificationName(.init("local.current.accepted"),
                    object:token,userInfo:nil,deliverImmediately:true)
            }
        }
    }

    init(history: URL = URL.applicationSupportDirectory.appending(path: "Current/queue.json"), monitor: Bool = true, recover:Bool? = nil) {
        self.history = history
        if monitor {
            watchEnabled = true
            watchFolders()
            network.pathUpdateHandler = { [weak self] path in
                let disconnected = path.status == .unsatisfied
                let expensive = path.isExpensive || path.isConstrained
                Task { @MainActor in
                    self?.meteredPath = expensive
                    self?.refreshPolicy()
                    self?.connectivity(offline:disconnected)
                }
            }
            network.start(queue:DispatchQueue(label:"Current.connectivity"))
            for (notification, sleeping) in [(NSWorkspace.willSleepNotification,true),(NSWorkspace.didWakeNotification,false)] {
                powerObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:notification,object:nil,queue:.main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.connectivity(asleep:sleeping) }
                })
            }
        }
        termination = NotificationCenter.default.addObserver(forName:NSApplication.willTerminateNotification,object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.quit() }
        }
        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            Task { @MainActor in self.tick() }
        }
        do {
            try FileManager.default.createDirectory(at: history.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let db = try TransferHistory(legacy:history)
            jobs = try db.load()
            database = db
            historyEncrypted = db.encrypted
            offerHistoryEncryption = db.createdEmptyQueue
            if !jobs.isEmpty {
                for i in jobs.indices where jobs[i].state == "Completed" && jobs[i].outputIdentity == nil {
                    if let file = jobs[i].diskItem { jobs[i].outputIdentity = Job.identity(file) }
                }
                let resume = recover ?? (monitor && UserDefaults.standard.bool(forKey:"resumeInterrupted"))
                for i in jobs.indices where ["Active","Queued"].contains(jobs[i].state) {
                    jobs[i].state = resume ? "Queued" : "Paused"
                    jobs[i].speed = 0
                    jobs[i].detail = resume ? "Restoring download…" : "Interrupted. Resume when ready."
                }
                if resume {
                    Task { @MainActor [weak self] in
                        // Leave time for orphaned workers to notice their parent exited.
                        try? await Task.sleep(for:.seconds(3))
                        self?.refreshPolicy()
                        self?.pump()
                    }
                }
            }
        } catch { warning = error.localizedDescription }
    }

    var updateIndex: (([Job]) -> Void)?
    func save() {
        wakeClock()
        guard let database else { return }
        do { try database.save(jobs); updateIndex?(jobs) }
        catch { warning = error.localizedDescription }
    }

    static let lanes = ["Main","Background","Priority"]
    func move(_ id:String, before target:String) -> Bool {
        guard id != target, let source = jobs.firstIndex(where:{$0.id == id && $0.state == "Queued"}),
              let to = jobs.firstIndex(where:{$0.id == target && $0.state == "Queued"}),
              jobs[source].lane == jobs[to].lane else { return false }
        let item = jobs.remove(at:source)
        jobs.insert(item,at:source < to ? to-1 : to)
        save()
        return true
    }
    func add(_ job: Job) { addBatch([job]) }

    static func uniqueAdditions(_ items:[Job], existing:[Job], skip:Bool) -> [Job] {
        guard skip else { return items }
        var seen = Set(existing.filter { $0.state != "Failed" && $0.state != "Completed" }.map(\.url))
        return items.filter { seen.insert($0.url).inserted }
    }
    func addBatch(_ items: [Job]) {
        guard database != nil else { warning = "History unavailable. Reopen Current before adding downloads."; return }
        let additions = Self.uniqueAdditions(items,existing:jobs,skip:UserDefaults.standard.bool(forKey:"skipDuplicates"))
        let accepted = Set(additions.map(\.id))
        for skipped in items where !accepted.contains(skipped.id) {
            if let grant = skipped.socialGrant { SocialAccess.grants[grant] = nil }
        }
        let defaults = UserDefaults.standard
        let connections = defaults.object(forKey:"connectionCount") as? Int ?? 4
        let limit = defaults.integer(forKey:"limitKiB")
        let template = defaults.string(forKey:"namingPattern")
        jobs.append(contentsOf:additions.map { item in
            var job = item
            job.connections = connections
            job.limitKiB = job.limitKiB ?? limit
            if let template, !template.isEmpty {
                job.namingPattern = template
            }
            job.addedAt = .now
            return job
        })
        pump()
    }

    func pump() {
        guard !stopping else { return }
        let now = Date()
        for i in jobs.indices where jobs[i].state == "Scheduled" || jobs[i].state == "Queued" {
            if let date = jobs[i].startAt, date > now {
                let detail = date.formatted(date:.abbreviated, time:.shortened)
                if jobs[i].state != "Scheduled" { jobs[i].state = "Scheduled" }
                if jobs[i].detail != detail { jobs[i].detail = detail }
            } else if jobs[i].state == "Scheduled" {
                jobs[i].state = "Queued"
                jobs[i].detail = ""
            }
        }
        if offline || asleep || policy.waiting {
            for i in jobs.indices where jobs[i].state == "Queued" {
                jobs[i].detail = policy.metered ? "Waiting for unmetered network…" : !policy.open ? "Waiting for download window…" : asleep ? "Waiting for wake…" : "Waiting for network…"
            }
            save()
            return
        }
        let capacity = policy.lowPower ? 1 : maxConcurrent
        guard active.count + reconnecting.count < capacity else { save(); return }

        // Preserve FIFO within each rank without sorting or rescanning the
        // entire queue for every waiting background transfer.
        var buckets = Array(repeating:[Int](), count:4)
        var backgroundBusy = false
        for (i, job) in jobs.enumerated() {
            if job.state == "Active" && job.lane == "Background" { backgroundBusy = true }
            guard job.state == "Queued", active[job.id] == nil, reconnecting[job.id] == nil else { continue }
            let rank = job.priority == true ? 0 : job.lane == "Priority" ? 1 : job.lane == "Background" ? 3 : 2
            buckets[rank].append(i)
        }
        for i in buckets.joined() {
            guard active.count + reconnecting.count < capacity else { break }
            var pending = jobs[i]
            if pending.lane == "Background" && backgroundBusy { continue }
            pending.state = "Active"
            pending.swarm = nil
            pending.segmentMap = nil
            pending.requestsInFlight = nil
            pending.peerRates = nil
            pending.uploadSpeed = nil
            pending.uploaded = nil
            pending.detail = "Connecting…"
            pending.done = 0
            pending.total = 0
            pending.speed = 0
            jobs[i] = pending
            let job = pending
            if let id = job.socialGrant, job.kind == "Media",
               SocialAccess.grants[id].map({ Date().timeIntervalSince($0.created) > 900 }) ?? true {
                jobs[i].detail = "Refreshing media link…"
                reconnecting[job.id] = Task { [weak self] in
                    let replacement = await SocialAccess.restore(job.url)
                    guard let self else { return }
                    reconnecting[job.id] = nil
                    defer { pump() }
                    guard !Task.isCancelled, !stopping, let index = jobs.firstIndex(where: { $0.id == job.id && $0.state == "Active" }) else {
                        if let replacement { SocialAccess.grants[replacement] = nil }
                        return
                    }
                    SocialAccess.grants[id] = nil
                    if let replacement { jobs[index].socialGrant = replacement }
                    start(jobs[index])
                }
            } else { start(job) }
            if job.lane == "Background" && jobs[i].state == "Active" { backgroundBusy = true }
        }
        save()
    }

    func toggle(_ job: Job) {
        guard let i = jobs.firstIndex(where: {$0.id == job.id}) else { return }
        if job.running {
            jobs[i].state = "Paused"
            jobs[i].speed = 0
            reconnecting[job.id]?.cancel()
            if let proc = active[job.id], proc.isRunning { proc.terminate() }
        } else {
            jobs[i].state = "Queued"
        }
        pump()
    }

    func bulk(_ ids:Set<String>, action:String) {
        for i in jobs.indices where ids.contains(jobs[i].id) {
            let item = jobs[i]
            switch action {
            case "Pause" where item.running:
                jobs[i].state = "Paused"
                jobs[i].speed = 0
                reconnecting[item.id]?.cancel()
                if let proc = active[item.id], proc.isRunning { proc.terminate() }
            case "Resume" where item.state == "Paused" || item.state == "Failed":
                jobs[i].state = "Queued"
            default: break
            }
        }
        if action == "Clear" {
            jobs.removeAll { ids.contains($0.id) && $0.state == "Completed" }
        }
        pump()
    }

    func clearCompleted() {
        jobs.removeAll { $0.state == "Completed" }
        save()
    }

    var diagnostics: String {
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "development"
        var lines = ["Current " + version, ProcessInfo.processInfo.operatingSystemVersionString,
                     "Concurrent limit " + String(maxConcurrent), "Connected " + String(!offline)]
        for state in ["Active","Queued","Paused","Scheduled","Completed","Failed"] {
            let counts = ["File","Media","Torrent"].map { kind in
                kind + " " + String(jobs.filter { $0.state == state && $0.kind == kind }.count)
            }
            lines.append(state + " · " + counts.joined(separator:", "))
        }
        return lines.joined(separator:"\n")
    }

    func refreshLocations() {
        var changed = false
        for i in jobs.indices where jobs[i].state == "Completed" {
            var item = jobs[i]
            item.refreshLocation()
            if item.path != jobs[i].path || item.missing != jobs[i].missing || item.bookmark != jobs[i].bookmark {
                jobs[i] = item
                changed = true
            }
        }
        if changed { save() }
    }

    func reveal(_ job: Job) {
        var current = job
        current.refreshLocation()
        guard current.state == "Completed", current.missing != true, let item = current.diskItem else {
            warning = "The downloaded item is no longer at its saved location."
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([item])
    }

    @discardableResult
    func removeIfMissing(_ job: Job) -> Bool {
        guard job.state == "Completed", job.path.hasPrefix("/"),
              FileManager.default.fileExists(atPath:job.folder) else { return false }
        var metadata = stat()
        guard lstat(job.path, &metadata) != 0, errno == ENOENT else { return false }
        remove(job)
        return true
    }

    func remove(_ job: Job, trash: Bool = false) {
        guard let current = jobs.first(where: { $0.id == job.id }) else { return }
        guard active[job.id] == nil, current.state != "Active", current.state == job.state else {
            warning = "The transfer changed. Pause it and try again."
            return
        }
        if trash {
            if removeIfMissing(current) { return }
            guard let file = current.diskItem, file == job.diskItem,
                  let identity = Job.identity(file),
                  current.outputIdentity == nil || current.outputIdentity == identity else {
                warning = "The downloaded item was moved or replaced. Its contents were left untouched."
                return
            }
            do { try FileManager.default.trashItem(at:file, resultingItemURL:nil) }
            catch {
                if !removeIfMissing(current) { warning = error.localizedDescription }
                return
            }
        }
        if let grant = current.socialGrant { SocialAccess.grants[grant] = nil }
        jobs.removeAll { $0.id == job.id }
        save()
        pump()
    }

    func quit() {
        if let termination { NotificationCenter.default.removeObserver(termination) }
        network.cancel()
        for token in powerObservers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        powerObservers.removeAll()
        clock?.invalidate()
        stopping = true
        for task in reconnecting.values { task.cancel() }
        for process in active.values where process.isRunning { process.terminate() }
        save()
    }

    private func start(_ job: Job) {
        let proc = transferWorker(), input = Pipe(), output = Pipe()
        if UserDefaults.standard.bool(forKey:"nativeHTTP") {
            proc.environment?["CURRENT_HTTP"] = Bundle.main.executableURL?.deletingLastPathComponent().appending(path:"CurrentHTTP").path
        }
        proc.environment?["CURRENT_SHARE"] = rateFile.path
        proc.environment?["CURRENT_RESERVATIONS"] = history.deletingLastPathComponent().appending(path:"reservations.sqlite3").path
        if job.kind == "File" { proc.environment?["CURRENT_CONNECTIONS"] = connectionFile.path }
        proc.standardInput = input
        proc.standardOutput = output
        proc.standardError = FileHandle.nullDevice
        do {
            var request = job
            if policy.lowPower { request.connections = min(2,job.connections ?? 2) }
            if job.kind == "File" { request.startConnections = capacity(for:job.url) }
            let data = try SocialAccess.payload(request, link:job.url, grant:job.socialGrant)
            try proc.run()
            active[job.id] = proc
            DispatchQueue.global().async {
                sendPayload(data, to: input.fileHandleForWriting)
                var buffer = Data()
                while true {
                    let chunk = output.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let end = buffer.firstIndex(of: 10) {
                        if let event = try? JSONDecoder().decode(Update.self, from: buffer[..<end]) {
                            DispatchQueue.main.async { self.apply(event, job.id) }
                        }
                        buffer.removeSubrange(...end)
                    }
                }
                proc.waitUntilExit()
                DispatchQueue.main.async {
                    self.active[job.id] = nil
                    if let i = self.jobs.firstIndex(where: {$0.id == job.id}), self.jobs[i].state == "Active" {
                        self.jobs[i].speed = 0
                        self.jobs[i].state = "Failed"
                        self.jobs[i].detail = "Transfer stopped unexpectedly"
                    }
                    self.pump()
                }
            }
        } catch {
            if let i = jobs.firstIndex(where: {$0.id == job.id}) {
                jobs[i].state = "Failed"
                jobs[i].detail = error.localizedDescription
            }
        }
    }

    private func apply(_ event: Update, _ id: String) {
        guard let i = jobs.firstIndex(where: {$0.id == id}) else { return }
        var j = jobs[i]
        if let fresh = event.refreshedURL, j.refreshPage != nil {
            j.url = fresh
        }
        if let path = event.path {
            j.refreshPage = nil
            j.path = path
            j.outputIdentity = Job.identity(URL(filePath:path))
            j.bookmark = try? URL(filePath:path).bookmarkData()
            j.state = "Completed"
            j.speed = 0
            j.detail = ""
            if let grant = j.socialGrant { SocialAccess.grants[grant] = nil; j.socialGrant = nil }
            if !j.url.isEmpty { j.completedSource = j.url }
            j.url = ""
            j.extraTrackers = nil
            j.mirrors = nil
            j.startAt = nil
        } else if j.state != "Active" { return }
        if event.mediaPage == true {
            jobs.remove(at: i)
            j.kind = "Media"
            mediaRequests.append(j)
            save()
            return
        }
        if event.paused == true { j.state = "Paused"; j.speed = 0 }
        if let error = event.error {
            j.state = "Failed"
            j.detail = error
            j.speed = 0
        }
        if let count = event.suggestedConnections, j.mirrors == nil {
            rememberCapacity(for:j.url,count:count)
        }
        j.uploaded = event.uploaded ?? event.swarm?.uploaded ?? j.uploaded
        j.uploadSpeed = j.state == "Active" ? event.uploadSpeed ?? j.uploadSpeed : nil
        j.peerRates = j.state == "Active" ? event.peerRates ?? j.peerRates : nil
        j.requestsInFlight = j.state == "Active" ? event.requestsInFlight ?? j.requestsInFlight : nil
        j.swarm = event.path == nil ? event.resolvedSwarm(previous:j.swarm) : nil
        j.segmentMap = event.path == nil ? event.segmentMap ?? j.segmentMap : nil
        j.torrentStatus = event.torrentStatus ?? j.torrentStatus
        j.detail = event.detail ?? j.detail
        if j.saveName == nil || event.path != nil { j.name = event.name ?? j.name }
        j.speed = event.speed ?? j.speed
        j.done = event.done ?? j.done
        j.total = event.total ?? j.total
        if jobs[i] != j { jobs[i] = j }
        if event.path != nil || event.error != nil {
            save()
            if event.path != nil { completionAction(j) }
            if UserDefaults.standard.bool(forKey:"notifyFinished") {
                let content = UNMutableNotificationContent()
                content.title = event.path != nil ? "Download complete" : "Download failed"
                content.body = j.name
                content.categoryIdentifier = event.path != nil ? "complete" : "failure"
                if event.path != nil && UserDefaults.standard.bool(forKey:"completionSound") { content.sound = .default }
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:j.id,content:content,trigger:nil))
            }
        }
    }
}


// Cancelling inspection can close the reader before the background write starts.
func sendPayload(_ data: Data, to handle: FileHandle) {
    defer { try? handle.close() }
    guard fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { return }
    try? handle.write(contentsOf: data)
}

func transferWorker() -> Process {
    let proc = Process()
    let tools = Bundle.main.resourceURL!.appending(path:"runtime/bin")
    let embedded = FileManager.default.isExecutableFile(atPath:tools.appending(path:"python").path)
    proc.executableURL = embedded ? tools.appending(path:"python") : Bundle.main.bundleURL.deletingLastPathComponent().appending(path: ".venv/bin/python")
    proc.arguments = ["-IB", Bundle.main.resourceURL!.appending(path: "worker.py").path]
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = embedded ? tools.path + ":/usr/bin:/bin" : "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
    env["CURRENT_EXIT_WITH_APP"] = "1"
    env["CURRENT_MEDIA_ENGINE"] = URL.applicationSupportDirectory.appending(path:"Current/MediaEngine").path
    proc.environment = env
    return proc
}

struct TorrentWatch {
    private var previous: [URL:String]?
    private var handled = [URL:String]()
    static func scan(_ folder:URL) -> [URL:String]? {
        let keys:Set<URLResourceKey> = [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles) else { return nil }
        var found = [URL:String]()
        for url in urls where url.pathExtension.lowercased() == "torrent" {
            guard let value = try? url.resourceValues(forKeys:keys), value.isRegularFile == true, value.isSymbolicLink != true,
                  let size = value.fileSize, size > 0, let date = value.contentModificationDate else { continue }
            found[url] = "\(size)-\(date.timeIntervalSince1970)"
        }
        return found
    }
    mutating func changes(_ files:[URL:String], capacity:Int) -> [URL] {
        defer { previous = files }
        guard let previous else { handled = files; return [] }
        handled = handled.filter { files[$0.key] != nil }
        let ready = files.keys.filter { files[$0] == previous[$0] && handled[$0] != files[$0] }
            .sorted { $0.path < $1.path }.prefix(capacity)
        for url in ready { handled[url] = files[url] }
        return Array(ready)
    }
}

// RSS download enclosures and magnet links only. Never fetch external XML entities.
final class DownloadFeed: NSObject, XMLParserDelegate {
    private var found = [String]()
    private var field = ""
    private var text = ""
    func parser(_ parser: XMLParser, didStartElement elementName:String, namespaceURI:String?, qualifiedName:String?, attributes attr:[String:String] = [:]) {
        field = elementName.lowercased()
        text = ""
        if field == "enclosure" || (field == "link" && attr["rel"] == "enclosure") {
            append(attr["url"] ?? attr["href"] ?? "")
        }
    }
    func parser(_ parser:XMLParser, foundCharacters string:String) {
        if text.count < 32768 { text += string }
    }
    func parser(_ parser:XMLParser,didEndElement elementName:String,namespaceURI:String?,qualifiedName:String?) {
        if field == "link" || field.hasSuffix("magneturi") {
            let link = text.trimmingCharacters(in:.whitespacesAndNewlines)
            if link.hasPrefix("magnet:?") { append(link) }
        }
        field = ""
    }
    private func append(_ link:String) {
        guard found.count < 200, link.utf8.count < 32768, let url = URL(string:link),
              url.user == nil, url.password == nil, !found.contains(link) else { return }
        if (url.scheme == "https" && url.host != nil) || link.hasPrefix("magnet:?xt=urn:bt") { found.append(link) }
    }
    static func parse(_ data:Data, filter:String) -> [String]? {
        guard data.count <= 2_000_000, let source = String(data:data,encoding:.utf8),
              !source.uppercased().contains("<!DOCTYPE") else { return nil }
        let reader = DownloadFeed()
        let parser = XMLParser(data:data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse() else { return nil }
        return reader.found.filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }
    }
}

enum DownloadRules {
    static let categories = ["Videos","Music","Installers","Documents","Archives","Images","Torrents","Other"]
    static func category(_ url:String,kind:String,quality:String) -> String {
        if kind == "Torrent" { return "Torrents" }
        if kind == "Media" {
            return ["MP3","Audio","M4A","FLAC","WAV","Opus"].contains(quality) ? "Music" : "Videos"
        }
        switch URL(string:url)?.pathExtension.lowercased() {
        case "mp4","mkv","webm","mov","avi","m4v","wmv": return "Videos"
        case "mp3","wav","flac","ogg","m4a","aac","opus": return "Music"
        case "dmg","pkg","exe","deb","rpm","apk": return "Installers"
        case "doc","docx","pdf","epub","xlsx","pptx","csv","txt": return "Documents"
        case "zip","7z","gz","tar","rar","xz","bz2": return "Archives"
        case "png","jpeg","jpg","gif","heic","webp": return "Images"
        case "torrent": return "Torrents"
        default: return "Other"
        }
    }
    static func folder(_ link:String,kind:String,quality:String,defaults:UserDefaults = .standard) -> URL? {
        let host = URL(string:link)?.host?.lowercased() ?? ""
        let category = category(link,kind:kind,quality:quality)
        let rules = defaults.dictionary(forKey:"destinationRules") as? [String:String] ?? [:]
        guard let path = rules["host:"+host] ?? rules[category], path.hasPrefix("/") else { return nil }
        return URL(filePath:path)
    }
}

struct TransferPolicy: Equatable {
    let metered, lowPower: Bool
    let start, end: Int
    var open:Bool
    static func allowed(_ hour:Int, start:Int, end:Int) -> Bool {
        if start == end { return true }
        return start < end ? hour >= start && hour < end : hour >= start || hour < end
    }
    init() { metered = false; lowPower = false; start = 0; end = 0; open = true }
    init(expensive:Bool, saving:Bool, time:Date = Date(), settings:UserDefaults = .standard) {
        metered = expensive && settings.bool(forKey:"pauseMetered")
        lowPower = saving && settings.bool(forKey:"lowPowerTransfers")
        start = settings.integer(forKey:"windowStart")
        end = settings.integer(forKey:"windowEnd")
        open = Self.allowed(Calendar.current.component(.hour,from:time),start:start,end:end)
    }
    var waiting:Bool { metered || !open }
}
