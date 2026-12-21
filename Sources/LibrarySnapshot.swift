import Foundation

/// One pass per library update. Sidebar totals include rows hidden by search or lane.
struct LibrarySnapshot {
    let rows: [Job]
    let counts: [String:Int]

    init(_ jobs: [Job], filter: String, lane: String, search: String, sort: String) {
        var totals = ["All Downloads": jobs.count]
        var indices = [Int]()
        indices.reserveCapacity(jobs.count)
        for i in jobs.indices {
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
        counts = totals
        // Preserve newest-first ties while sorting lightweight indices.
        if sort != "Oldest" && sort != "Queue order" { indices.reverse() }
        switch sort {
        case "Name": indices.sort { jobs[$0].name.localizedStandardCompare(jobs[$1].name) == .orderedAscending }
        case "Size": indices.sort { max(jobs[$0].done,jobs[$0].total) > max(jobs[$1].done,jobs[$1].total) }
        case "Speed": indices.sort { jobs[$0].speed > jobs[$1].speed }
        case "Status": indices.sort { jobs[$0].state < jobs[$1].state }
        default: break
        }
        rows = indices.map { jobs[$0] }
    }
}
