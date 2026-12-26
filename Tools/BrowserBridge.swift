// Single-message Chrome native host. Only report aggregate progress.
import AppKit

func exact(_ count:Int) -> Data? {
    var data = Data()
    while data.count < count {
        let chunk = FileHandle.standardInput.readData(ofLength:count-data.count)
        guard !chunk.isEmpty else { return nil }
        data.append(chunk)
    }
    return data
}

func reply(_ result:[String:Any]) -> Never {
    guard let data = try? JSONSerialization.data(withJSONObject:result) else { exit(1) }
    var length = UInt32(data.count).littleEndian
    FileHandle.standardOutput.write(Data(bytes:&length,count:4))
    FileHandle.standardOutput.write(data)
    exit(0)
}

guard let header = exact(4) else { exit(1) }
let length = Int(UInt32(littleEndian:header.withUnsafeBytes { $0.loadUnaligned(as:UInt32.self) }))
guard length > 0, length <= 65536, let bytes = exact(length),
      let request = try? JSONSerialization.jsonObject(with:bytes) as? [String:String] else {
    reply(["ok":false])
}
let support = URL.applicationSupportDirectory.appending(path:"Current")
let progress = support.appending(path:"browser-progress.json")
if request["type"] == "status" {
    guard !NSRunningApplication.runningApplications(withBundleIdentifier:"local.current.transfers").isEmpty,
          let timestamp = try? progress.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,
          timestamp.timeIntervalSinceNow > -15, let data = try? Data(contentsOf:progress),
          let values = try? JSONDecoder().decode([String:Int].self,from:data) else {
        reply(["ok":true,"count":0,"speed":0])
    }
    reply(["ok":true,"count":values["count"] ?? 0,"speed":values["speed"] ?? 0])
}
if request["type"] == "offer", let raw = request["url"], raw.utf8.count < 32768,
   let url = URL(string:raw), ["http","https"].contains(url.scheme),
   url.user == nil, url.password == nil, url.host != nil,
   let executable = Bundle.main.executableURL {
    let app = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard app.pathExtension == "app", Bundle(url:app)?.bundleIdentifier == "local.current.transfers" else { reply(["ok":false]) }
    let token = UUID().uuidString
    var components = URLComponents(string:"currentdl://add")!
    components.queryItems = [.init(name:"url",value:raw),.init(name:"title",value:request["name"]),
                             .init(name:"handoff",value:token)]
    guard let offer = components.url else { reply(["ok":false]) }
    let center = DistributedNotificationCenter.default()
    let observer = center.addObserver(forName:.init("local.current.accepted"),object:token,queue:.main) { _ in
        reply(["ok":true])
    }
    NSWorkspace.shared.open([offer],withApplicationAt:app,configuration:.init()) { _,error in
        if error != nil { reply(["ok":false]) }
    }
    RunLoop.main.run(until:Date().addingTimeInterval(8))
    center.removeObserver(observer)
}
reply(["ok":false])
