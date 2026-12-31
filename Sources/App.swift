import CoreSpotlight
import QuickLook
import UniformTypeIdentifiers
import SwiftUI

func bytes(_ value: Int) -> String {
    value == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
}

let types = ["File", "Media", "Torrent"]
let symbols = ["File":"doc.fill", "Media":"play.rectangle.fill", "Torrent":"point.3.connected.trianglepath.dotted",
               "Scheduled":"calendar.badge.clock","All Downloads":"tray.full", "Active":"arrow.down.circle", "Queued":"clock",
               "Paused":"pause.circle", "Completed":"checkmark.circle", "Failed":"exclamationmark.circle"]
let colors: [String: Color] = ["File": .blue, "Media": .purple, "Torrent": .teal]

@MainActor final class CurrentLifecycle: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
        UpdateChecks.shared.schedule()
        let center = NotificationCenter.default
        center.addObserver(self, selector:#selector(windowChanged(_:)), name:NSWindow.willCloseNotification, object:nil)
        center.addObserver(self, selector:#selector(windowChanged(_:)), name:NSWindow.didBecomeMainNotification, object:nil)
    }

    static func serviceURL(_ input:String) -> URL? {
        guard let url = URL(string:input.trimmingCharacters(in:.whitespacesAndNewlines)) else { return nil }
        if url.isFileURL {
            guard url.host?.isEmpty != false, url.pathExtension.lowercased() == "torrent" else { return nil }
            return url
        }
        guard ["https","http","magnet"].contains(url.scheme), QueueStore.incoming(url) != nil,
              var link = URLComponents(string:"currentdl://add") else { return nil }
        link.queryItems = [URLQueryItem(name:"url",value:url.absoluteString)]
        return link.url
    }

    @objc func sendToCurrent(_ board:NSPasteboard, userData:String?, error:AutoreleasingUnsafeMutablePointer<NSString?>) {
        let input = board.string(forType:.fileURL) ?? board.string(forType:.URL) ?? board.string(forType:.string) ?? ""
        guard let link = Self.serviceURL(input) else {
            error.pointee = "Select a download URL, magnet link or torrent file."
            return
        }
        NSWorkspace.shared.open([link],withApplicationAt:Bundle.main.bundleURL,configuration:NSWorkspace.OpenConfiguration(),completionHandler:nil)
    }

    @objc private func windowChanged(_ event:Notification) {
        guard let window = event.object as? NSWindow, window.identifier?.rawValue == "main" else { return }
        // Let AppKit finish closing before switching to menu-bar-only mode.
        DispatchQueue.main.async { Self.updateDock() }
    }

    static func updateDock() {
        let mainOpen = NSApp.windows.contains {
            $0.identifier?.rawValue == "main" && ($0.isVisible || $0.isMiniaturized)
        }
        let alwaysHide = UserDefaults.standard.bool(forKey:"trayOnly")
        let policy: NSApplication.ActivationPolicy = showTray && (alwaysHide || !mainOpen) ? .accessory : .regular
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    private static var showTray: Bool {
        UserDefaults.standard.object(forKey:"showTray") as? Bool ?? true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !Self.showTray
    }
}

@main struct CurrentApp: App {
    @NSApplicationDelegateAdaptor(CurrentLifecycle.self) private var lifecycle
    @StateObject private var store = QueueStore()
    @LocalState private var notifications = DownloadNotifications()
    @AppStorage("showTray") var showTray = true
    @AppStorage("batchKey") var batchKey = "b"
    @AppStorage("pauseKey") var pauseKey = "p"
    @AppStorage("trayRate") var trayRate = true
    var body: some Scene {
        Window("Current", id: "main") {
            Library(store: store)
                .onAppear { notifications.install(store); DownloadIndex.shared.configure(store,enabled:UserDefaults.standard.bool(forKey:"spotlightDownloads")) }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                          let job = store.jobs.first(where: { $0.id == id }) else { return }
                    store.reveal(job)
                }
                .alert("Encrypt download history?", isPresented:$store.offerHistoryEncryption) {
                    Button("Encrypt History") {
                        Task { @MainActor in
                            do { try await store.requestHistoryProtection(true) }
                            catch {
                                store.warning = "History encryption is off. You can try again in Settings. " + error.localizedDescription
                            }
                        }
                    }
                    Button("Continue Without Encryption", role:.cancel) {}
                } message: {
                    Text("Encryption is optional. It uses your Mac’s Keychain and asks you to authenticate. Without it, Current saves links and file paths in plain text on this Mac. You can change this anytime in Settings.")
                }
                .onOpenURL { url in
                    store.receive(url)
                    NSApp.activate(ignoringOtherApps:true)
                }

        }
        .defaultSize(width: 960, height: 620)
        .handlesExternalEvents(matching: ["*"])
        .commands {
            CommandGroup(after:.newItem) {
                Button("Batch Download…") { store.batchRequested = true }.keyboardShortcut(KeyEquivalent(batchKey.first ?? "b"),modifiers:[.command,.shift])
                Button("Pause All Downloads") { store.pauseAll() }.keyboardShortcut(KeyEquivalent(pauseKey.first ?? "p"),modifiers:[.command,.shift])
                Button("Resume All Downloads") { store.resumeAll() }.keyboardShortcut("r",modifiers:[.command,.shift])
                Button("Browser Setup…") { openBrowserFiles("Setup.html") }
            }
        }
        Settings { Preferences(store:store) }
        MenuBarExtra(isInserted:$showTray) {
            Tray(store:store)
        } label: {
            if trayRate && store.activeCount > 0 {
                Text("↓ " + bytes(store.speed) + "/s").monospacedDigit()
            } else { Image(systemName:"arrow.down.circle").accessibilityLabel("Current") }
        }.menuBarExtraStyle(.window)
    }
}

