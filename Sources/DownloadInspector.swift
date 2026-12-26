import SwiftUI
import QuickLookThumbnailing

struct CopyDownloadLink: View {
    let link: String
    func copy(to board: NSPasteboard) {
        // Mark our own copies so clipboard monitoring won't reopen New Download.
        let item = NSPasteboardItem()
        item.setString(link,forType:.string)
        item.setString("local.current.transfers",forType:NSPasteboard.PasteboardType("org.nspasteboard.source"))
        board.clearContents()
        board.writeObjects([item])
    }

    var body: some View {
        Button { copy(to:.general) } label: {
            Label("Copy Download Link",systemImage:"doc.on.doc")
        }
    }
}

struct DownloadLinkRow: View {
    let link: String
    @LocalState private var expanded = false

    private var summary: String {
        if link.lowercased().hasPrefix("magnet:") { return "Magnet link" }
        if link.hasPrefix("/") { return link }
        guard var parts = URLComponents(string:link) else { return "Show full link" }
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        return (parts.string ?? "Show full link") + (link.contains("?") ? "?…" : "")
    }

    var body: some View {
        HStack(spacing:6) {
            Text("Download link").foregroundStyle(.secondary).fixedSize()
            Button { expanded = true } label: {
                Text(verbatim:summary).lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.link).help("Show full download link")
            .popover(isPresented:$expanded) {
                VStack(alignment:.leading,spacing:10) {
                    Text("Download link").font(.headline)
                    ScrollView {
                        Text(verbatim:link).textSelection(.enabled).fixedSize(horizontal:false, vertical:true)
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }.frame(maxHeight:160)
                    CopyDownloadLink(link:link)
                }.frame(width:380).padding()
            }
            CopyDownloadLink(link:link).labelStyle(.iconOnly).buttonStyle(.plain).help("Copy Download Link")
        }.contextMenu { CopyDownloadLink(link:link) }
    }
}

struct DownloadInspector: View {
    enum Tab: String, CaseIterable {
        case general = "General", details = "Details", progress = "Progress", connections = "Connections"
    }

    let job: Job
    @ObservedObject var history: SpeedHistory
    private var samples: [Int] { history.transfers[job.id] ?? [] }
    let reveal, more, close: () -> Void
    var availableHeight: CGFloat = 620
    var availableWidth: CGFloat = 750
    var preview: (URL) -> Void = { _ in }
    @AppStorage("downloadInspectorHeight") private var preferredHeight = 216.0
    @GestureState private var drag: CGFloat = 0
    @LocalState var tab: Tab = .general

    static func height(_ requested:CGFloat, in available:CGFloat) -> CGFloat {
        min(max(140,requested),max(140,available-130))
    }

    private var height: CGFloat {
        Self.height(Self.height(preferredHeight,in:availableHeight) - drag,in:availableHeight)
    }

