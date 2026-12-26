import LocalAuthentication
import AVKit
import SwiftUI
import UserNotifications
import SafariServices

struct SpeedGraph: View {
    @ObservedObject var history: SpeedHistory
    var hideIdle = false

    var body: some View {
        if !hideIdle || history.rates.contains(where: { $0 > 0 }) {
            ActivityGraph(samples:history.rates)
                .help("Last 60 seconds • peak " + bytes(history.rates.max() ?? 0) + "/s")
        }
    }
}

struct ActivityGraph: View {
    let samples: [Int]
    var body: some View {
        Canvas { ctx, size in
            let values = Array(repeating: 0, count: max(0,60-samples.count)) + samples
            let peak = Double(max(1,values.max() ?? 0))
            var path = Path()
            for (i, value) in values.enumerated() {
                let point = CGPoint(x: CGFloat(i) * size.width / 59, y: size.height - 1 - (size.height - 3) * Double(value) / peak)
                if i == 0 { path.move(to:point) } else { path.addLine(to:point) }
            }
            ctx.stroke(path, with: .color(.accentColor), lineWidth: 1.5)
            path.addLine(to: CGPoint(x:size.width, y:size.height))
            path.addLine(to: CGPoint(x:0, y:size.height))
            path.closeSubpath()
            ctx.fill(path, with:.linearGradient(Gradient(colors:[.accentColor.opacity(0.32),.accentColor.opacity(0.03)]),
                startPoint:.zero,endPoint:CGPoint(x:0,y:size.height)))
        }.frame(height:36).accessibilityLabel("Download speed over the last minute")
    }
}

struct QueueActions: View {
    @ObservedObject var store: QueueStore
    var body: some View {
        ForEach(QueueStore.lanes,id:\.self) { lane in
            Menu(lane) {
                let ids = Set(store.jobs.filter { $0.lane == lane }.map(\.id))
                Button("Pause Queue") { store.bulk(ids,action:"Pause") }
                Button("Resume Queue") { store.bulk(ids,action:"Resume") }
            }
        }
        Toggle("Sleep Mac After Queue Finishes Once",isOn:$store.sleepAfterQueue)
        Toggle("Show Shut Down Dialog After Queue Finishes Once",isOn:$store.shutdownDialog)
        Button("Pause All", systemImage:"pause.fill") { store.pauseAll() }
            .disabled(!store.jobs.contains(where: { $0.running }))
        Button("Resume All", systemImage:"play.fill") { store.resumeAll() }
            .disabled(!store.jobs.contains(where: { $0.state == "Paused" }))
        Button("Retry Failed", systemImage:"arrow.clockwise") { store.retryFailures() }
            .disabled(!store.jobs.contains(where: { $0.state == "Failed" }))
    }
}

struct TrayTransfer: View {
    let job: Job
    let toggle: () -> Void
    private var paused: Bool { job.state == "Paused" }
    private var processing: Bool { job.detail.hasPrefix("Processing") || job.detail.hasPrefix("Converting") || job.detail.hasPrefix("Packaging") }
    private var fraction: Double { min(1, Double(job.done) / Double(max(job.total,1))) }
    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:7) {
                Image(systemName:symbols[job.kind]!).foregroundStyle(colors[job.kind]!).frame(width:15)
                Text(job.name).font(.system(size:13,weight:.medium)).lineLimit(1).truncationMode(.middle).help(job.name)
                Spacer(minLength:2)
                if paused {
                    Text("Paused").foregroundStyle(.secondary).font(.caption)
                } else if job.total > 0 {
                    Text(fraction,format:.percent.precision(.fractionLength(1))).font(.subheadline.weight(.medium)).monospacedDigit()
                }
                Button(action:toggle) {
                    Image(systemName:paused ? "play.fill" : "pause.fill").font(.system(size:11)).frame(width:21,height:21)
                        .background(.quaternary,in:Circle())
                }.buttonStyle(.plain).help(paused ? "Resume" : "Pause")
            }
            if job.total > 0 {
                ProgressView(value:fraction).progressViewStyle(.linear).controlSize(.mini)
                    .tint(paused ? Color.secondary : Color.accentColor)
            } else if !paused {
                ProgressView().progressViewStyle(.linear).controlSize(.mini)
            }
            HStack(spacing:7) {
                if job.total > 0 {
                    Text("\(bytes(job.done)) / \(bytes(job.total))")
                } else if job.done > 0 {
                    Text(bytes(job.done))
                } else if job.kind != "Torrent" {
                    Text(job.detail).lineLimit(1)
                }
                Spacer(minLength:1)
                if !paused && !processing {
                    Text(bytes(job.speed) + "/s").foregroundStyle(.primary)
                    if let eta = job.remaining { Text(eta + " left") }
                }
            }.font(.system(size:11)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            if job.kind == "Torrent" && !job.detail.isEmpty && !paused {
                Text(job.detail).font(.system(size:11)).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(2).help(job.detail)
            }
        }
    }
}

