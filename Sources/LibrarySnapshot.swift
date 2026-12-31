import Foundation

extension Job {
    var displaySize: Int { state == "Completed" && done > 0 ? done : total }
    var downloadRate: Int { state == "Active" ? speed : 0 }
    var uploadRate: Int { state == "Active" && kind == "Torrent" ? uploadSpeed ?? 0 : 0 }
}

/// Progress updates keep queue membership and date ranks intact.
final class DateRanks {
    fileprivate var projection: Projection?
    private var keys: [(String,Date?)] = []
    private(set) var order: [Int] = []
    private(set) var ranks: [String:Int] = [:]

    func refresh(_ jobs:[Job]) {
        if keys.count == jobs.count && jobs.indices.allSatisfy({
            jobs[$0].id == keys[$0].0 && jobs[$0].addedAt == keys[$0].1
        }) { return }
        projection = nil
        keys = jobs.map { ($0.id, $0.addedAt) }
        order = Array(keys.indices)
        order.sort { (keys[$0].1 ?? .distantPast) < (keys[$1].1 ?? .distantPast) }
        ranks = Dictionary(minimumCapacity:jobs.count)
        for (offset,i) in order.enumerated() { ranks[keys[i].0] = offset + 1 }
    }
}

// Retain only the fields affecting membership and sort, never a second copy
// of the transfer history, its bookmarks, or its torrent snapshots.
fileprivate struct Query: Equatable {
    let filter, lane, search, sort: String
    let reversed: Bool
    var needsName: Bool { sort == "Name" || !search.isEmpty }
    func metric(_ job: Job) -> Int {
        switch sort {
        case "Size": job.displaySize
        case "Completed": job.done
        case "Speed": job.downloadRate
        case "Upload": job.uploadRate
        default: 0
        }
    }
}

fileprivate struct Projection {
    struct Key: Equatable {
        let state, kind, name, folder, lane: String
        let metric: Int
        init(_ job: Job, _ query: Query) {
            state = job.state
            kind = job.kind
            name = query.needsName ? job.name : ""
            folder = query.search.isEmpty ? "" : job.folder
            lane = query.lane == "All queues" ? "" : job.lane
            metric = query.metric(job)
        }
    }
    let query: Query
    let keys: [Key]
    let indices: [Int]
    let ids: [String]
    let totals: [String:Int]
}

struct LibraryRows: RandomAccessCollection {
    let jobs: [Job]
    let offsets: [Int]
    let ids: [String]
    var startIndex: Int { 0 }
    var endIndex: Int { offsets.count }
    subscript(index: Int) -> Job { jobs[offsets[index]] }
}

/// Numbers reflect date added across the entire library. Sidebar totals include rows hidden by search or lane.
struct LibrarySnapshot {
    let rows: LibraryRows
    let counts: [String:Int]
    let numbers: [String:Int]

    init(_ jobs: [Job], filter: String, lane: String, search: String, sort: String, reversed: Bool = false, dates: DateRanks = DateRanks()) {
        dates.refresh(jobs)
        numbers = dates.ranks
        let query = Query(filter:filter,lane:lane,search:search,sort:sort,reversed:reversed)
        if let cached = dates.projection, cached.query == query,
           jobs.indices.allSatisfy({ cached.keys[$0] == Projection.Key(jobs[$0],query) }) {
            counts = cached.totals
            rows = LibraryRows(jobs:jobs,offsets:cached.indices,ids:cached.ids)
            return
        }
        var totals = ["All Downloads": jobs.count]
        var indices = [Int]()
        indices.reserveCapacity(jobs.count)
        // Queue order can change independently of the time a transfer was added.
        // Stable sorting keeps legacy undated jobs and equal timestamps in queue order.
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
        let ids = indices.map { jobs[$0].id }
        dates.projection = Projection(query:query,keys:jobs.map { Projection.Key($0,query) },
                                      indices:indices,ids:ids,totals:totals)
        rows = LibraryRows(jobs:jobs,offsets:indices,ids:ids)
    }
}
