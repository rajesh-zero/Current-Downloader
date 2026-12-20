import Foundation

struct Playlist: Decodable {
    let links: [String]
    let titles: [String:String]?
    let truncated: Bool
}
struct TorrentEntry: Decodable, Identifiable {
    let id, size: Int
    let name: String
}
struct TorrentInfo: Decodable {
    let title, fingerprint: String
    let files: [TorrentEntry]
}

struct StreamChoice: Decodable, Identifiable {
    let id, label: String
    let audioOnly, combined: Bool
}
struct MediaInfo: Decodable {
    let thumbnail: String?
    let estimatedBytes: Int?
    let streams: [StreamChoice]?
    let title: String
    let heights: [Int]
    let subtitles: [String]
    let creator, duration: String?
    let audio: Bool
}

@MainActor final class MediaInspector: ObservableObject {
    @Published private(set) var playlist: Playlist?
    @Published private(set) var torrent: TorrentInfo?
    @Published private(set) var info: MediaInfo?
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    @Published private(set) var direct = false
    @Published private(set) var storyBrowser: SocialBrowser?
    private var delayed: Task<Void, Never>?
    private var fallback: (() -> Void)?
    private var worker: Process?

    func reset() {
        fallback = nil
        delayed?.cancel()
        delayed = nil
        storyBrowser?.web.stopLoading()
        storyBrowser = nil
        direct = false
        if let worker, worker.isRunning { worker.terminate() }
        worker = nil
        loading = false
        info = nil
        torrent = nil
        playlist = nil
        error = nil
    }

    func inspect(_ link: String, automatic: Bool = false, debounce: Bool = false, grant:String? = nil,
                 onAccess: ((String) -> Void)? = nil) {
        reset()
        loading = true
        delayed = Task { [weak self] in
            if debounce {
                do { try await Task.sleep(for:.milliseconds(350)) } catch { return }
            }
            guard let self, !Task.isCancelled else { return }
            var access = grant
            if grant == nil, let onAccess, let site = SocialSite.match(link), SocialSite.isMediaPage(link) {
                var video: String?
                if SocialSite.storyPath(link) != nil {
                    let browser = SocialBrowser(site:site, link:link, automatic:true)
                    storyBrowser = browser
                    video = await browser.resolveStory()
                    guard !Task.isCancelled else { return }
                    storyBrowser = nil
                    if video == nil && site == .facebook {
                        loading = false
                        error = browser.message.isEmpty ? "No downloadable video found. Open Facebook to check your sign-in or whether this Story is still available." : browser.message
                        return
                    }
                }
                let cookies = video == nil ? await SocialAccess.existingSession(site) : []
                guard !Task.isCancelled else { return }
                if video != nil || !cookies.isEmpty {
                    access = SocialAccess.authorize(page:link,cookies:cookies,video:video)
                    if let access { onAccess(access) }
                }
            }
            guard !Task.isCancelled else { return }
            if let site = SocialSite.match(link), SocialSite.reelID(link) != nil, let onAccess {
                let previous = access
                fallback = { [weak self] in
                    guard let self else { return }
                    delayed = Task { [weak self] in
                        guard let self else { return }
                        let browser = SocialBrowser(site:site,link:link,automatic:true)
                        storyBrowser = browser
                        let video = await browser.resolveReel()
                        guard !Task.isCancelled else { return }
                        storyBrowser = nil
                        guard let video, let id = SocialAccess.authorize(page:link,cookies:[],video:video) else {
                            loading = false
                            error = "Couldn’t find the requested Reel. Check your sign-in or open the original post."
                            return
                        }
                        if let previous { SocialAccess.grants[previous] = nil }
                        onAccess(id)
                        start(link,action:"inspect",grant:id)
                    }
                }
            }
            start(link,action:automatic ? "detect" : "inspect",grant:access)
        }
    }

    func inspectTorrent(_ link: String) {
        reset()
        loading = true
        start(link, action:"torrent")
    }

    func inspectPlaylist(_ link: String) {
        reset()
        loading = true
        start(link, action:"playlist")
    }

    private func start(_ link: String, action: String, grant:String? = nil) {
        let process = transferWorker()
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            let data = try SocialAccess.payload(["action":action, "url":link],link:link,grant:grant)
            try process.run()
            worker = process
            DispatchQueue.global().async { [weak self] in
                sendPayload(data, to: input.fileHandleForWriting)
                let response = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let line = response.split(separator: 10).last ?? Data()
                let result = try? JSONDecoder().decode(MediaInfo.self, from: line)
                let torrent = try? JSONDecoder().decode(TorrentInfo.self, from: line)
                let playlist = try? JSONDecoder().decode(Playlist.self, from: line)
                let failure = try? JSONDecoder().decode(Update.self, from: line)
                Task { @MainActor [weak self] in
                    guard let self, self.worker === process else { return }
                    self.worker = nil
                    let fallback = self.fallback
                    self.fallback = nil
                    if result == nil, let fallback { fallback(); return }
                    self.loading = false
                    self.playlist = playlist
                    self.torrent = torrent
                    self.info = result
                    self.direct = failure?.direct == true
                    if result == nil && torrent == nil && playlist == nil && !self.direct {
                        self.error = failure?.error ?? "Couldn’t read the available formats."
                    }
                }
            }
        } catch {
            loading = false
            self.error = error.localizedDescription
        }
    }
}