struct Tray: View {
    @ObservedObject var store: QueueStore
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        var active = [Job](), paused = [Job](), totals = [String:Int]()
        for job in store.jobs {
            totals[job.state,default:0] += 1
            if job.state == "Active" { active.append(job) }
            if job.state == "Paused" { paused.append(job) }
        }
        let displayed = active + paused
        let counts = ["Active","Queued","Paused","Scheduled","Failed"].compactMap { state in
            totals[state].map { "\($0) \(state.lowercased())" }
        }.joined(separator:"  ·  ")
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("Current").font(.headline)
                Spacer()
                Label(bytes(store.speed)+"/s",systemImage:"arrow.down").monospacedDigit()
            }
            if !counts.isEmpty { Text(counts).font(.caption).foregroundStyle(.secondary) }
            SpeedGraph(history:store.speedHistory)
            if displayed.isEmpty { Text("No active downloads").foregroundStyle(.secondary) }
            else {
                ScrollView {
                    VStack(alignment:.leading,spacing:9) {
                        ForEach(displayed) { job in
                            if job.id != displayed.first?.id { Divider() }
                            TrayTransfer(job:job) { store.toggle(job) }
                        }
                    }
                }.scrollBounceBehavior(.basedOnSize).frame(maxHeight:335).fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            HStack {
                Button("Open Current") { openWindow(id:"main"); NSApp.activate(ignoringOtherApps:true) }
                Spacer()
                Menu("Queue") { QueueActions(store:store) }.fixedSize()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }.padding(15).frame(width:366)
    }
}

extension QueueStore {
    func requestHistoryProtection(_ enabled: Bool) async throws {
        try await changeHistoryEncryption(enabled) {
            let reason = enabled
                ? "Encrypt Current’s download history and use your login Keychain."
                : "Turn off encryption and save Current’s history, including private links, in plain text."
            return try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason:reason)
        }
    }
}

private struct HistorySettings: View {
    @ObservedObject var store: QueueStore
    @LocalState private var message: String?

    var body: some View {
        Section("Download history") {
            if let encrypted = store.historyEncrypted {
                Toggle("Encrypt download history", isOn: Binding(get: { encrypted }, set: change))
                    .disabled(store.changingProtection)
                Text(encrypted
                     ? "The key is stored in your login Keychain. Turning this off saves your queue and private links in plain text."
                     : "History may contain private links and file paths. Turn on encryption to protect it with your login Keychain.")
                    .font(.caption).foregroundStyle(.secondary)
                if let message { Text(message).font(.caption).foregroundStyle(.red) }
            } else {
                Text("History is unavailable. Reopen Current to try again.")
            }
        }
    }

    private func change(_ enabled: Bool) {
        message = nil
        Task { @MainActor in
            do {
                try await store.requestHistoryProtection(enabled)
            } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
                return
            } catch { message = error.localizedDescription }
        }
    }
}