    private var handle: some View {
        ZStack {
            Divider()
            Capsule().fill(.secondary.opacity(0.5)).frame(width:36,height:3)
        }
        .frame(height:9)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
        }
        .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global)
            .updating($drag) { value, offset, _ in offset = value.translation.height }
            .onEnded { value in
                let base = Self.height(preferredHeight,in:availableHeight)
                preferredHeight = Self.height(base-value.translation.height,in:availableHeight)
            })
        .onTapGesture(count:2) { preferredHeight = 216 }
        .help("Drag to resize or double-click to reset")
        .accessibilityLabel("Download details height")
        .accessibilityAdjustableAction { direction in
            preferredHeight = Self.height(height + (direction == .increment ? 32 : -32),in:availableHeight)
        }
    }

    private var active: Bool { job.state == "Active" }
    private var torrent: Bool { job.kind == "Torrent" }
    private var priority: String {
        if job.priority == true || job.lane == "Priority" { return "High" }
        return job.lane == "Background" ? "Low" : "Normal"
    }
    private var amount: String {
        job.total > 0 ? "\(bytes(job.done)) / \(bytes(job.total))" : bytes(job.done)
    }
    private var localSource: URL? {
        guard let link = job.downloadLink else { return nil }
        if link.hasPrefix("/") { return URL(filePath:link) }
        guard let url = URL(string:link), url.isFileURL else { return nil }
        return url
    }
    private var source: String {
        if let localSource { return localSource.path }
        guard let link = job.downloadLink else { return "—" }
        if link.lowercased().hasPrefix("magnet:") { return "Magnet link" }
        return URL(string:link)?.host ?? "—"
    }

    var body: some View {
        VStack(spacing:0) {
            handle
            HStack(spacing:4) {
                ForEach(Tab.allCases,id:\.self) { item in
                    Button { tab = item } label: {
                        Text(item.rawValue).font(.callout.weight(.medium))
                            .padding(.horizontal,8).padding(.vertical,3)
                            .foregroundStyle(item == tab ? Color.white : .primary)
                            .background(item == tab ? Color.accentColor : .clear, in:RoundedRectangle(cornerRadius:5))
                            .contentShape(Rectangle())
                    }.accessibilityAddTraits(item == tab ? .isSelected : [])
                }
                Spacer()
                Button(action:close) {
                    Image(systemName:"xmark").padding(5).contentShape(Rectangle())
                }.help("Close download details").accessibilityLabel("Close download details")
            }.buttonStyle(.plain).padding(.horizontal,10).padding(.vertical,3).background(.bar)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:8) {
                    switch tab {
                    case .general: general
                    case .details: details
                    case .progress: progress
                    case .connections: connections
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,14).padding(.vertical,10)
            }.id(job.id + tab.rawValue)
        }.font(.callout).frame(height:height).background(Color(nsColor:.controlBackgroundColor))
    }

    private var meter: some View {
        HStack {
            let completed = job.state == "Completed"
            let fraction = completed ? 1.0 : min(1,max(0,Double(job.done)/Double(max(1,job.total))))
            ProgressView(value:fraction).progressViewStyle(.linear)
            Text(job.total > 0 || completed ? "\(Int(fraction * 100))%" : job.state)
                .monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func stat(_ label:String, _ value:String) -> some View {
        VStack(alignment:.leading,spacing:2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85).help(value)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private var general: some View {
        HStack(alignment:.top,spacing:14) {
            DownloadThumbnail(job:job, side:min(max(84,height-132),max(84,availableWidth-444),300), preview:preview)
                .id(job.id)
            VStack(alignment:.leading,spacing:6) {
                HStack {
                    Text(job.name).font(.headline).lineLimit(1).truncationMode(.middle).help(job.name)
                    Spacer()
                    Text(job.state).foregroundStyle(.secondary)
                }
                HStack {
                    Button { NSWorkspace.shared.open(URL(filePath:job.folder)) } label: {
                        Text(job.folder).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }.buttonStyle(.plain).help("Open " + job.folder)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(job.folder,forType:.string)
                    } label: { Image(systemName:"doc.on.doc") }.buttonStyle(.plain).help("Copy folder path")
                    Spacer()
                    if job.state == "Completed" { Button("Show in Finder",action:reveal).controlSize(.small) }
                }
                meter
                HStack {
                    stat("Downloaded",amount)
                    if torrent {
                        let uploaded = job.uploaded ?? job.swarm?.uploaded
                        stat("Uploaded · ratio",uploaded.map {
                            bytes($0) + (job.done > 0 ? String(format:" · %.2f",Double($0)/Double(job.done)) : "")
                        } ?? "—")
                    } else { stat("Queue",job.lane) }
                    stat("Added",job.addedAt?.formatted(date:.numeric,time:.shortened) ?? "—")
                }
                HStack {
                    stat("Download speed",bytes(active ? job.speed : 0) + "/s")
                    if torrent { stat("Upload speed",bytes(active ? job.uploadSpeed ?? 0 : 0) + "/s") }
                    else { stat("Remaining",job.remaining ?? "—") }
                    stat("Priority",priority)
                }
                if let localSource {
                    HStack {
                        Text("Source").foregroundStyle(.secondary)
                        Button(source) { NSWorkspace.shared.activateFileViewerSelecting([localSource]) }
                            .buttonStyle(.link)
                        if let link = job.downloadLink { CopyDownloadLink(link:link).labelStyle(.iconOnly) }
                    }.lineLimit(1).truncationMode(.middle).help(source)
                } else if let link = job.downloadLink {
                    DownloadLinkRow(link:link)
                }
            }
        }
    }

    @ViewBuilder private var details: some View {
        HStack {
            Text(job.name).font(.headline).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("Transfer Details…",action:more).controlSize(.small)
        }
        if let link = job.downloadLink { DownloadLinkRow(link:link) }
        LabeledContent("Location",value:job.path.isEmpty ? job.folder : job.path)
        LabeledContent("Type",value:job.kind)
        LabeledContent("Queue",value:job.lane)
        if job.kind == "Media" {
            LabeledContent("Quality",value:job.quality)
            if let format = job.videoFormat { LabeledContent("Format",value:format) }
        }
        if torrent {
            LabeledContent("Files",value:job.selectedFiles.map { "\($0.count) selected" } ?? "All")
            LabeledContent("Sequential download",value:job.sequential == true ? "On" : "Off")
        }
        if let limit = job.limitKiB, limit > 0 { LabeledContent("Speed limit",value:"\(limit) KiB/s") }
        if let date = job.startAt { LabeledContent("Scheduled",value:date.formatted()) }
        if let checksum = job.checksum { LabeledContent("SHA-256",value:checksum).textSelection(.enabled) }
        if !job.detail.isEmpty { Text(job.detail).foregroundStyle(.secondary).textSelection(.enabled) }
    }

    @ViewBuilder private var progress: some View {
        HStack {
            Text(amount).font(.headline)
            Spacer()
            Text(job.remaining.map { "\($0) remaining" } ?? job.state)
        }
        meter
        if active {
            ActivityGraph(samples:samples)
            Text("Download speed  ·  \(bytes(job.speed))/s  ·  Peak \(bytes(max(job.speed,samples.max() ?? 0)))/s over \(max(1,samples.count))s")
                .foregroundStyle(.secondary)
        }
        if let ranges = job.segmentMap, job.total > 0 { RangeMap(ranges:ranges,size:job.total,requests:active ? job.requestsInFlight ?? [] : []) }
        if let swarm = job.swarm, let cells = swarm.pieceCells, !cells.isEmpty {
            TorrentPieceGrid(cells:cells,swarm:swarm,active:job.state == "Active")
        }
        if let files = job.swarm?.torrentEntries, let done = job.swarm?.fileDone, files.count == done.count {
            DisclosureGroup("Selected files (\(files.count))") {
                LazyVStack(spacing:7) {
                    ForEach(files.indices,id:\.self) { index in
                        let file = files[index]
                        HStack(spacing:12) {
                            Text(file.name).lineLimit(1).truncationMode(.middle).help(file.name)
                            Spacer()
                            Text(bytes(done[index])+" / "+bytes(file.size)).monospacedDigit()
                            ProgressView(value:file.size == 0 ? 1 : Double(done[index])/Double(file.size)).frame(width:92)
                        }.font(.caption)
                    }
                }
            }
        }
    }

    @ViewBuilder private var connections: some View {
        if !active {
            Text("No active connections").font(.headline)
            Text(job.state).foregroundStyle(.secondary)
        } else if torrent {
            if let swarm = job.swarm {
                Text(swarm.health).font(.headline)
                Text("Peers \(swarm.peers)  ·  Seeds \(swarm.seeds)  ·  Known \(swarm.known)  ·  Verified trackers \(swarm.verified)/\(swarm.trackers)")
                PeerConnections(peers:job.peerRates ?? [])
            } else { Text("Waiting for peer information…") }
        } else if job.kind == "File" {
            HTTPConnections(job:job)
        } else {
            Text(source).font(.headline).lineLimit(1).truncationMode(.middle)
            Text("The media downloader reports overall speed only.").foregroundStyle(.secondary)
            Text("\(bytes(job.speed))/s total")
        }
    }
}

// Native tables keep a clicked row selected. Observe only clicks inside this
// table, leaving sorting, dragging, modified clicks and double-clicks to AppKit.
struct TableReselection: NSViewRepresentable {
    @Binding var selection: Set<String>

    final class Marker: NSView {
        var monitor: Any?
        var pending: DispatchWorkItem?
        var selection: Binding<Set<String>>?

        override func hitTest(_ point:NSPoint) -> NSView? { nil }

        func start() {
            monitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseDragged]) { [weak self] event in
                self?.observe(event)
                return event
            }
        }

        private func observe(_ event:NSEvent) {
            pending?.cancel()
            pending = nil
            guard event.type == .leftMouseDown, event.clickCount == 1,
                  event.modifierFlags.intersection([.shift,.command,.control,.option]).isEmpty,
                  let window, event.window === window, let content = window.contentView,
                  bounds.contains(convert(event.locationInWindow,from:nil)),
                  let ids = selection?.wrappedValue, ids.count == 1 else { return }
            var hit = content.hitTest(content.superview?.convert(event.locationInWindow,from:nil) ?? event.locationInWindow)
            while let current = hit, !(current is NSTableView) { hit = current.superview }
            guard let table = hit as? NSTableView else { return }
            let row = table.row(at:table.convert(event.locationInWindow,from:nil))
            guard row == -1 || table.isRowSelected(row) else { return }
            let action = DispatchWorkItem { [weak self] in
                guard let self, self.selection?.wrappedValue == ids,
                      NSEvent.pressedMouseButtons & 1 == 0 else { return }
                self.selection?.wrappedValue = []
            }
            pending = action
            DispatchQueue.main.asyncAfter(deadline:.now()+NSEvent.doubleClickInterval,execute:action)
        }
    }

    func makeNSView(context:Context) -> Marker {
        let view = Marker()
        view.start()
        return view
    }
    func updateNSView(_ view:Marker,context:Context) { view.selection = $selection }
    static func dismantleNSView(_ view:Marker,coordinator:()) {
        if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
        view.pending?.cancel()
    }
}

