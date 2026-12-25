import Foundation

extension Job {
    var displaySize: Int { state == "Completed" && done > 0 ? done : total }
    var downloadRate: Int { state == "Active" ? speed : 0 }
    var uploadRate: Int { state == "Active" && kind == "Torrent" ? uploadSpeed ?? 0 : 0 }
}

/// Progress updates keep queue membership and date ranks intact.
final class DateRanks {
    private var keys: [(String,Date?)] = []
    private(set) var order: [Int] = []
    private(set) var ranks: [String:Int] = [:]

    func refresh(_ jobs:[Job]) {
        if keys.count == jobs.count && jobs.indices.allSatisfy({
            jobs[$0].id == keys[$0].0 && jobs[$0].addedAt == keys[$0].1
        }) { return }
        keys = jobs.map { ($0.id, $0.addedAt) }
        order = Array(keys.indices)
        order.sort { (keys[$0].1 ?? .distantPast) < (keys[$1].1 ?? .distantPast) }
        ranks = Dictionary(minimumCapacity:jobs.count)
        for (offset,i) in order.enumerated() { ranks[keys[i].0] = offset + 1 }
    }
}

/// Numbers reflect date added across the entire library. Sidebar totals include rows hidden by search or lane.
struct LibrarySnapshot {
    let rows: [Job]
    let counts: [String:Int]
    let numbers: [String:Int]

    init(_ jobs: [Job], filter: String, lane: String, search: String, sort: String, reversed: Bool = false, dates: DateRanks = DateRanks()) {
        var totals = ["All Downloads": jobs.count]
        var indices = [Int]()
        indices.reserveCapacity(jobs.count)
        // Queue order can change independently of the time a transfer was added.
        // Stable sorting keeps legacy undated jobs and equal timestamps in queue order.
        dates.refresh(jobs)
        for i in dates.order {
            let job = jobs[i]
            totals[job.state, default:0] += 1
            totals[job.kind, default:0] += 1
            guard lane == "All queues" || job.lane == lane,
                  filter == "All Downloads" || filter == job.state || filter == job.kind,
                  search.isEmpty || job.name.localizedCaseInsensitiveContains(search)
                    || job.folder.localizedCaseInsensitiveContains(search)
                    || job.kind.localizedCaseInsensitiveContains(search)
                    || job.state.localizedCaseInsensitiveContains(search) else { continue }
            indices.append(i)
        }
        numbers = dates.ranks
        counts = totals
        // Preserve newest-first ties while sorting lightweight indices.
        if sort == "Queue order" { indices.sort() }
        else if sort != "Oldest" { indices.reverse() }
        func ordered(_ a: Int, _ b: Int) -> Bool {
            let lhs = jobs[reversed ? b : a], rhs = jobs[reversed ? a : b]
            switch sort {
            case "Name": return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case "Size": return lhs.displaySize > rhs.displaySize
            case "Completed": return lhs.done > rhs.done
            case "Speed": return lhs.downloadRate > rhs.downloadRate
            case "Upload": return lhs.uploadRate > rhs.uploadRate
            case "Status": return lhs.state < rhs.state
            default: return false
            }
        }
        if !["Newest","Oldest","Queue order"].contains(sort) { indices.sort(by:ordered) }
        rows = indices.map { jobs[$0] }
    }
}