struct Preferences: View {
    @ObservedObject var store: QueueStore
    @AppStorage("destination") var destination = ""
    @AppStorage("nativeHTTP") var nativeHTTP = false
    @LocalState var feedURL = UserDefaults.standard.string(forKey:"downloadFeed") ?? ""
    @LocalState var feedFilter = UserDefaults.standard.string(forKey:"feedFilter") ?? ""
    @AppStorage("syncFolder") var syncFolder = ""
    @AppStorage("phoneInbox") var phoneInbox = ""
    @AppStorage("watchTorrents") var watchPath = ""
    @AppStorage("connectionBudget") var connectionBudget = 24
    @AppStorage("connectionCount") var connections = 4
    @AppStorage("limitKiB") var limit = 0
    @AppStorage("preferredVideoFormat") var format = "mp4"
    @AppStorage("organize") var organize = false
    @AppStorage("showTray") var showTray = true
    @AppStorage("trayOnly") var trayOnly = false
    @AppStorage("batchKey") var batchKey = "b"
    @AppStorage("pauseKey") var pauseKey = "p"
    @AppStorage("trayRate") var trayRate = true
    @AppStorage("dockProgress") var dockProgress = true
    @AppStorage("uploadKiB") var upload = 1024
    @AppStorage("seedRatio") var ratio = 0.0
    @AppStorage("seedMinutes") var seed = 0
    @AppStorage("completionSound") var completionSound = false
    @AppStorage("notifyFinished") var notify = false
    @LocalState var denied = false
    @LocalState var safariStatus = "Checking Safari…"
    private let safariID = "local.current.transfers.Safari"
    private func refreshSafari() {
        SFSafariExtensionManager.getStateOfSafariExtension(withIdentifier:safariID) { state, _ in
            safariStatus = state?.isEnabled == true ? "Safari extension enabled" : "Enable Send to Current in Safari and allow access on video sites."
        }
    }
    @AppStorage("rememberSites") var rememberSites = true
    @AppStorage("autoInspect") var autoInspect = true
    var body: some View {
        Form {
            DisclosureGroup("Transfer statistics") {
                TransferStatistics(store:store,history:store.speedHistory)
            }
            Section("Downloads") {
                LoginSettings()
                SpotlightSettings(store:store)
                HStack {
                    Label(QueueStore.destination,systemImage:"folder").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        if panel.runModal() == .OK, let url = panel.url { destination = url.path }
                    }
                }
                Toggle("Sort new downloads into Files, Media and Torrents folders", isOn:$organize)
                Toggle("Show Current in the menu bar",isOn:$showTray)
                    .onChange(of:showTray) { _, shown in
                        if !shown { trayOnly = false }
                        CurrentLifecycle.updateDock()
                    }
                if showTray {
                    Toggle("Hide Dock icon even when the main window is open",isOn:$trayOnly)
                        .onChange(of:trayOnly) { _,_ in CurrentLifecycle.updateDock() }
                }
                if showTray { Toggle("Show speed in the menu bar while downloading",isOn:$trayRate) }
                Toggle("Show transfer progress on the Dock icon",isOn:$dockProgress)
                Toggle("Notify when a job finishes or fails",isOn:$notify)
                    .onChange(of:notify) { _, enabled in
                        if enabled {
                            Task { @MainActor in
                                let granted = try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert])
                                denied = granted != true
                                if denied { notify = false }
                            }
                        }
                    }
                if notify { Toggle("Play a sound on completion",isOn:$completionSound) }
                if denied { Text("Allow notifications for Current in System Settings.").font(.caption) }
                Toggle("Automatically inspect pasted and browser media links",isOn:$autoInspect)
                Picker("Video format",selection:$format) {
                    Text("MP4").tag("mp4"); Text("MKV").tag("mkv"); Text("Original").tag("original")
                }
            }
            HistorySettings(store:store)
            TransferSchedule()
            FolderRules()
            Section("Keyboard shortcuts") {
                Picker("Batch Download",selection:$batchKey) {
                    ForEach(["b","j","k"],id:\.self) { Text("⇧⌘" + $0.uppercased()) }
                }
                Picker("Pause All",selection:$pauseKey) {
                    ForEach(["p","u","y"],id:\.self) { Text("⇧⌘" + $0.uppercased()) }
                }
                Text("Resume All    ⇧⌘R").font(.caption)
            }
            Section("Transfer defaults") {
                Stepper("Concurrent jobs   \(store.maxConcurrent)",value:$store.maxConcurrent,in:1...12)
                Stepper("Maximum connections per file   \(connections)",value:$connections,in:1...16)
                Stepper("Shared HTTP connection target   \(connectionBudget)",value:$connectionBudget,in:12...128)
                    .onChange(of:connectionBudget) { _,_ in store.distributeRate() }
                Toggle("Use macOS HTTPS for files (HTTP/2 and HTTP/3 when available)",isOn:$nativeHTTP)
                RatePicker(limit:$store.globalLimit,title:"Shared download limit")
                RatePicker(limit:$limit)
                TorrentLimits(upload:$upload,seed:$seed,ratio:$ratio)
            }
            SignedUpdateSettings()
            Section("Media engine") { EngineControl() }
            Section("Facebook and Instagram") {
                Toggle("Remember sign-ins on this Mac",isOn:$rememberSites)
                    .onChange(of:rememberSites) { _, _ in
                        SocialAccess.forget(.facebook)
                        SocialAccess.forget(.instagram)
                    }
                Text("Changing this setting clears both sessions. Sites can expire a sign-in.").font(.caption).foregroundStyle(.secondary)
                HStack {
                    ForEach([SocialSite.facebook, .instagram]) { site in
                        Button("Clear " + site.title + " Session") { SocialAccess.forget(site) }
                    }
                }
            }
            Section("Sync preferences across Macs") {
                Text("Choose the same iCloud Drive folder on both Macs. An existing Current settings file takes priority. Only media format, MP3 rate, row style, sorting, speed display and Dock badge sync.").font(.caption)
                HStack {
                    Button("Choose Sync Folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        if panel.runModal() == .OK, let path = panel.url?.path { syncFolder = path }
                    }
                    if !syncFolder.isEmpty {
                        Text(syncFolder).lineLimit(1).truncationMode(.middle)
                        Button("Stop") { syncFolder = "" }
                    }
                }
                if !store.syncError.isEmpty { Text(store.syncError).font(.caption).foregroundStyle(.red) }
            }
            Section("iPhone handoff") {
                if let resources = Bundle.main.resourceURL,
                   FileManager.default.fileExists(atPath: resources.appending(path:"Browser/iPhone/Send to Current.shortcut").path) {
                    Button("Open Send to Current Shortcut…") { openBrowserFiles("iPhone/Send to Current.shortcut") }
                } else {
                    Button("iPhone Setup Instructions…") { openBrowserFiles("iPhone/Setup.md") }
                }
                Text("Choose a dedicated iCloud Drive folder on both devices. Shared links are plain text in that folder. Current asks before contacting a site.").font(.caption)
                HStack {
                    Button("Choose Inbox…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        if panel.runModal() == .OK, let url = panel.url {
                            phoneInbox = url.path
                            store.checkPhone(force:true)
                        }
                    }
                    if !phoneInbox.isEmpty {
                        Button("Check Now") { store.checkPhone(force:true) }
                        Button("Stop") { phoneInbox = ""; store.phoneStatus = "" }
                    }
                }
                if !phoneInbox.isEmpty {
                    Text(phoneInbox).font(.caption).lineLimit(1).truncationMode(.middle)
                    Text(store.phoneStatus).font(.caption)
                }
            }
            Section("Feed subscription") {
                TextField("HTTPS feed URL",text:$feedURL)
                TextField("URL contains (optional)",text:$feedFilter)
                HStack {
                    Button("Subscribe") {
                        UserDefaults.standard.set(feedURL,forKey:"downloadFeed")
                        UserDefaults.standard.set(feedFilter,forKey:"feedFilter")
                        UserDefaults.standard.removeObject(forKey:"feedSeen")
                        store.checkFeed(force:true)
                    }.disabled(URL(string:feedURL)?.scheme != "https")
                    Button("Check Now") { store.checkFeed(force:true) }
                    Button("Unsubscribe") {
                        for key in ["downloadFeed","feedFilter","feedSeen"] { UserDefaults.standard.removeObject(forKey:key) }
                        feedURL = ""; feedFilter = ""; store.feedStatus = ""
                    }
                }
                Text(store.feedStatus.isEmpty ? "Review new HTTPS enclosures and magnet links every 30 minutes. Use a public feed. URLs are stored locally." : store.feedStatus).font(.caption)
            }
            Section("Torrent links") {
                HStack {
                    Button("Watch Folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        if panel.runModal() == .OK, let path = panel.url?.path { watchPath = path }
                    }
                    if !watchPath.isEmpty {
                        Text(watchPath).lineLimit(1).truncationMode(.middle)
                        Button("Stop") { watchPath = "" }
                    }
                }
                Text("New .torrent files appear for review while Current is running. Existing files are skipped.").font(.caption)

                Button("Make Current the default for magnet links…") {
                    NSWorkspace.shared.setDefaultApplication(at:Bundle.main.bundleURL, toOpenURLsWithScheme:"magnet") { error in
                        if let error { DispatchQueue.main.async { NSApp.presentError(error) } }
                    }
                }
                Text("Opens a download review in Current when you click a magnet link.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Browser integration") {
                ChromePairing()
                Text(safariStatus).font(.caption).foregroundStyle(.secondary)
                    .onAppear { refreshSafari() }
                    .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in refreshSafari() }
                HStack {
                    Button("Safari Extensions…") {
                        SFSafariApplication.showPreferencesForExtension(withIdentifier:safariID) { error in
                            if error != nil { DispatchQueue.main.async { openBrowserFiles("Setup.html") } }
                        }
                    }
                    Button("Setup guide") { openBrowserFiles("Setup.html") }
                    Button("Extension folder") { openBrowserFiles("") }
                }
            }
        }.formStyle(.grouped).frame(width:530,height:570)
    }
}