struct Library: View {
    @LocalState private var dates = DateRanks()
    @ObservedObject var store: QueueStore
    @LocalState private var filter: String? = "All Downloads"
    @LocalState private var search = ""
    @LocalState private var marked = Set<String>()
    @LocalState private var anchor: String?
    @LocalState private var quickLook: URL?
    @FocusState private var libraryFocus: Bool
    private func selectRow(_ id:String, in visible:LibraryRows) {
        libraryFocus = true
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let anchor,
           let start = visible.firstIndex(where: { $0.id == anchor }),
           let end = visible.firstIndex(where: { $0.id == id }) {
            marked = Set(visible[min(start,end)...max(start,end)].map(\.id))
        } else {
            if flags.contains(.command) {
                if marked.contains(id) { marked.remove(id) } else { marked.insert(id) }
            } else { marked = marked == [id] ? [] : [id] }
            anchor = marked.contains(id) ? id : nil
        }
    }
    private func downloadList(_ visible:LibraryRows, numbers:[String:Int]) -> some View {
        Group {
            if visible.isEmpty {
                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        ForEach(types, id: \.self) { type in
                            Image(systemName: symbols[type]!).font(.system(size: 26, weight: .medium))
                                .foregroundStyle(colors[type]!.gradient).frame(width:64,height:64)
                                .background(colors[type]!.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
                        }
                    }.padding(.bottom,10)
                    Text(store.jobs.isEmpty ? "Start your first download" : "No matching downloads").font(.title2.bold())
                    Text("Add a file link, a media page, a magnet link or a .torrent file.").foregroundStyle(.secondary)
                    Button("New Download") { dialog = AddRequest(source:nil) }.buttonStyle(.borderedProminent).controlSize(.large).padding(.top,6)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if density == "Columns" {
                DownloadColumns(rows:visible,selection:$marked,store:store,inspect:{ inspecting = $0 },remove:{ requestRemoval($0) })
            } else {
                ScrollViewReader { proxy in
                    GeometryReader { viewport in
                        TransferTableContainer(width:viewport.size.width, enabled:density == "Table",
                                               sort:$sort, reversed:$reverseSort) { table in
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(visible) { job in
                                        VStack(spacing: 0) {
                                            TransferRow(table:table, number:numbers[job.id] ?? 0, job: job, store: store) { requestRemoval(job) }
                                                .fixedSize(horizontal: false, vertical: true)
                                                .contentShape(Rectangle())
                                                .onTapGesture(count:2) {
                                                    if job.state == "Completed" { store.reveal(job) }
                                                    else { inspecting = job }
                                                }
                                                .onTapGesture { selectRow(job.id, in:visible) }
                                                .modifier(FileDrag(job:job))
                                                .modifier(QueueDrag(store:store,job:job,enabled:sort == "Queue order"))
                                                .background(marked.contains(job.id) ? Color.accentColor.opacity(0.13) : Color.clear, in:RoundedRectangle(cornerRadius:6))
                                                .contextMenu {
                                                    if job.state == "Completed", let file = job.diskItem {
                                                        Button("Quick Look") { quickLook = file }
                                                        ShareLink(item:file)
                                                    }
                                                    Button("Transfer Details…") { inspecting = job }
                                                    if job.state == "Failed", SocialSite.match(job.url) != nil {
                                                        Button("Open in Media…") {
                                                            var request = job
                                                            request.kind = "Media"
                                                            dialog = AddRequest(source:request)
                                                        }
                                                    }
                                                    if job.kind == "Media", job.state == "Failed", QueueStore.isDirectFile(job.url) {
                                                        Button("Retry as File…") {
                                                            var request = job
                                                            request.kind = "File"
                                                            dialog = AddRequest(source:request)
                                                        }
                                                    }
                                                    Divider()
                                                    if job.state == "Scheduled" { Button("Start Now") { store.runNow(job) } }
                                                    if job.state == "Queued" || job.state == "Paused" || job.state == "Scheduled" {
                                                        Button(job.priority == true ? "Normal Priority" : "High Priority") { store.prioritize(job) }
                                                    }
                                                    if let link = job.downloadLink { CopyDownloadLink(link:link) }
                                                    Button("Show Folder") { NSWorkspace.shared.open(URL(filePath:job.folder)) }
                                                    if job.state != "Active" {
                                                        Divider()
                                                        Button("Remove from List") { store.remove(job) }
                                                        if job.diskItem != nil {
                                                            Button("Move to Trash…", role:.destructive) { requestRemoval(job, trash:true) }
                                                        }
                                                    }
                                                }
                                            Divider().padding(.leading, table == nil ? 52 : 8).padding(.trailing, 10)
                                        }
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 2)
                                .frame(maxWidth:.infinity,minHeight:max(0,viewport.size.height - (table?.headerHeight ?? 0)),alignment:.top)
                                .background {
                                    Color.clear.contentShape(Rectangle()).onTapGesture {
                                        marked.removeAll()
                                        anchor = nil
                                    }
                                }
                            }
                        }
                    }
                    .onChange(of:marked) { _, ids in
                        guard ids.count == 1, let id = ids.first else { return }
                        proxy.scrollTo(id)
                    }
                }
            }
        }
        .focusable()
        .focused($libraryFocus)
        .focusEffectDisabled()
        .onKeyPress(.space) {
            guard let job = visible.first(where: { marked.contains($0.id) && $0.state == "Completed" }),
                  let file = job.diskItem else { return .ignored }
            quickLook = file
            return .handled
        }
        .quickLookPreview($quickLook)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    @ViewBuilder private func selectionBar(_ visible:LibraryRows, size:CGSize) -> some View {
        let ids = marked.isEmpty ? marked : marked.intersection(visible.ids)
        if ids.count == 1, let job = visible.first(where: { ids.contains($0.id) }) {
            DownloadInspector(job:job, history:store.speedHistory,
                              reveal:{ store.reveal(job) }, more:{ inspecting = job },
                              close:{ marked.removeAll(); anchor = nil }, availableHeight:size.height, availableWidth:size.width, preview:{ quickLook = $0 })
        } else if !ids.isEmpty {
            HStack {
                Text("\(ids.count) selected").foregroundStyle(.secondary)
                Button("All") { marked = Set(visible.ids) }
                Spacer()
                Button("Pause") { store.bulk(ids,action:"Pause") }
                Button("Resume") { store.bulk(ids,action:"Resume") }
                Button("Clear Completed") { store.bulk(ids,action:"Clear") }
                    .help("Remove selected completed entries and keep their files")
                Button { marked.removeAll() } label: { Image(systemName:"xmark") }.help("Deselect")
            }.controlSize(.small).padding(10).background(.bar)
        }
    }
    @AppStorage("queueFilter") private var queueFilter = "All queues"
    @AppStorage("librarySortReversed") private var reverseSort = false
    @AppStorage("librarySort") private var sort = "Newest"
    @AppStorage("rowDensity") private var density = "Table"
    private struct AddRequest: Identifiable {
        let id = UUID()
        let source: Job?
    }
    @LocalState private var dialog: AddRequest?
    @LocalState private var inspecting: Job?
    @LocalState private var removing: Job?
    @LocalState private var trashOnly = false

    private func requestRemoval(_ job: Job, trash: Bool = false) {
        if store.removeIfMissing(job) { return }
        trashOnly = trash
        removing = job
    }

    private func showPendingMedia() {
        guard dialog == nil, inspecting == nil, !store.batchRequested, !store.mediaRequests.isEmpty else { return }
        dialog = AddRequest(source:store.mediaRequests.removeFirst())
    }
    func links(_ items: [String], counts:[String:Int]) -> some View {
        ForEach(items, id: \.self) { key in
            Label(key, systemImage: symbols[key]!)
                .badge(counts[key] ?? 0)
                .tag(key)
        }
    }
    var body: some View {
        let snapshot = LibrarySnapshot(store.jobs, filter:filter ?? "All Downloads", lane:queueFilter, search:search, sort:sort, reversed:reverseSort, dates:dates)
        let visible = snapshot.rows
        NavigationSplitView {
            List(selection: $filter) {
                Section("Library") { links(["All Downloads","Active","Queued","Scheduled","Paused","Completed","Failed"], counts:snapshot.counts) }
                Section("Sources") { links(types, counts:snapshot.counts) }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 206)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment:.leading,spacing:6) {
                    SpeedGraph(history:store.speedHistory, hideIdle:true)
                    HStack {
                        Label(bytes(store.speed) + "/s", systemImage: "arrow.down").monospacedDigit()
                        Spacer()
                        SettingsLink { Image(systemName:"gearshape") }.buttonStyle(.plain).help("Settings")
                    }
                }.foregroundStyle(.secondary).padding()
            }
        } detail: {
            GeometryReader { area in
                VStack(spacing:0) {
                    downloadList(visible,numbers:snapshot.numbers)
                    selectionBar(visible, size:area.size)
                }
            }
            .onChange(of:queueFilter) { _,_ in marked.removeAll(); anchor = nil }
            .onChange(of:visible.ids) { _, ids in
                marked.formIntersection(ids)
                if let anchor, !marked.contains(anchor) { self.anchor = nil }
            }
            .onChange(of:filter) { _,_ in marked.removeAll(); anchor = nil }
            .onChange(of:search) { _,_ in marked.removeAll(); anchor = nil }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
                store.refreshLocations()
            }
            .navigationTitle(filter ?? "All Downloads")
            .searchable(text:$search, prompt: "Search downloads")
            .toolbar {
                if snapshot.counts["Completed"] != nil {
                    Button("Clear All") { store.clearCompleted() }
                        .help("Remove all completed downloads from the list and keep the files on disk")
                }
                Menu {
                    Button("Batch Download…",systemImage:"text.badge.plus") { store.batchRequested = true }
                    QueueActions(store:store)
                    Divider()
                    Picker("Queue",selection:$queueFilter) {
                        ForEach(["All queues"] + QueueStore.lanes,id:\.self) { Text($0) }
                    }
                    Picker("Sort by",selection:Binding(get:{ sort },set:{ sort = $0; reverseSort = false })) {
                        ForEach(["Newest","Oldest","Queue order","Name","Size","Completed","Speed","Upload","Status"],id:\.self) { Text($0) }
                    }
                    Picker("Row style",selection:$density) {
                        ForEach(["Table","Compact","Comfortable","Detailed","Columns"],id:\.self) { Text($0) }
                    }
                    Divider()
                    Button("Copy Diagnostics",systemImage:"doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(store.diagnostics,forType:.string)
                    }
                    Button("Browser Setup…",systemImage:"safari") { openBrowserFiles("Setup.html") }
                    SettingsLink { Label("Settings…",systemImage:"gearshape") }
                } label: { Label("Queue and Tools",systemImage:"ellipsis.circle") }
                Button { dialog = AddRequest(source:nil) } label: { Label("New Download", systemImage:"plus") }
                    .keyboardShortcut("n").help("New Download (⌘N)")
            }
        }
        .frame(minWidth:760,minHeight:480)
        .dropDestination(for:URL.self) { urls,_ in
            for url in urls { store.receive(url) }
            return !urls.isEmpty
        }
        .sheet(item:$inspecting,onDismiss:{showPendingMedia()}) { job in
            TransferDetails(store:store,id:job.id)
        }
        .sheet(isPresented:$store.batchRequested,onDismiss:{store.browserBatch = ""; showPendingMedia()}) {
            BatchView(input:store.browserBatch) { items in
                filter = "All Downloads"
                search = ""
                queueFilter = "All queues"
                store.addBatch(items)
            }
        }
        .onChange(of: store.mediaRequests.count, initial:true) { _, _ in showPendingMedia() }
        .sheet(item:$dialog,onDismiss:{showPendingMedia()}) { request in
            AddView(initial: types.contains(filter ?? "") ? filter! : "File", request: request.source, existing:Set(store.jobs.filter { $0.state != "Failed" }.map(\.url).filter { !$0.isEmpty })) { job in
                filter = "All Downloads"
                search = ""
                queueFilter = "All queues"
                store.add(job)
            }
        }
        .alert(trashOnly ? "Move to Trash?" : "Remove download?", isPresented: Binding(get:{removing != nil},set:{if !$0 { removing = nil }}), presenting:removing) { job in
            if !trashOnly || job.diskItem == nil { Button("Remove from List") { store.remove(job) } }
            if job.diskItem != nil {
                Button("Move to Trash",role:.destructive) { store.remove(job,trash:true) }
            }
            Button("Cancel",role:.cancel) {}
        } message: { job in
            if let item = job.diskItem {
                let label = job.state == "Completed" ? (item.hasDirectoryPath ? "folder and its contents" : "downloaded item") : "partial download folder"
                Text((trashOnly ? "" : "Remove from List keeps the item on disk. ") + "Move to Trash removes the entry and sends this " + label + " to Trash.\n\n" + item.path)
            } else {
                Text("Only the list entry will be removed.\n\n" + job.name)
            }
        }
        .alert("Queue error",isPresented:Binding(get:{!store.warning.isEmpty},set:{_ in store.warning=""})) {} message:{ Text(store.warning) }
    }
}

