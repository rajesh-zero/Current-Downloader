import Foundation

/// Compile with optimization alongside the QueueStore sources and LibrarySnapshot.
@main struct LibraryPerformance {
    @MainActor static func main() {
        var jobs = (0..<10000).map { i in
            Job(url:"",kind:"File",quality:"",folder:"/Downloads",name:"Example \((i*7919)%10000).zip",
                state:i == 0 ? "Active" : "Completed",addedAt:Date(timeIntervalSince1970:Double(i)))
        }
        for (sort,search) in [("Newest",""),("Name",""),("Newest","example")] {
            let cache = DateRanks()
            var samples = [Double]()
            for i in 0..<9 {
                let start = ProcessInfo.processInfo.systemUptime
                jobs[0].done = i
                let result = LibrarySnapshot(jobs,filter:"All Downloads",lane:"All queues",search:search,sort:sort,dates:cache)
                precondition(result.rows.count == jobs.count)
                precondition(result.rows.first(where: { $0.id == jobs[0].id })?.done == i)
                if i > 0 { samples.append((ProcessInfo.processInfo.systemUptime-start)*1000) }
            }
            print(sort,search,"median ms",samples.sorted()[4])
        }
    }
}