func openBrowserFiles(_ name:String) {
    NSWorkspace.shared.open(Bundle.main.resourceURL!.appending(path:"Browser").appending(path:name))
}

struct RatePicker: View {
    @Binding var limit:Int
    var title = "Download limit per job"
    var body: some View {
        Picker(title,selection:$limit) {
            Text("Unlimited").tag(0)
            ForEach([128,256,512,1024,2048,5120,10240,20480,51200],id:\.self) { value in
                Text(value < 1024 ? "\(value) KiB/s" : "\(value/1024) MiB/s").tag(value)
            }
        }
    }
}

struct TorrentLimits: View {
    @Binding var upload:Int
    @Binding var seed:Int
    @Binding var ratio:Double
    var body: some View {
        Picker("Upload limit per torrent",selection:$upload) {
            ForEach([16,32,64,128,256,512,1024,2048,5120],id:\.self) { Text("\($0) KiB/s") }
        }
        Picker("Seed after download",selection:$seed) {
            Text("Stop at completion").tag(0)
            ForEach([5,15,30,60,120], id:\.self) { Text("\($0) minutes") }
        }
        if seed > 0 {
            Picker("Stop earlier at upload ratio",selection:$ratio) {
                Text("Time only").tag(0.0)
                ForEach([0.25,0.5,1.0,1.5,2.0,3.0],id:\.self) { value in Text(value.formatted()).tag(value) }
            }
        }
    }
}

