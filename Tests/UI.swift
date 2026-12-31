import SwiftUI

@main struct CheckLayout {
    @MainActor static func main() {
        _ = NSApplication.shared
        let temp = URL.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:temp) }
        let store = QueueStore(history:temp.appending(path:"sample.json"), monitor:false)
        store.jobs = ["Active","Completed","Failed","Paused"].map {
            Job(url:"",kind:"File",quality:"Best",folder:temp.path,name:"Example.mp4",state:$0,done:10,total:20)
        }
        store.sleepAfterQueue = true
        store.shutdownDialog = true
        precondition(!store.sleepAfterQueue && store.shutdownDialog)
        precondition(QueueStore.shutdownRequest().eventID == AEEventID(kAEShowShutdownDialog))
        store.shutdownDialog = false
        precondition(DownloadIndex.titles(store.jobs) == [store.jobs[1].id:"Example.mp4"])
        let totals = TransferTotals(store.jobs)
        precondition(totals.complete == 1 && totals.failed == 1 && totals.received == 40 && totals.sent == 0)
        let swarmTest = QueueStore(history:temp.appending(path:"swarm.json"), monitor:false)
        let partial = Job(url:"",kind:"Torrent",quality:"",folder:temp.path,name:"test",state:"Paused")
        swarmTest.jobs = [partial]
        let target = temp.appending(path:"new")
        let sub = ".current-" + partial.id
        for path in [temp.appending(path:sub), target] {
            try! FileManager.default.createDirectory(at:path,withIntermediateDirectories:true)
        }
        swarmTest.editSwarm(partial,trackers:"http://bad",destination:target)
        precondition(swarmTest.jobs[0].folder == temp.path)
        swarmTest.editSwarm(partial,trackers:"udp://example.org:42",destination:target)
        precondition(swarmTest.jobs[0].extraTrackers == ["udp://example.org:42"])
        precondition(FileManager.default.fileExists(atPath:target.appending(path:sub).path))
        let signedLink = "https://example.org/master.m3u8?hash=a+b%3D&validto=123"
        precondition(QueueStore.incoming(CurrentLifecycle.serviceURL(signedLink)!)?.url == signedLink)
        precondition(CurrentLifecycle.serviceURL("file:///tmp/sample.torrent")?.isFileURL == true)
        precondition(CurrentLifecycle.serviceURL("file:///tmp/private.txt") == nil)
        let pasteboard = NSPasteboard.withUniqueName()
        CopyDownloadLink(link:signedLink).copy(to:pasteboard)
        precondition(pasteboard.string(forType:.string) == signedLink)
        precondition(pasteboard.types?.contains(where: { $0.rawValue == "org.nspasteboard.source" }) == true)
        pasteboard.releaseGlobally()
        print("Copy Download Link preserved the signed query on an isolated pasteboard")
        let trusted = String(repeating:"a",count:32)
        let config = try! ChromePairing.manifest(id:trusted,executable:temp)
        let manifest = try! JSONSerialization.jsonObject(with:config) as! [String:Any]
        precondition(manifest["allowed_origins"] as? [String] == ["chrome-extension://"+trusted+"/"])
        precondition((try? ChromePairing.manifest(id:"*",executable:temp)) == nil)
        let sample = store.jobs
        do {
            let cache = DateRanks()
            var many = (0..<10_000).map { Job(url:"",kind:"File",quality:"",folder:"",name:String($0)) }
            cache.refresh(many)
            many[0].done = 999
            let refreshed = LibrarySnapshot(many,filter:"All Downloads",lane:"All queues",search:"",sort:"Newest",dates:cache)
            precondition(refreshed.rows.last?.done == 999 && refreshed.numbers[many[0].id] == 1)
            func check(_ search:String, _ sort:String) -> LibrarySnapshot {
                LibrarySnapshot(many,filter:"All Downloads",lane:"All queues",search:search,sort:sort,dates:cache)
            }
            precondition(check("probe","Name").rows.isEmpty)
            many[1].name = "probe"
            precondition(check("probe","Name").rows.ids == [many[1].id])
            many[2].folder = "/probe"
            many[2].state = "Failed"
            precondition(check("probe","Name").counts["Failed"] == 1)
            precondition(check("probe","Name").rows.count == 2)
            precondition(check("","Completed").rows.first?.done == 999)
            many[3].done = 1100
            precondition(check("","Completed").rows.first?.done == 1100)
            many.swapAt(0, 500)
            cache.refresh(many)
            precondition(cache.ranks[many[0].id] == 1)
            many[0].addedAt = Date()
            cache.refresh(many)
            precondition(cache.ranks[many[0].id] == 10_000)
        }
        for order in ["Newest","Oldest","Queue order","Name","Size","Speed","Status"] {
            let result = LibrarySnapshot(sample, filter:"All Downloads", lane:"All queues", search:"", sort:order)
            var expected = Array(sample.reversed())
            if order == "Oldest" || order == "Queue order" { expected = sample }
            if order == "Size" { expected = [sample[3], sample[2], sample[0], sample[1]] }
            if order == "Status" { expected.sort { $0.state < $1.state } }
            precondition(Array(result.rows) == expected)
            precondition(result.counts["File"] == 4 && result.counts["Completed"] == 1)
        }
        let filtered = LibrarySnapshot(sample, filter:"File", lane:"Main", search:"FAIL", sort:"Newest")
        precondition(Array(filtered.rows) == [sample[2]] && filtered.counts["All Downloads"] == 4)
        precondition(LibrarySnapshot(sample, filter:"Active", lane:"Background", search:"", sort:"Size").rows.isEmpty)
        let library = NSHostingView(rootView:Library(store:store).frame(width:960,height:620))
        library.layoutSubtreeIfNeeded()
        precondition(library.fittingSize.width == 960)
        let rowSamples = sample.map { item in
            var row = item
            row.name = "Example project – a long video filename for narrower windows.mp4"
            row.done = 26_100_000
            row.total = 104_100_000
            if row.state == "Active" { row.kind = "Torrent"; row.uploadSpeed = 842000 }
            row.speed = row.state == "Active" ? 12_300_000 : 0
            row.detail = row.state == "Failed" ? "The link expired. Update the link and retry." : ""
            row.path = "/Users/Example/Downloads/Example.mp4"
            return row
        }
        let firstLayout = TransferTableLayout(width:900)
        var custom = firstLayout.resized(ColumnSettings(), index:2, delta:40)
        let resized = TransferTableLayout(width:900, settings:custom)
        precondition(resized.widths[1] == firstLayout.widths[1] && resized.widths[2] == firstLayout.widths[2] + 40)
        custom.show(.upload,false)
        custom.show(.actions,false)
        let restored = try! JSONDecoder().decode(ColumnSettings.self,from:JSONEncoder().encode(custom))
        let hidden = TransferTableLayout(width:900,settings:restored)
        precondition(restored == custom && hidden.groups.flatMap { $0 } == [.number,.name,.size,.completed,.download,.status])
        for column in TransferColumn.allCases { custom.show(column,false) }
        precondition(custom.hidden.count == TransferColumn.allCases.count - 1)
        var sortJobs = rowSamples
        sortJobs[0].done += 1
        sortJobs[0].name = "A"
        for column in TransferColumn.allCases where column != .actions && column != .number {
            let key = column.sortKey
            let normal = LibrarySnapshot(sortJobs,filter:"All Downloads",lane:"All queues",search:"",sort:key)
            let reverse = LibrarySnapshot(sortJobs,filter:"All Downloads",lane:"All queues",search:"",sort:key,reversed:true)
            if column == .size {
                precondition(normal.rows.last == sortJobs[1] && reverse.rows.first == sortJobs[1])
            } else {
                precondition(normal.rows.first == sortJobs[0] && reverse.rows.last == sortJobs[0])
            }
        }
        print("Column widths, visibility, persistence and two-way header sorting passed")
        var dated = rowSamples
        dated[0].addedAt = Date(timeIntervalSince1970:300)
        dated[1].addedAt = Date(timeIntervalSince1970:100)
        dated[3].addedAt = Date(timeIntervalSince1970:200)
        func snapshot(_ order:String, filter:String = "All Downloads") -> LibrarySnapshot {
            LibrarySnapshot(dated,filter:filter,lane:"All queues",search:"",sort:order)
        }
        let newest = snapshot("Newest")
        precondition(Array(newest.rows) == [dated[0],dated[3],dated[1],dated[2]])
        precondition(Array(snapshot("Oldest").rows) == Array(newest.rows.reversed()))
        precondition(Array(snapshot("Queue order").rows) == dated)
        precondition(snapshot("Name",filter:"Active").numbers[dated[0].id] == 4)
        precondition(newest.numbers[dated[2].id] == 1)
        print("Date-added numbering, filtering, manual queue and legacy order passed")
        for width in [460, 740, 900] {
            let rows = TransferTableContainer(width:CGFloat(width),enabled:true,sort:.constant("Newest"),reversed:.constant(false)) { layout in
                VStack(spacing:0) {
                    ForEach(newest.rows) { item in
                        TransferRow(table:layout,number:newest.numbers[item.id]!,job:item,store:store,remove:{}).padding(.horizontal,14)
                        Divider().padding(.horizontal,22)
                    }
                }
            }.frame(width:CGFloat(width)).background(Color(nsColor:.windowBackgroundColor))
            let view = NSHostingView(rootView:rows)
            view.frame.size = view.fittingSize
            view.layoutSubtreeIfNeeded()
            precondition(view.bounds.width == CGFloat(width) && (230...320).contains(view.bounds.height))
            if let folder = ProcessInfo.processInfo.environment["PANEL_PREVIEW"],
               let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) {
                view.cacheDisplay(in:view.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:
                    URL(filePath:folder).appending(path:"Rows-\(width).png"))
            }
        }
        for kind in ["File","Media","Torrent"] {
            let view = NSHostingView(rootView:AddView(initial:kind,existing:[]) { _ in })
            view.layoutSubtreeIfNeeded()
            let size = view.fittingSize
            print(kind,size)
            precondition(size.width == 510 && size.height < 750 && size.height > 100)
        }
        var job = Job(url:"/Downloads/Ubuntu.iso.torrent",kind:"Torrent",quality:"Best",
                      folder:"/Users/Example/Downloads",name:"ubuntu-26.04.1-desktop-amd64.iso",
                      state:"Active",done:4460000,total:6480000000,speed:37300,addedAt:.now)
        job.swarm = Swarm(peers:1,seeds:1,known:4,trackers:2,verified:1,uploaded:42000,
                          health:"Seed connected",pieceCells:[PieceCell(verified:1,available:1,missing:1)],preview:nil)
        let peerEvent = """
        {"peerRates":[{"ip":"192.0.2.27","port":51413,"down":37300,"up":0,"percent":100},
                      {"ip":"2001:db8::1","port":6881,"down":0,"up":3100,"percent":75}]}
        """
        job.peerRates = try! JSONDecoder().decode(Update.self,from:Data(peerEvent.utf8)).peerRates
        precondition(job.peerRates?.first?.endpoint == "192.0.2.27:51413")
        precondition(job.peerRates?.last?.endpoint == "[2001:db8::1]:6881")
        let savedPeers = try! JSONDecoder().decode(Job.self,from:JSONEncoder().encode(job)).peerRates!
        precondition(savedPeers.allSatisfy { $0.ip == nil && $0.port == nil } && savedPeers[0].down == 37300)
        let cells = (0..<1000).map { index -> PieceCell in
            let verified = index % 5 == 0 ? 1 : 0
            let active = index % 23 == 0 ? 1 : 0
            return PieceCell(verified:verified,available:5-verified-active,missing:0,downloading:active)
        }
        let payload = String(decoding:try! JSONEncoder().encode(cells),as:UTF8.self)
        let event = """
        {"swarm":{"peers":96,"seeds":70,"known":100,"trackers":2,"verified":1,"uploaded":0,
        "health":"Seed connected","pieceLength":1024,"torrentBytes":5119500,"pieceCells":\(payload)}}
        """
        let decoded = try! JSONDecoder().decode(Update.self,from:Data(event.utf8))
        precondition(decoded.swarm?.pieceCells == cells)
        let flat = cells.flatMap { [$0.verified, $0.available, $0.missing, $0.downloading ?? 0] }
        var update = decoded
        update.swarm?.pieceCells = nil
        update.pieceCounts = flat
        let first = update.resolvedSwarm(previous:nil)
        precondition(first?.pieceCells == cells)
        update.pieceCounts = nil
        precondition(update.resolvedSwarm(previous:first)?.pieceCells == cells)
        precondition(update.resolvedSwarm(previous:nil)?.pieceCells == nil)
        let grid = TorrentPieceGrid(cells:cells,swarm:decoded.swarm!,active:true)
        precondition(grid.detail(0).contains("1–5") && grid.detail(0).contains("20%"))
        precondition(grid.detail(999).contains(bytes(4620)))
        precondition(TorrentPieceGrid.index(at:CGPoint(x:9,y:9),columns:3,count:5) == 4)
        precondition(TorrentPieceGrid.index(at:CGPoint(x:17,y:9),columns:3,count:5) == nil)
        precondition(TorrentPieceGrid.index(at:CGPoint(x:25,y:1),columns:3,count:5) == nil)
        let legacy = """
        {"peers":1,"seeds":1,"known":1,"trackers":1,"verified":1,"uploaded":0,"health":"Seed connected","blocks":[1,1]}
        """
        let old = try! JSONDecoder().decode(Swarm.self,from:Data(legacy.utf8))
        precondition(old.pieceCells == nil)
        if let folder = ProcessInfo.processInfo.environment["PANEL_PREVIEW"] {
            job.swarm = decoded.swarm
            job.done = job.total / 25
            UserDefaults.standard.set(360.0,forKey:"downloadInspectorHeight")
            defer { UserDefaults.standard.removeObject(forKey:"downloadInspectorHeight") }
            store.speedHistory.transfers[job.id] = [22000,30000,37300]
            let panel = DownloadInspector(job:job,history:store.speedHistory,reveal:{},more:{},close:{},tab:.progress)
            let view = NSHostingView(rootView:panel.frame(width:606))
            let window = NSWindow(contentRect:NSRect(x:-4000,y:0,width:606,height:360),styleMask:.borderless,backing:.buffered,defer:false)
            window.contentView = view
            window.orderFront(nil)
            RunLoop.current.run(until:Date().addingTimeInterval(0.25))
            view.layoutSubtreeIfNeeded()
            let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:bitmap)
            try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(filePath:folder).appending(path:"Torrent-1000.png"))
            window.orderOut(nil)
        }
        var fileJob = Job(url:"https://example.org/file",kind:"File",quality:"",folder:temp.path,
                          name:"Example.iso",state:"Active",done:53000000,total:100000000,speed:14000000)
        fileJob.segmentMap = [[0,20000000,20000000],[20000000,32000000,40000000],
                              [40000000,44000000,60000000],[60000000,76000000,80000000],
                              [80000000,81000000,100000000]]
        fileJob.requestsInFlight = [1,2,3,4].map { i in
            RangeRequest(index:i,host:"example.org",slot:i,speed:i*1400000)
        }
        let oldRequest = try! JSONDecoder().decode(RangeRequest.self,from:Data(#"{"index":4,"host":"example.org"}"#.utf8))
        precondition(oldRequest.number == 5 && oldRequest.speed == nil)
        for width in [480,720] {
            let panel = HTTPConnections(job:fileJob)
            let view = NSHostingView(rootView:VStack(alignment:.leading,spacing:10) { panel }
                .font(.callout).padding(14).frame(width:CGFloat(width)).background(Color(nsColor:.windowBackgroundColor)))
            view.frame.size = view.fittingSize
            view.layoutSubtreeIfNeeded()
            precondition(view.bounds.height > 150 && view.bounds.height < 300)
            if let folder = ProcessInfo.processInfo.environment["PANEL_PREVIEW"],
               let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) {
                view.cacheDisplay(in:view.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:
                    URL(filePath:folder).appending(path:"HTTP-\(width).png"))
            }
        }
        precondition(DownloadInspector.height(400,in:620) == 400)
        precondition(DownloadInspector.height(900,in:480) == 350)
        precondition(DownloadInspector.height(50,in:620) == 140)
        for width in [500,900] {
            for tab in DownloadInspector.Tab.allCases {
                store.speedHistory.transfers[job.id] = [0,37300]
                let panel = DownloadInspector(job:job,history:store.speedHistory,reveal:{},more:{},close:{},tab:tab)
                let view = NSHostingView(rootView:panel.frame(width:CGFloat(width)))
                view.frame.size = view.fittingSize
                view.layoutSubtreeIfNeeded()
                precondition(view.bounds.width == CGFloat(width) && view.bounds.height == 216)
                if let folder = ProcessInfo.processInfo.environment["PANEL_PREVIEW"],
                   let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) {
                    view.cacheDisplay(in:view.bounds,to:bitmap)
                    try! bitmap.representation(using:.png,properties:[:])!.write(to:
                        URL(filePath:folder).appending(path:"\(tab.rawValue)-\(width).png"))
                }
            }
        }
        let file = temp.appending(path:"sample.txt")
        try! FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
        try! Data("File preview".utf8).write(to:file)
        var saved = Job(url:"",kind:"File",quality:"",folder:temp.path,name:"sample.txt",
                        state:"Completed",path:file.path,outputIdentity:Job.identity(file))
        precondition(saved.previewFile == file)
        saved.outputIdentity = "replaced"
        precondition(saved.previewFile == nil)
        let directory = temp.appending(path:"folder")
        try! FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false)
        saved.path = directory.path
        saved.outputIdentity = Job.identity(directory)
        precondition(saved.previewFile == nil)
        print("All inspector tabs passed at compact and wide sizes")
        store.quit()
    }
}
