import Foundation

extension Job {
    var displaySize: Int { state == "Completed" && done > 0 ? done : total }
    var downloadRate: Int { state == "Active" ? speed : 0 }
    var uploadRate: Int { state == "Active" && kind == "Torrent" ? uploadSpeed ?? 0 : 0 }
}

/// Numbers reflect date added across the entire library. Sidebar totals include rows hidden by search or lane.
struct LibrarySnapshot {
    let rows: [Job]
    let counts: [String:Int]
    let numbers: [String:Int]

    init(_ jobs: [Job], filter: String, lane: String, search: String, sort: String, reversed: Bool = false) {
        var totals = ["All Downloads": jobs.count]
        var indices = [Int]()
        indices.reserveCapacity(jobs.count)
        // Queue order can change independently of the time a transfer was added.
        // Stable sorting keeps legacy undated jobs and equal timestamps in queue order.
        var chronological = Array(jobs.indices)
        chronological.sort { (jobs[$0].addedAt ?? .distantPast) < (jobs[$1].addedAt ?? .distantPast) }
        var ranks = [String:Int](minimumCapacity:jobs.count)
        for (offset, i) in chronological.enumerated() {
            ranks[jobs[i].id] = offset + 1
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
        numbers = ranks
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