struct TransferRow: View {
    var table: TransferTableLayout? = nil
    let number: Int
    let job: Job
    let store: QueueStore
    let remove: () -> Void
    @AppStorage("rowDensity") private var density = "Table"
    private var detail: String {
        guard job.state == "Completed" else { return job.detail }
        if job.missing == true { return "Saved item missing or replaced" }
        let folder = URL(filePath:job.path).deletingLastPathComponent().lastPathComponent
        return job.done > 0 ? bytes(job.done) + " · " + folder : folder
    }
    private var fraction: Double { min(1, Double(job.done) / Double(max(job.total, 1))) }

    private var fileIcon: some View {
        Image(systemName: symbols[job.kind] ?? "doc")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle((colors[job.kind] ?? Color.secondary))
            .frame(width: 32, height: 32)
            .background((colors[job.kind] ?? Color.secondary).opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }

    private var listInfo: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                if job.priority == true { Image(systemName:"chevron.up.2").foregroundStyle(.orange).font(.caption2) }
                Text(job.name).font(.body.weight(.medium)).lineLimit(1)
                    .truncationMode(.middle).help(job.name)
                Spacer(minLength: 4)
                if let eta = job.remaining { Text(eta + " left").font(.subheadline).foregroundStyle(.secondary).fixedSize() }
                Text(job.state == "Active" && job.kind == "Torrent" ? (job.torrentStatus ?? "Connecting") : job.state).font(.subheadline).lineLimit(1).help(detail)
                    .foregroundStyle(job.state == "Failed" ? Color.red : job.state == "Completed" ? .green : .secondary)
            }
            if job.state == "Active" || (job.state == "Paused" && job.total > 0) {
                HStack(spacing: 10) {
                    if job.total > 0 {
                        ProgressView(value: fraction).progressViewStyle(.linear)
                            .controlSize(.mini).frame(minWidth: 40).layoutPriority(-1)
                        Text(fraction, format: .percent.precision(.fractionLength(0)))
                        Text("\(bytes(job.done)) / \(bytes(job.total))")
                    } else {
                        Text(detail).lineLimit(1)
                        Spacer(minLength: 0)
                        if job.done > 0 { Text(bytes(job.done)) }
                    }
                    if job.state == "Active" {
                        Text(bytes(job.speed) + "/s").foregroundStyle(.primary)
                    }
                }
                .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                .lineLimit(1).help(detail)
            } else if !detail.isEmpty {
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(job.state == "Completed" ? job.path : detail).textSelection(.enabled)
            }
            if density == "Detailed" {
                Text(job.kind + " · " + job.folder).font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
    }