private struct DownloadThumbnail: View {
    let job: Job
    let side: CGFloat
    let preview: (URL) -> Void
    @LocalState private var image: NSImage?
    @LocalState private var file: URL?
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let file, let image {
                Button {
                    if job.previewFile == file { preview(file) }
                } label: {
                    Image(nsImage:image).resizable().scaledToFit()
                        .frame(width:side,height:side)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("Quick Look").accessibilityLabel("Preview " + job.name)
            } else {
                Button { NSWorkspace.shared.open(URL(filePath:job.folder)) } label: {
                    Image(systemName:"folder.fill").resizable().scaledToFit()
                        .foregroundStyle(.cyan.gradient).frame(width:52,height:52)
                }.buttonStyle(.plain).help("Open destination folder")
            }
        }
        .task(id:job.state + job.path + String(job.missing == true)) {
            file = nil
            image = nil
            guard let url = job.previewFile else { return }
            file = url
            image = NSWorkspace.shared.icon(forFile:url.path)
            let request = QLThumbnailGenerator.Request(fileAt:url,size:CGSize(width:300,height:300),
                                                       scale:scale,representationTypes:.thumbnail)
            let generator = QLThumbnailGenerator.shared
            await withTaskCancellationHandler {
                if let result = try? await generator.generateBestRepresentation(for:request),
                   !Task.isCancelled, job.previewFile == url {
                    image = result.nsImage
                }
            } onCancel: {
                generator.cancel(request)
            }
        }
    }
}

