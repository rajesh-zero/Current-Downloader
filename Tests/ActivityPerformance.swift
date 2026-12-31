import Foundation

@main struct ActivityPerformance {
    @MainActor static func main() {
        let folder = URL.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let store = QueueStore(history:folder.appending(path:"sample.json"),monitor:false)
        store.jobs = (0..<10000).map { _ in Job(url:"",kind:"File",quality:"",folder:"",name:"Example",state:"Completed") }
        store.jobs[9999].state = "Active"
        let start = ProcessInfo.processInfo.systemUptime
        for i in 1...250 {
            store.jobs[9999].speed = i
            precondition(store.activeCount == 1 && store.speed == i)
            precondition(store.speed == i)
        }
        print("250 updates with menu and sidebar reads (ms)",(ProcessInfo.processInfo.systemUptime-start)*1000)
        store.jobs[9999].state = "Paused"
        precondition(store.activeCount == 0 && store.speed == 0)
        store.jobs.removeLast()
        precondition(store.activeCount == 0)
    }
}