    private var tableInfo: some View {
        VStack(alignment:.leading, spacing:5) {
            HStack(spacing:5) {
                if job.priority == true { Image(systemName:"chevron.up.2").foregroundStyle(.orange).font(.caption2) }
                Text(verbatim:job.name).font(.body.weight(.medium)).lineLimit(1)
                    .truncationMode(.middle).help(job.name)
            }
            if job.total > 0 && (job.state == "Active" || job.state == "Paused") {
                HStack(spacing:8) {
                    ProgressView(value:fraction).progressViewStyle(.linear).controlSize(.mini)
                    Text(fraction,format:.percent.precision(.fractionLength(0))).monospacedDigit().fixedSize()
                }.font(.subheadline).foregroundStyle(.secondary)
                    .help(job.torrentStatus ?? detail)
            } else {
                let message = job.state == "Completed" && job.missing != true
                    ? URL(filePath:job.path).deletingLastPathComponent().lastPathComponent : detail
                if !message.isEmpty {
                    Text(verbatim:message).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.tail).help(job.state == "Completed" ? job.path : message)
                        .textSelection(.enabled)
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private var actions: some View {
        HStack(spacing: 5) {
            if job.state == "Completed" {
                actionButton("magnifyingglass", "Show in Finder") { store.reveal(job) }
            } else if job.running {
                actionButton("pause.fill", "Pause") { store.toggle(job) }
            } else if job.state == "Failed" {
                actionButton("arrow.clockwise", "Retry download") { store.toggle(job) }
            } else {
                actionButton("play.fill", "Resume") { store.toggle(job) }
            }
            actionButton("xmark", "Remove from list or move to Trash", action: remove)
                .disabled(job.state == "Active")
        }
        .fixedSize()
    }

    var body: some View {
        HStack(spacing:table?.spacing ?? 12) {
            if let table {
                ForEach(table.groups.indices, id:\.self) { index in
                    let group = table.groups[index]
                    VStack(spacing:4) {
                        ForEach(group) { column in
                            switch column {
                            case .number:
                                Text(String(number)).font(.subheadline).monospacedDigit()
                                    .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                                    .frame(maxWidth:.infinity,alignment:.trailing)
                                    .help(job.addedAt.map { "Added " + $0.formatted() } ?? "Date added unavailable")
                            case .name:
                                HStack(spacing:12) {
                                    if table.icon { fileIcon }
                                    tableInfo
                                }
                            case .actions: actions
                            default:
                                TransferMetric(column:column,job:job)
                                    .font(.system(size:12)).monospacedDigit()
                            }
                        }
                    }.frame(width:table.widths[index])
                }
            } else {
                fileIcon
                listInfo
                actions
            }
        }
        .frame(maxWidth:.infinity, minHeight:32, alignment:.leading)
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.vertical, table != nil || density == "Compact" ? 9 : 13)
    }

    private func actionButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
        .help(title)
    }
}

let audioQualities = ["Audio", "MP3", "M4A", "FLAC", "WAV", "Opus"]

struct AddView: View {
    @Environment(\.dismiss) var dismiss
    @LocalState var kind: String
    @LocalState var refreshPage = ""
    @LocalState var source = ""
    @LocalState private var tabTitle: String?
    @LocalState private var saveName = ""
    @LocalState private var loginSite: SocialSite?
    @LocalState private var grant: String?
    @LocalState private var allowSilent = false
    @LocalState private var submitted = false
    private var site: SocialSite? { SocialSite.match(link) }
    private func releaseGrant() {
        if let grant { SocialAccess.grants[grant] = nil }
        grant = nil
    }
    private func useSession(_ page:String, _ id:String) {
        releaseGrant()
        inspector.reset()
        if id.isEmpty { return }
        grant = id
        kind = "Media"
        autoSelected = false
        quality = "Best"
        selectedTracks = Set<String>()
        if link == page { inspector.inspect(page,grant:id) }
        else { source = page }
    }
    private func inspectSocial(debounce:Bool = false) {
        inspector.inspect(link,debounce:debounce,grant:grant) { id in grant = id }
    }
    private func socialControls(_ site:SocialSite) -> some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Button(grant == nil ? "Open \(site.title) / Sign In…" : "Manage Session…") {
                    inspector.reset()
                    loginSite = site
                }
                if let grant {
                    Text(SocialAccess.grants[grant]?.video == nil ? "Using page session" : "Using playing video").font(.caption)
                    Button("Clear Session") { SocialAccess.forget(site); releaseGrant(); inspector.reset() }
                }
            }
            if inspector.storyBrowser != nil {
                Text(SocialSite.reelID(link) == nil ? "Looking for this Story…" : "Checking the Reel player…").font(.caption).foregroundStyle(.secondary)
            }
            if !audioOnly {
                Toggle("Allow video without an audio track",isOn:$allowSilent).font(.caption)
            }
        }
    }
    private var chosenName: String { kind == "Torrent" ? "" : Job.cleanName(saveName) }
    private var nameField: some View {
        HStack {
            Text("Name")
            TextField(inspector.info?.title ?? "Original name", text:$saveName).help(inspector.info?.title ?? "Original name")
                .textFieldStyle(.roundedBorder)
                .help("Enter a name without the extension. Current keeps the final file format.")
            Menu {
                if let tabTitle {
                    Button("Use Tab Title") { saveName = tabTitle }
                }
                Button("Use Original Name") { saveName = "" }
            } label: { Image(systemName:"textformat") }
                .menuStyle(.borderlessButton).fixedSize().help("Choose a filename")
        }
    }
    @LocalState private var autoSelected = false
    @StateObject private var inspector = MediaInspector()
    @AppStorage("videoProfile") var videoProfile = "copy"
    @AppStorage("preferredVideoFormat") private var videoFormat = "mp4"
    private var audioOnly: Bool { audioQualities.contains(quality) }
    @LocalState var quality = "Best"
    @LocalState var audioStream = ""
    @AppStorage("audioArtwork") var audioArtwork = false
    @AppStorage("mp3Bitrate") var mp3Bitrate = 192
    private var streams:[StreamChoice] { inspector.info?.streams ?? [] }
    private var audioOptions:[StreamChoice] {
        if audioOnly { return streams.filter(\.audioOnly) }
        let separate = streams.contains { stream in
            guard !stream.audioOnly && !stream.combined else { return false }
            if quality == "Best" { return true }
            if quality.hasPrefix("height:") { return stream.label.hasPrefix(String(quality.dropFirst(7)) + "p") }
            return quality == "stream:" + stream.id
        }
        return separate ? streams.filter(\.audioOnly) : []
    }
    @ViewBuilder private var qualityControls: some View {
        Picker("Quality",selection:$quality) {
            Text("Best available").tag("Best")
            if let info = inspector.info {
                ForEach(info.heights,id:\.self) { height in
                    Text(String(height) + "p").tag("height:" + String(height))
                }
            }
            if inspector.info == nil || Int(quality) != nil {
                ForEach(["2160","1440","1080","720"],id:\.self) { Text("Up to " + $0 + "p").tag($0) }
            }
            if inspector.info?.audio != false || audioOnly {
                Section("Audio only") {
                    ForEach(audioQualities,id:\.self) { value in
                        Text("Audio only · " + (value == "Audio" ? "Best available" : value)).tag(value)
                    }
                }
            }
            if streams.contains(where: { !$0.audioOnly }) {
                Section("Specific video streams") {
                    ForEach(streams.filter { !$0.audioOnly }) { stream in
                        Text(stream.label).tag("stream:" + stream.id)
                    }
                }
            }
        }.disabled(inspector.loading)
        if !audioOptions.isEmpty {
            Picker("Audio track",selection:$audioStream) {
                Text("Best available").tag("")
                ForEach(audioOptions) { Text($0.label).tag($0.id) }
            }
        }
        if ["MP3","M4A","FLAC","Opus"].contains(quality) {
            Toggle("Embed metadata and cover art when available",isOn:$audioArtwork)
        }
        if quality == "MP3" {
            Picker("MP3 target",selection:$mp3Bitrate) {
                ForEach([128,192,256,320],id:\.self) { Text(String($0) + " kb/s").tag($0) }
            }.pickerStyle(.segmented)
        }
    }
    @LocalState var selectedTracks = Set<String>()
    @LocalState var folder = URL.downloadsDirectory
    @LocalState var needsApproval = false
    @LocalState var selection = Set<Int>()
    @LocalState var urgent = Set<Int>()
    @LocalState var lane = "Main"
    @LocalState var scheduled = false
    @LocalState var start = Date().addingTimeInterval(3600)
    @LocalState var advanced = false
    @LocalState var recording = false
    @LocalState var recordMinutes = 30
    private var streamLink: Bool {
        kind == "Media" && ["m3u8","mpd"].contains(URL(string:link)?.pathExtension.lowercased() ?? "")
    }
    @LocalState var clipStart = ""
    @LocalState var clipEnd = ""
    private var clipping: Bool {
        kind == "Media" && !audioOnly && videoFormat == "mp4" && (!clipStart.isEmpty || !clipEnd.isEmpty)
    }
    private var interval: [Double]? {
        guard clipping, let a = Double(clipStart.isEmpty ? "0" : clipStart), let b = Double(clipEnd),
              a >= 0, b > a, b <= 604800 else { return nil }
        return [a,b]
    }
    @LocalState var sequential = false
    @LocalState var trackers = ""
    @LocalState var unpack = false
    @LocalState var checksum = ""
    @LocalState var mirrorText = ""
    private var mirrors: [String] { mirrorText.split(whereSeparator: { $0.isWhitespace }).map(String.init) }
    private var validMirrors: Bool {
        mirrors.count <= 4 && mirrors.allSatisfy {
            guard let url = URL(string:$0) else { return false }
            return ["http","https"].contains(url.scheme) && url.host != nil && url.user == nil && url.password == nil
        }
    }
    @LocalState var limit = UserDefaults.standard.integer(forKey:"limitKiB")
    @LocalState var upload = UserDefaults.standard.object(forKey:"uploadKiB") as? Int ?? 1024
    @LocalState var ratio = UserDefaults.standard.double(forKey:"seedRatio")
    @LocalState var seed = UserDefaults.standard.integer(forKey:"seedMinutes")
    @AppStorage("autoInspect") var autoInspect = true
    @LocalState var customFolder = false
    @AppStorage("skipDuplicates") var skipDuplicates = false
    var existing: Set<String>
    let submit: (Job) -> Void
    init(initial: String, request: Job? = nil, existing:Set<String> = [], submit: @escaping (Job)->Void) {
        _kind = LocalState(initialValue: request?.kind ?? initial)
        _source = LocalState(initialValue: request?.url ?? "")
        _quality = LocalState(initialValue: request?.external == true ? request?.quality ?? "Best" : "Best")
        _grant = LocalState(initialValue:request?.external == true ? request?.socialGrant : nil)
        _tabTitle = LocalState(initialValue:request?.tabTitle)
        _saveName = LocalState(initialValue:request?.saveName ?? (request?.kind == "Media" ? request?.tabTitle : nil) ?? "")
        _needsApproval = LocalState(initialValue: QueueStore.requiresLinkCheck(request))
        _customFolder = LocalState(initialValue: request != nil && request?.external != true)
        _folder = LocalState(initialValue: request.map { URL(filePath: $0.folder) } ?? URL(filePath: QueueStore.destination))
        self.existing = existing
        self.submit = submit
    }
    var link: String { source.trimmingCharacters(in:.whitespacesAndNewlines) }
    var valid: Bool {
        if kind == "Torrent" {
            return link.hasPrefix("magnet:?") || (link.hasPrefix("/") && link.hasSuffix(".torrent") && FileManager.default.fileExists(atPath:link))
        }
        guard let u = URL(string:link), let scheme = u.scheme?.lowercased() else { return false }
        return ["http","https"].contains(scheme) && u.host != nil && u.user == nil
    }
    private var destination: URL {
        if customFolder { return folder }
        if let match = DownloadRules.folder(link,kind:kind,quality:quality) { return match }
        guard UserDefaults.standard.bool(forKey:"organize") else { return folder }
        return folder.appending(path:kind == "Media" ? "Media" : kind + "s")
    }
    private var ready: Bool {
        if skipDuplicates && existing.contains(link) { return false }
        if !recording && clipping && interval == nil { return false }
        if needsApproval || !valid || inspector.loading { return false }
        if kind == "Media", site == .facebook, URL(string:link)?.path.hasPrefix("/stories/") == true, grant == nil { return false }
        if kind == "Torrent" && inspector.torrent != nil && selection.isEmpty { return false }
        if kind == "File" && !mirrors.isEmpty && (checksum.isEmpty || !validMirrors) { return false }
        if kind == "File" && !checksum.isEmpty && (checksum.count != 64 || !checksum.allSatisfy({$0.isHexDigit})) { return false }
        return true
    }
    private func checkLink() {
        inspector.reset()
        if autoSelected {
            autoSelected = false
            kind = "File"
            quality = "Best"
        }
        audioStream = ""
        if quality.hasPrefix("height:") || quality.hasPrefix("stream:") { quality = "Best" }
        selectedTracks = Set<String>()
        selection = []
        if needsApproval { return }
        if link.hasPrefix("magnet:") {
            if kind != "Torrent" { autoSelected = true }
            kind = "Torrent"
            return
        }
        guard valid else { return }
        if kind == "Torrent" {
            if link.hasPrefix("/") { inspector.inspectTorrent(link) }
            return
        }
        if site != nil {
            if kind == "File" { autoSelected = true; kind = "Media" }
            if autoInspect || grant != nil { inspectSocial(debounce:true) }
            return
        }
        guard autoInspect else { return }
        if kind == "File" && QueueStore.isDirectFile(link) { return }
        inspector.inspect(link, automatic: kind == "File", debounce: true)
    }

    func choose(_ directory: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directory
        panel.canChooseFiles = !directory
        if panel.runModal() == .OK, let url = panel.url {
            if directory { folder = url; customFolder = true } else { source = url.path }
        }
    }
    @LocalState private var formHeight: CGFloat = 220
    @ViewBuilder private var downloadControls: some View {
            Picker("Source", selection: Binding(get: { kind }, set: { value in
                inspector.reset()
                releaseGrant()
                autoSelected = false
                kind = value
                quality = "Best"
                if !needsApproval { checkLink() }
            })) {
                ForEach(types,id:\.self) { Text($0) }
            }.labelsHidden().pickerStyle(.segmented).disabled(needsApproval)
            HStack {
                TextField(kind == "File" ? "File link or media page URL" : kind == "Media" ? "Video or audio page URL" : "Magnet link or .torrent path", text:$source)
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                if needsApproval {
                    Button("Check Link") { needsApproval = false; checkLink() }.disabled(!valid)
                } else if inspector.loading {
                    ProgressView().controlSize(.small)
                    Button("Stop") { inspector.reset() }
                } else if kind == "Media" {
                    Button(inspector.info == nil ? "Inspect" : "Refresh") {
                        quality = "Best"
                        selectedTracks = Set<String>()
                        if site != nil { releaseGrant(); inspectSocial() }
                        else { inspector.inspect(link) }
                    }.disabled(!valid)
                }
                if kind == "Torrent" { Button("Browse…") { choose(false) } }
            }
            if existing.contains(link) {
                Label(skipDuplicates ? "Already in the queue. Duplicate skipping is enabled." : "Already in the queue. This will create another copy.",systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            if needsApproval {
                Text("Review this link before Current contacts the site.").font(.caption).foregroundStyle(.secondary)
            }
            if kind != "Torrent" && valid { nameField }
            if let site, kind == "Media", !needsApproval { socialControls(site) }
            if kind == "File" && inspector.loading {
                Text("Checking link for media…").font(.caption).foregroundStyle(.secondary)
            }
            if streamLink {
                Toggle("Record stream for a fixed duration", isOn:$recording)
                if recording {
                    Stepper("Record up to \(recordMinutes) minutes",value:$recordMinutes,in:1...1440)
                    Text("Saves the original tracks to MKV. Recording restarts from live on resume. Speed limits do not apply.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if kind == "Media" && !(streamLink && recording) {
                if let info = inspector.info {
                    MediaSummary(info:info, showEstimate:quality == "Best" && audioStream.isEmpty)
                } else if let issue = inspector.error {
                    Text(issue).font(.caption).foregroundStyle(.red).lineLimit(3).help(issue)
                } else {
                    Text(inspector.loading ? "Checking available formats…" : "Inspect the link to see available resolutions.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                qualityControls
                if !audioOnly {
                    Picker("Save video as", selection: $videoFormat) {
                        Text("MP4").tag("mp4")
                        Text("MKV").tag("mkv")
                        Text("Original format").tag("original")
                    }
                    .pickerStyle(.segmented)
                    .help("Remembered for future video downloads")
                    if videoFormat == "mp4" {
                        Picker("MP4 profile", selection:$videoProfile) {
                            Text("Preserve original quality").tag("copy")
                            Text("Apple compatible · H.264 + AAC").tag("apple")
                            Text("Compact · up to 720p").tag("compact")
                        }
                    }
                    if videoFormat != "original", let languages = inspector.info?.subtitles, !languages.isEmpty {
                        Menu(selectedTracks.isEmpty ? "Embed subtitles…" : "Subtitles · \(selectedTracks.count) selected") {
                            Button("None") { selectedTracks.removeAll() }
                            ForEach(languages,id:\.self) { language in
                                Toggle(Locale.current.localizedString(forLanguageCode:language) ?? language,
                                       isOn:Binding(get:{selectedTracks.contains(language)},set:{ enabled in
                                    if enabled { selectedTracks.insert(language) } else { selectedTracks.remove(language) }
                                }))
                            }
                        }
                    }
                }
                Text("For playlists, choose Batch Download from the File menu.").font(.caption).foregroundStyle(.secondary)
            }
            if kind == "Torrent" {
                if let info = inspector.torrent {
                    TorrentSelection(info:info, selection:$selection, urgent:$urgent)
                } else if inspector.loading {
                    Text("Reading torrent metadata…").font(.caption)
                } else if valid {
                    Button("Choose Files…") { inspector.inspectTorrent(link) }
                    if let error = inspector.error { Text(error).foregroundStyle(.red).font(.caption).lineLimit(2) }
                }
                Text("Peers can see your IP when fetching magnet metadata or downloading. All files are included unless you choose a subset.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            HStack {
                Label(destination.path(percentEncoded:false),systemImage:"folder").lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Change…") { choose(true) }
            }
            DisclosureGroup("Transfer options",isExpanded:$advanced) {
                VStack(alignment:.leading,spacing:9) {
                    if !recording && kind == "Media" && !audioOnly && videoFormat == "mp4" {
                        HStack {
                            Text("Trim MP4")
                            TextField("Start (seconds)",text:$clipStart)
                            TextField("End (seconds)",text:$clipEnd)
                        }
                        if clipping {
                            Text(interval == nil ? "End must be later than start." : "Downloads the full source, then exports the selected clip.").font(.caption)
                        }
                    }
                    if kind == "File", link.hasPrefix("https://"), link.contains("?") {
                        TextField("Refresh expired link from HTTPS page (optional)",text:$refreshPage)
                        if !refreshPage.isEmpty {
                            Text("On expiry, Current checks this page once for the same file with a fresh query. The page address is saved with the job.").font(.caption)
                        }
                    }
                    Picker("Queue",selection:$lane) {
                        ForEach(QueueStore.lanes,id:\.self) { Text($0) }
                    }
                    if !(streamLink && recording) { RatePicker(limit:$limit) }
                    HStack {
                        Toggle("Start later",isOn:$scheduled)
                        if scheduled { DatePicker("",selection:$start,in:Date()...).labelsHidden() }
                    }
                    if kind == "Torrent" {
                        TorrentLimits(upload:$upload,seed:$seed,ratio:$ratio)
                        Toggle("Download pieces in order",isOn:$sequential)
                        TextField("Public torrent trackers · HTTPS or UDP, space separated",text:$trackers)
                        if !trackers.isEmpty { Text("Extra trackers receive your IP and torrent hash. Public torrents only, up to eight.").font(.caption) }
                    }
                    if kind == "File" {
                        if URL(string:link)?.pathExtension.lowercased() == "zip" {
                            Toggle("Save extracted folder only (discard ZIP)",isOn:$unpack)
                        }
                        TextField("Expected SHA-256 (optional)",text:$checksum)
                        TextField("Mirror URLs (optional, space separated)",text:$mirrorText)
                        if !mirrors.isEmpty && (!validMirrors || checksum.isEmpty) {
                            Text("Add up to four HTTP(S) mirrors and the expected SHA-256.").font(.caption)
                        } else if !checksum.isEmpty && !ready { Text("Use a 64-character hexadecimal checksum.").font(.caption) }
                    }
                }.padding(.top,6)
            }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("New Download").font(.title2.bold())
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    downloadControls
                }.frame(maxWidth:.infinity,alignment:.leading)
                    .padding(3)
                    .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { formHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height:min(formHeight,max(180,(NSScreen.main?.visibleFrame.height ?? 760)-255)))
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(scheduled ? "Schedule" : "Download") {
                    let url = URL(string:link)
                    let name = kind == "File" && url?.lastPathComponent.isEmpty == false ? url!.lastPathComponent : url?.host ?? (link.hasPrefix("/") ? URL(filePath:link).lastPathComponent : "Magnet link")
                    var job = Job(url:link, kind:kind, quality:quality, folder:destination.path,
                                  name:inspector.torrent?.title ?? inspector.info?.title ?? name,
                                  videoFormat: kind == "Media" && !audioOnly ? videoFormat : nil)
                    if kind == "File", link.contains("?"), link.hasPrefix("https://"),
                       let page = URL(string:refreshPage), page.scheme == "https", page.host != nil,
                       page.user == nil, page.password == nil { job.refreshPage = page.absoluteString }
                    if kind == "Media", !audioOnly, videoFormat != "original",
                       let available = inspector.info?.subtitles {
                        job.subtitleTracks = available.filter { selectedTracks.contains($0) }
                    }
                    if !chosenName.isEmpty {
                        job.saveName = chosenName
                        job.name = chosenName
                    }
                    if kind == "Media" {
                        if !audioOnly && videoFormat == "mp4" { job.videoProfile = videoProfile; job.trim = interval }
                        if audioOnly { job.audioArtwork = audioArtwork }
                        if quality == "MP3" { job.audioKbps = mp3Bitrate }
                        if audioOptions.contains(where: { $0.id == audioStream }) { job.audioStream = audioStream }
                    }
                    if streamLink && recording { job.recordSeconds = recordMinutes * 60 }
                    job.unpack = kind == "File" && URL(string:link)?.pathExtension.lowercased() == "zip" && unpack
                    job.queueName = lane
                    job.limitKiB = limit
                    job.startAt = scheduled ? start : nil
                    if kind == "Torrent" {
                        job.uploadKiB = upload
                        job.seedMinutes = seed
                        job.seedRatio = ratio
                        job.sequential = sequential
                        job.extraTrackers = trackers.split(whereSeparator:{ $0.isWhitespace }).prefix(8).map(String.init)
                        if let torrent = inspector.torrent {
                            job.selectedFiles = selection.sorted()
                            job.highPriorityFiles = urgent.intersection(selection).sorted()
                            job.fingerprint = torrent.fingerprint
                        }
                    }
                    if kind == "File" && !checksum.isEmpty {
                        job.checksum = checksum
                        if !mirrors.isEmpty { job.mirrors = mirrors }
                    }
                    if kind == "Media", site != nil {
                        job.socialGrant = grant
                        job.allowSilent = allowSilent
                    }
                    submitted = true
                    submit(job)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(!ready)
            }
        }.padding(26).frame(width:510)
        .background {
            if let browser = inspector.storyBrowser {
                LoginWebView(web:browser.web).frame(width:800,height:600)
                    .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .sheet(item:$loginSite) { site in
            SocialSheet(browser:SocialBrowser(site:site,link:link),automatic:grant == nil,selected:useSession)
        }
        .onChange(of: quality) { _,_ in
            if !audioOptions.contains(where: { $0.id == audioStream }) { audioStream = "" }
        }
        .onChange(of: inspector.torrent?.fingerprint) { _, _ in
            urgent.removeAll()
            selection = Set(inspector.torrent?.files.map(\.id) ?? [])
        }
        .onChange(of: link, initial: true) { old, new in
            if old != new {
                if let grant, SocialAccess.grants[grant]?.page != new { releaseGrant() }
                allowSilent = false
                recording = false; clipStart = ""; clipEnd = ""
                if saveName == tabTitle { saveName = "" }
                tabTitle = nil
            }
            checkLink()
        }
        .onChange(of: inspector.info != nil || inspector.error != nil) { _, resolved in
            if resolved && kind == "File" {
                autoSelected = true
                kind = "Media"
                quality = "Best"
            }
        }
        .onDisappear { inspector.reset(); if !submitted { releaseGrant() } }
    }
}
typealias LocalState<Value> = SwiftUI.State<Value>

private struct MediaSummary: View {
    let info: MediaInfo
    let showEstimate: Bool
    var body: some View {
        HStack(spacing:10) {
            if let raw = info.thumbnail, let url = URL(string:raw), url.scheme == "https" {
                AsyncImage(url:url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else { Color.secondary.opacity(0.1) }
                }.frame(width:72,height:42).clipShape(RoundedRectangle(cornerRadius:5))
                Menu {
                    Button("Save Thumbnail…") {
                        let panel = NSSavePanel()
                        panel.nameFieldStringValue = String(Job.cleanName(info.title).prefix(48)) + ".png"
                        panel.allowedContentTypes = [.png]
                        guard panel.runModal() == .OK, let target = panel.url else { return }
                        Task { @MainActor in
                            do {
                                let session = URLSession(configuration:.ephemeral)
                                defer { session.finishTasksAndInvalidate() }
                                let (data,_) = try await session.data(from:url)
                                guard data.count < 25_000_000, let image = NSBitmapImageRep(data:data),
                                      let png = image.representation(using:.png,properties:[:]) else {
                                    throw CocoaError(.fileReadCorruptFile)
                                }
                                try png.write(to:target,options:.atomic)
                            } catch { NSApp.presentError(error) }
                        }
                    }
                } label: { Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
            }
            VStack(alignment:.leading,spacing:3) {
                let subtitle = [info.creator, info.duration].compactMap { $0 }.joined(separator:" · ")
                if !subtitle.isEmpty { Text(subtitle).lineLimit(1) }
                if showEstimate, let size = info.estimatedBytes, size > 0 {
                    Text("Estimated source size · " + bytes(size))
                }
                if !info.audio { Text("No audio track detected").foregroundStyle(.orange) }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct FileDrag: ViewModifier {
    let job: Job
    @ViewBuilder func body(content: Content) -> some View {
        if job.state == "Completed" {
            content.onDrag {
                guard let file = job.diskItem else { return NSItemProvider() }
                return NSItemProvider(object:file as NSURL)
            }
        } else { content }
    }
}

private struct DownloadColumns: View {
    let rows: LibraryRows
    @Binding var selection:Set<String>
    let store:QueueStore
    let inspect:(Job)->Void
    let remove:(Job)->Void
    @LocalState private var order = [KeyPathComparator(\Job.name)]
    var body: some View {
        Table(rows.sorted(using:order),selection:$selection,sortOrder:$order) {
            TableColumn("Name",value:\.name) { row in
                Label(row.name,systemImage:symbols[row.kind] ?? "doc").lineLimit(1)
                    .truncationMode(.middle).modifier(FileDrag(job:row))
            }.width(min:145,ideal:280)
            TableColumn("Status",value:\.state).width(min:65,ideal:80)
            TableColumn("Size",value:\.total) { row in
                Text(bytes(row.state == "Completed" ? row.done : row.total))
            }.width(min:60,ideal:77)
            TableColumn("Saved",value:\.done) { Text(bytes($0.done)) }.width(min:65,ideal:80)
            TableColumn("Speed",value:\.speed) { Text($0.speed > 0 ? bytes($0.speed)+"/s" : "—") }.width(min:60,ideal:85)
            TableColumn("Time left") { row in Text(row.remaining ?? "—") }.width(min:50,ideal:60)
        }
        .background(TableReselection(selection:$selection))
        .contextMenu(forSelectionType:String.self) { ids in
            if let item = rows.first(where: { ids.contains($0.id) }), ids.count == 1 {
                Button("Details…") { inspect(item) }
                if let link = item.downloadLink { CopyDownloadLink(link:link) }
                if item.state == "Completed" { Button("Show in Finder") { store.reveal(item) } }
                else { Button(item.running ? "Pause" : "Resume") { store.toggle(item) } }
                Button("Remove…") { remove(item) }.disabled(item.state == "Active")
            }
        } primaryAction: { ids in
            guard let item = rows.first(where: { ids.contains($0.id) }) else { return }
            if item.state == "Completed" { store.reveal(item) } else { inspect(item) }
        }
    }
}

private struct QueueDrag: ViewModifier {
    let store:QueueStore
    let job:Job
    let enabled:Bool
    @ViewBuilder func body(content:Content) -> some View {
        if enabled && job.state == "Queued" {
            content.draggable(job.id).dropDestination(for:String.self) { ids,_ in
                guard let id = ids.first else { return false }
                return store.move(id,before:job.id)
            }
        } else { content }
    }
}