struct TorrentSelection: View {
    let info: TorrentInfo
    @Binding var selection: Set<Int>
    @Binding var urgent: Set<Int>
    var body: some View {
        VStack(alignment:.leading, spacing:6) {
            HStack {
                Text("\(selection.count) of \(info.files.count) files  ·  " + bytes(info.files.reduce(0){ $0 + (selection.contains($1.id) ? $1.size : 0) }))
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button("All") { selection = Set(info.files.map(\.id)) }
                Button("None") { selection.removeAll() }
            }.controlSize(.small)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:6) {
                    ForEach(info.files) { entry in
                        HStack {
                            Toggle(entry.name, isOn:Binding(get:{ selection.contains(entry.id) },set:{ on in
                                if on { selection.insert(entry.id) } else { selection.remove(entry.id) }
                            })).lineLimit(1).truncationMode(.middle).help(entry.name)
                            Spacer()
                            Button {
                                if urgent.contains(entry.id) { urgent.remove(entry.id) } else { urgent.insert(entry.id) }
                            } label: {
                                Image(systemName:urgent.contains(entry.id) ? "star.fill" : "star")
                            }.buttonStyle(.borderless).disabled(!selection.contains(entry.id)).help("Prioritize this file")
                            Text(bytes(entry.size)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.padding(8)
            }.frame(height:min(122, CGFloat(info.files.count)*24+14)).background(.quaternary,in:RoundedRectangle(cornerRadius:8))
        }
    }
}

struct BatchView: View {
    @Environment(\.dismiss) private var dismiss
    @LocalState var input = ""
    @StateObject private var inspector = MediaInspector()
    @LocalState var playlistLink = ""
    @LocalState var lane = "Main"
    @LocalState var skipped = Set<String>()
    @LocalState var titles: [String:String] = [:]
    @LocalState var reviewing = false
    private var selected: [String] { links.filter { !skipped.contains($0) } }
    @LocalState var quality = "Best"
    @LocalState var media = false
    @LocalState var folder = URL(filePath:QueueStore.destination)
    @AppStorage("preferredVideoFormat") var format = "mp4"
    let submit: ([Job])->Void
    var links:[String] {
        var seen = Set<String>()
        return input.split(whereSeparator: \.isNewline).compactMap { raw in
            let link = raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard let url = URL(string:link), ["http","https"].contains(url.scheme ?? ""),
                  url.host != nil, url.user == nil, seen.insert(link).inserted else { return nil }
            return link
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Batch Download").font(.title2.bold())
            Text("Paste one HTTP or HTTPS link per line. Duplicate and invalid links are skipped.").foregroundStyle(.secondary)
            HStack {
                TextField("Playlist URL (optional)", text:$playlistLink).textFieldStyle(.roundedBorder)
                    .onChange(of:playlistLink) { _, _ in inspector.reset() }
                if inspector.loading {
                    ProgressView().controlSize(.small)
                    Button("Stop") { inspector.reset() }
                } else {
                    Button("Import Playlist") { inspector.inspectPlaylist(playlistLink) }
                        .disabled(!["http","https"].contains(URL(string:playlistLink)?.scheme ?? ""))
                }
            }
            if let error = inspector.error { Text(error).font(.caption).foregroundStyle(.red).lineLimit(2) }
            if inspector.playlist?.truncated == true { Text("Imported up to the first 200 entries.").font(.caption) }
            HStack {
                Picker("View",selection:$reviewing) {
                    Text("Edit links").tag(false)
                    Text("Select items").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width:200)
                Spacer()
                if reviewing {
                    Button("All") { skipped.removeAll() }
                    Button("None") { skipped = Set(links) }
                }
            }
            if reviewing {
                List(links,id:\.self) { link in
                    Toggle(isOn:Binding(get:{!skipped.contains(link)},set:{ include in
                        if include { skipped.remove(link) } else { skipped.insert(link) }
                    })) {
                        Text(titles[link] ?? URL(string:link)?.lastPathComponent ?? link).lineLimit(1)
                        Text(URL(string:link)?.host ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(height:160)
            } else {
                TextEditor(text:$input).font(.system(.body,design:.monospaced)).frame(height:160).border(.quaternary)
            }
            Picker("Queue",selection:$lane) {
                ForEach(QueueStore.lanes,id:\.self) { Text($0) }
            }
            Toggle("Treat all links as media",isOn:$media)
            if media {
                Picker("Quality",selection:$quality) {
                    Text("Best video · " + format.uppercased()).tag("Best")
                    ForEach(["2160","1080","720"],id:\.self) { Text("Up to " + $0 + "p") }
                    ForEach(audioQualities,id:\.self) { Text("Audio only · " + ($0 == "Audio" ? "Best available" : $0)) }
                }
            }
            HStack {
                Label(folder.path,systemImage:"folder").lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Change…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    if panel.runModal() == .OK, let url = panel.url { folder = url }
                }
            }
            HStack {
                Text("\(selected.count) of \(links.count) selected").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add to Queue") {
                    submit(selected.map { link in
                        let url = URL(string:link)!
                        return Job(url:link,kind:media ? "Media" : "File",quality:media ? quality : "Best",folder:folder.path,
                                   name:url.lastPathComponent.isEmpty ? url.host ?? "Download" : url.lastPathComponent,
                                   queueName:lane,videoFormat:media ? format : nil)
                    })
                    dismiss()
                }.disabled(selected.isEmpty || inspector.loading).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:540)
        .onChange(of:inspector.playlist?.links) { _, links in
            if let links {
                titles.merge(inspector.playlist?.titles ?? [:]) { _, new in new }
                reviewing = true
                input = ([input] + links).filter { !$0.isEmpty }.joined(separator:"\n")
                media = true
            }
        }
        .onDisappear { inspector.reset() }
    }
}

struct TransferDetails: View {
    @ObservedObject var store: QueueStore
    let id: String
    @Environment(\.dismiss) private var dismiss
    @LocalState private var replacement = ""
    @LocalState private var player: AVPlayer?

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            if let job = store.jobs.first(where: { $0.id == id }) {
                Label(job.name,systemImage:symbols[job.kind]!).font(.title3.bold())
                    .lineLimit(2).truncationMode(.middle)
                Grid(alignment:.leading,horizontalSpacing:18,verticalSpacing:10) {
                    GridRow { Text("Status").foregroundStyle(.secondary); Text(job.state) }
                    if !job.detail.isEmpty {
                        GridRow { Text("Details").foregroundStyle(.secondary); Text(job.detail).lineLimit(5).textSelection(.enabled) }
                    }
                    if job.done > 0 {
                        GridRow { Text("Transferred").foregroundStyle(.secondary); Text(bytes(job.done)) }
                    }
                    if job.speed > 0 {
                        GridRow { Text("Speed").foregroundStyle(.secondary); Text(bytes(job.speed)+"/s") }
                    }
                    if let rate = job.limitKiB, rate > 0 {
                        GridRow { Text("Limit").foregroundStyle(.secondary); Text("\(rate) KiB/s") }
                    }
                    if job.kind == "Torrent" {
                        GridRow { Text("Seeding").foregroundStyle(.secondary); Text("\(job.seedMinutes ?? 0) minutes after download") }
                    }
                    if let digest = job.checksum {
                        GridRow { Text(job.state == "Completed" ? "Verified SHA-256" : "Expected SHA-256").foregroundStyle(.secondary); Text(digest).textSelection(.enabled) }
                    }
                    GridRow {
                        Text("Location").foregroundStyle(.secondary)
                        Text(job.path.isEmpty ? job.folder : job.path).lineLimit(3).textSelection(.enabled)
                    }
                }
                if let link = job.downloadLink { DownloadLinkRow(link:link) }
                if job.kind == "Torrent", ["Paused","Failed"].contains(job.state) {
                    EditTorrent(store:store,job:job)
                }
                if let file = job.previewURL {
                    Button(player == nil ? "Preview partial media" : "Close preview") {
                        if let player { player.pause(); self.player = nil }
                        else { player = AVPlayer(url:file); player?.play() }
                    }
                    if let player {
                        VideoPlayer(player:player).frame(height:158)
                        Text("Playback can stop at missing pieces. Some files need the final piece.").font(.caption)
                    }
                }
                if let swarm = job.swarm {
                    VStack(alignment:.leading,spacing:6) {
                        Text(swarm.health).font(.headline)
                        Text("\(swarm.peers) connected · \(swarm.seeds) seeds · \(swarm.known) known peers")
                        Text("Trackers verified · \(swarm.verified) of \(swarm.trackers)    Uploaded · " + bytes(swarm.uploaded))
                        if let cells = swarm.pieceCells, !cells.isEmpty {
                            TorrentPieceGrid(cells:cells,swarm:swarm,active:job.state == "Active",compact:true)
                        }
                    }.font(.caption)
                }
                if let map = job.segmentMap, job.total > 0 {
                    RangeMap(ranges:map, size:job.total,requests:job.state == "Active" ? job.requestsInFlight ?? [] : [])
                }
                if job.canRefreshLink {
                    Divider()
                    Text("Refresh an expired link").font(.headline)
                    Text(job.kind == "Media" ? "Paste a fresh playlist link from the same server and path. The signed query can change." : "Use a fresh URL for the same server and file path. Partial ranges resume only when the size and strong ETag still match.").font(.caption).foregroundStyle(.secondary)
                    TextField("Fresh download URL",text:$replacement).textFieldStyle(.roundedBorder)
                    Button("Update Link and Retry") {
                        store.refresh(job, with:replacement)
                        dismiss()
                    }.disabled(!store.validReplacement(job, replacement))
                }
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(22).frame(width:480).onDisappear { player?.pause(); player = nil }
    }
}

struct RangeMap: View {
    let ranges: [[Int]]
    let size: Int
    var requests: [RangeRequest] = []
    var body: some View {
        let complete = ranges.filter { $0.count == 3 && $0[1] == $0[2] }.count
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Text("\(complete) of \(ranges.count) ranges complete")
                Spacer()
                Text(bytes(size))
            }.font(.caption).foregroundStyle(.secondary)
            Canvas { context, bounds in
                guard size > 0 else { return }
                let scale = bounds.width / CGFloat(size)
                for (index,range) in ranges.enumerated() where range.count == 3 {
                    let x = CGFloat(range[0]) * scale
                    let width = max(0,CGFloat(range[2]-range[0])*scale-1)
                    let done = max(0,min(width,CGFloat(range[1]-range[0])*scale))
                    let request = requests.first { $0.index == index }
                    let color = range[1] == range[2] ? Color.green : request?.tint ?? .secondary
                    let track = CGRect(x:x,y:0,width:width,height:bounds.height)
                    context.fill(Path(track),with:.color(color.opacity(0.17)))
                    let fill = CGRect(x:x,y:0,width:done,height:bounds.height)
                    context.fill(Path(fill),with:.color(color))
                    if let request, done < width {
                        let head = CGRect(x:x+done,y:0,width:min(2,width-done),height:bounds.height)
                        context.fill(Path(head),with:.color(request.tint))
                        if width >= 24 {
                            let label = Text(String(request.number)).font(.caption2.bold()).foregroundColor(.primary)
                            context.draw(label,at:CGPoint(x:x+width/2,y:bounds.height/2))
                        }
                    }
                }
            }.frame(height:requests.isEmpty ? 12 : 20).clipShape(RoundedRectangle(cornerRadius:4))
                .help("Numbers match the active requests in Connections. Green ranges are complete.")
        }
    }
}

private struct EditTorrent: View {
    @ObservedObject var store: QueueStore
    let job: Job
    @StateObject private var inspector = MediaInspector()
    @LocalState private var trackerList = ""
    @LocalState var selection = Set<Int>()
    @LocalState var urgent = Set<Int>()
    var body: some View {
        VStack(alignment:.leading) {
            DisclosureGroup("Trackers and storage") {
                TextField("Extra public trackers (HTTPS or UDP)", text:$trackerList)
                    .onAppear { trackerList = job.extraTrackers?.joined(separator:" ") ?? "" }
                Text("Leave empty for private torrents. Resume checks existing pieces.").font(.caption)
                HStack {
                    Button("Save Trackers") { store.editSwarm(job, trackers:trackerList) }
                    Button("Move Partial Download…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        if panel.runModal() == .OK, let target = panel.url {
                            store.editSwarm(job, trackers:trackerList, destination:target)
                        }
                    }
                    Button("Recheck and Resume") { store.runNow(job) }
                }
            }
            if let info = inspector.torrent {
                TorrentSelection(info:info,selection:$selection,urgent:$urgent)
                Button("Save File Selection") {
                    store.updateSelection(job.id,info:info,files:selection,urgent:urgent)
                    inspector.reset()
                }.disabled(selection.isEmpty)
            } else if inspector.loading {
                Button("Stop reading metadata") { inspector.reset() }
            } else {
                Button("Change Torrent Files…") { inspector.inspectTorrent(job.url) }
                if let error = inspector.error { Text(error).font(.caption).foregroundStyle(.red) }
            }
        }.onChange(of:inspector.torrent?.fingerprint) { _,_ in
            selection = Set(job.selectedFiles ?? inspector.torrent?.files.map(\.id) ?? [])
            urgent = Set(job.highPriorityFiles ?? [])
        }.onDisappear { inspector.reset() }
    }
}

private struct FolderRules: View {
    @AppStorage("skipDuplicates") var skipDuplicates = false
    @AppStorage("namingPattern") var namingPattern = ""
    @LocalState private var category = "Videos"
    @LocalState private var host = ""
    @LocalState private var rules = UserDefaults.standard.dictionary(forKey:"destinationRules") as? [String:String] ?? [:]
    var body: some View {
        Section("Automatic destinations") {
            Toggle("Skip URLs already active, scheduled, queued or paused",isOn:$skipDuplicates)
            TextField("Optional naming template",text:$namingPattern)
            Text("Use {name}, {date}, {host} or {type}. The original extension is kept. A name you enter takes priority.").font(.caption)
            Picker("Match",selection:$category) {
                ForEach(DownloadRules.categories + ["Website"],id:\.self) { Text($0) }
            }
            if category == "Website" { TextField("Exact host, e.g. example.com",text:$host) }
            Button("Choose Folder…") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                if panel.runModal() == .OK, let path = panel.url?.path {
                    let key = category == "Website" ? "host:"+host.lowercased() : category
                    rules[key] = path
                    UserDefaults.standard.set(rules,forKey:"destinationRules")
                }
            }.disabled(category == "Website" && (host.isEmpty || URL(string:"https://"+host)?.host != host))
            ForEach(rules.keys.sorted(),id:\.self) { key in
                HStack {
                    Text(key.replacingOccurrences(of:"host:",with:""))
                    Text(rules[key] ?? "").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Remove") {
                        rules[key] = nil
                        UserDefaults.standard.set(rules,forKey:"destinationRules")
                    }
                }
            }
            Text("A folder chosen for an individual download takes priority over website and category rules.").font(.caption)
        }
    }
}