extension Job {
    // The in-progress disk item is a staging directory. Only preview a finished,
    // regular file that still belongs to this history entry.
    var previewFile: URL? {
        guard state == "Completed", missing != true, let url = diskItem,
              let identity = outputIdentity, Job.identity(url) == identity,
              let values = try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        return url
    }
}

private struct PeerConnections: View {
    let peers: [PeerRate]
    @AppStorage("showPeerAddresses") private var showAddresses = true

    var body: some View {
        HStack(spacing:8) {
            Text(showAddresses ? "IP address and port" : "Peer")
            Button { showAddresses.toggle() } label: {
                Image(systemName:showAddresses ? "eye.slash" : "eye")
            }.buttonStyle(.plain)
                .help(showAddresses ? "Hide IP addresses" : "Show IP addresses")
                .accessibilityLabel(showAddresses ? "Hide IP addresses" : "Show IP addresses")
            Spacer()
            Text("Done").frame(width:46,alignment:.trailing)
            Text("Download").frame(width:86,alignment:.trailing)
            Text("Upload").frame(width:86,alignment:.trailing)
        }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
        if peers.isEmpty {
            Text("Waiting for connected peers…").foregroundStyle(.secondary)
        }
        LazyVStack(spacing:6) {
            ForEach(peers.indices,id:\.self) { index in
                let peer = peers[index]
                HStack(spacing:8) {
                    if showAddresses, let address = peer.endpoint {
                        Text(address).font(.system(.callout,design:.monospaced))
                            .lineLimit(1).truncationMode(.middle).help(address)
                            .contextMenu {
                                Button("Copy IP Address") { copy(peer.ip ?? address) }
                                Button("Copy Address and Port") { copy(address) }
                            }
                    } else { Text("Peer \(index+1)") }
                    Spacer(minLength:0)
                    Text("\(peer.percent)%").frame(width:46,alignment:.trailing)
                    Text(bytes(peer.down)+"/s").frame(width:86,alignment:.trailing)
                    Text(bytes(peer.up)+"/s").frame(width:86,alignment:.trailing)
                }.monospacedDigit().lineLimit(1)
            }
        }
    }

    private func copy(_ text:String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text,forType:.string)
    }
}
