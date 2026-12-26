import SwiftUI

struct TransferTotals {
    var count = 0, complete = 0, failed = 0, received = 0, sent = 0
    init(_ jobs: [Job]) {
        for job in jobs {
            count += 1
            if job.state == "Completed" { complete += 1 }
            if job.state == "Failed" { failed += 1 }
            received += max(0,job.done)
            sent += max(0,job.uploaded ?? 0)
        }
    }
}

struct TransferStatistics: View {
    @ObservedObject var store: QueueStore
    @ObservedObject var history: SpeedHistory
    var body: some View {
        let totals = TransferTotals(store.jobs)
        VStack(alignment:.leading, spacing:10) {
            Text("\(totals.count) items  ·  \(totals.complete) completed  ·  \(totals.failed) failed")
            Grid(alignment:.leading, horizontalSpacing:18) {
                GridRow { Text("Source"); Text("Received"); Text("Uploaded") }.foregroundStyle(.secondary)
                ForEach(types, id:\.self) { kind in
                    let row = TransferTotals(store.jobs.filter { $0.kind == kind })
                    GridRow { Text(kind); Text(bytes(row.received)); Text(bytes(row.sent)) }
                }
                GridRow { Text("Total"); Text(bytes(totals.received)); Text(bytes(totals.sent)) }.bold()
            }.monospacedDigit()
            Text("Download  "+bytes(history.rates.last ?? 0)+"/s")
            ActivityGraph(samples:history.rates)
            Text("Upload  "+bytes(history.uploadRates.last ?? 0)+"/s")
            ActivityGraph(samples:history.uploadRates)
            Text("Last minute of activity. Totals use retained items and their latest reported counters.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