private struct TransferSchedule: View {
    @AppStorage("shortcut") var shortcut = ""
    @AppStorage("shortcutEnabled") var runShortcut = false
    @AppStorage("watchLinks") var watchLinks = false
    @AppStorage("resumeInterrupted") var recover = false
    @AppStorage("pauseMetered") var metered = false
    @AppStorage("lowPowerTransfers") var energy = false
    @AppStorage("windowStart") var start = 0
    @AppStorage("windowEnd") var end = 0
    var body: some View {
        Section("Automation") {
            TextField("Completion Shortcut name",text:$shortcut)
                .onChange(of:shortcut) { _,_ in runShortcut = false }
            Toggle("Pass each completed file to this Shortcut",isOn:$runShortcut)
                .disabled(shortcut.isEmpty || shortcut.hasPrefix("-"))
            Toggle("Watch clipboard for download links",isOn:$watchLinks)
            if watchLinks { Text("Reads new clipboard text and offers single links for review. Checking a link contacts the site.").font(.caption) }
            Toggle("Resume interrupted jobs on launch",isOn:$recover)
            Toggle("Wait on metered or Low Data Mode connections",isOn:$metered)
            Toggle("Limit new work in Low Power Mode",isOn:$energy)
            HStack {
                Picker("Daily start",selection:$start) { ForEach(0..<24,id:\.self) { Text(String(format:"%02d:00",$0)) } }
                Picker("Stop",selection:$end) { ForEach(0..<24,id:\.self) { Text(String(format:"%02d:00",$0)) } }
            }
            Text("Equal hours allow all day. Outside the window or on a restricted connection, files pause and new jobs wait. Active media and torrents continue.").font(.caption)
        }
    }
}

struct ChromePairing: View {
    @AppStorage("chromeID") private var paired = ""
    @LocalState private var input = ""
    @LocalState private var message = ""
    static func manifest(id:String, executable:URL) throws -> Data {
        guard id.utf8.count == 32, id.allSatisfy({ ("a"..."p").contains($0) }) else {
            throw CocoaError(.validationStringPatternMatching)
        }
        return try JSONSerialization.data(withJSONObject:[
            "name":"local.current.transfers","description":"Current for Chrome",
            "path":executable.path,"type":"stdio","allowed_origins":["chrome-extension://\(id)/"]
        ])
    }

    var body: some View {
        DisclosureGroup("Connect Chrome") {
            Text("Paste the ID for Send to Current from chrome://extensions. Only pair your trusted extension. It can send download links for review and read the number of active transfers and combined speed.").font(.caption)
            TextField("Extension ID",text:$input).onAppear { input = paired }
            Button(paired.isEmpty ? "Connect" : "Disconnect") {
                let fm = FileManager.default
                let parent = URL.applicationSupportDirectory.appending(path:"Google/Chrome/NativeMessagingHosts")
                let file = parent.appending(path:"local.current.transfers.json")
                do {
                    if paired.isEmpty {
                        let id = input.trimmingCharacters(in:.whitespacesAndNewlines)
                        let helper = Bundle.main.executableURL!.deletingLastPathComponent().appending(path:"CurrentBrowser")
                        let data = try Self.manifest(id:id,executable:helper)
                        guard fm.isExecutableFile(atPath:helper.path) else { throw CocoaError(.fileNoSuchFile) }
                        try fm.createDirectory(at:parent,withIntermediateDirectories:true)
                        try data.write(to:file,options:.atomic)
                        paired = id
                    } else {
                        if fm.fileExists(atPath:file.path) { try fm.removeItem(at:file) }
                        try? fm.removeItem(at:QueueStore.browserProgress)
                        paired = ""
                    }
                    message = paired.isEmpty ? "Disconnected" : "Connected. Enable the connection in the Chrome popup."
                } catch { message = "Check the extension ID and Current installation. " + error.localizedDescription }
            }
            if !message.isEmpty { Text(message).font(.caption) }
        }
    }
}

private struct EngineControl: View {
    @LocalState private var busy = false
    @LocalState private var message = "Update yt-dlp from PyPI for future media jobs. You can return to the bundled version."
    var body: some View {
        HStack {
            Button("Update yt-dlp") { perform("updateEngine") }
            Button("Use bundled version") { perform("resetEngine") }
            if busy { ProgressView().controlSize(.small) }
        }.disabled(busy)
        Text(message).font(.caption)
    }
    func perform(_ action:String) {
        busy = true
        let process = transferWorker()
        Task {
            message = await Task.detached {
                let input = Pipe(), output = Pipe()
                process.standardInput = input
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    sendPayload(try JSONEncoder().encode(["action":action]),to:input.fileHandleForWriting)
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    let update = try JSONDecoder().decode(Update.self,from:data)
                    return update.error ?? update.detail ?? "No response"
                } catch { return error.localizedDescription }
            }.value
            busy = false
        }
    }
}
