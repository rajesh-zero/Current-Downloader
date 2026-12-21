import SwiftUI

enum TransferColumn: String, CaseIterable, Codable, Identifiable {
    case number = "#", name = "Name", size = "Size", completed = "Completed"
    case download = "Download", upload = "Upload", status = "Status", actions = "Actions"
    var id: String { rawValue }
    var sortKey: String { self == .number ? "Newest" : self == .download ? "Speed" : rawValue }
    var ascendingFirst: Bool { self == .name || self == .status }
    var minimum: CGFloat {
        switch self {
        case .number: 26
        case .name: 100
        case .actions: 69
        case .status: 70
        default: 62
        }
    }
}

struct ColumnSettings: Codable, Equatable {
    var hidden = Set<TransferColumn>()
    var widths: [String:CGFloat] = [:]

    mutating func show(_ column: TransferColumn, _ visible: Bool) {
        if visible { hidden.remove(column) }
        else if hidden.count < TransferColumn.allCases.count - 1 { hidden.insert(column) }
    }
}

struct TransferTableLayout {
    let width: CGFloat
    let groups: [[TransferColumn]]
    let widths: [CGFloat]
    let contentWidth: CGFloat
    let spacing: CGFloat
    var icon: Bool { width >= 540 && groups.firstIndex(of:[.name]).map { widths[$0] >= 138 } == true }
    var headerHeight: CGFloat { groups.contains { $0.count > 1 } ? 46 : 34 }

    init(width: CGFloat, settings: ColumnSettings = ColumnSettings()) {
        self.width = width
        let gap = min(20, max(10, (width - 600) / 24))
        spacing = gap
        let columns: [[TransferColumn]] = width < 700
            ? [[.number],[.name],[.size,.completed],[.download,.upload],[.status],[.actions]]
            : TransferColumn.allCases.map { [$0] }
        let visible = columns.map { $0.filter { !settings.hidden.contains($0) } }.filter { !$0.isEmpty }
        groups = visible
        var sizes = visible.map { group -> CGFloat in
            let fallback: CGFloat = switch group[0] {
            case .number: 32
            case .actions: 69
            default: min(90, max(72, width / 11))
            }
            let requested = group.compactMap { settings.widths[$0.id] }.max() ?? fallback
            return min(1600, max(requested, group.map(\.minimum).max()!))
        }
        let padding = 46 + gap * CGFloat(max(0, visible.count - 1))
        if let name = visible.firstIndex(of:[.name]), settings.widths[TransferColumn.name.id] == nil {
            sizes[name] = max(100, width - padding - (sizes.reduce(0,+) - sizes[name]))
        }
        widths = sizes
        contentWidth = max(width, padding + sizes.reduce(0,+))
    }

    func resized(_ settings: ColumnSettings, index: Int, delta: CGFloat) -> ColumnSettings {
        var result = settings
        // Keep earlier dividers stationary when resizing a column to the right of Name.
        if let name = groups.firstIndex(of:[.name]), index > name { result.widths[TransferColumn.name.id] = widths[name] }
        let group = groups[index]
        let value = min(1600, max(group.map(\.minimum).max()!, widths[index] + delta))
        for column in group { result.widths[column.id] = value }
        return result
    }
}

struct TransferTableContainer<Rows: View>: View {
    let width: CGFloat
    let enabled: Bool
    @Binding var sort: String
    @Binding var reversed: Bool
    @ViewBuilder let rows: (TransferTableLayout?) -> Rows
    @AppStorage("transferColumns") private var saved = Data()
    @GestureState private var drag: ColumnSettings?

    var body: some View {
        if enabled {
            let settings = (try? JSONDecoder().decode(ColumnSettings.self, from:saved)) ?? ColumnSettings()
            let original = TransferTableLayout(width:width, settings:settings)
            let layout = drag.map { TransferTableLayout(width:width, settings:$0) } ?? original
            ScrollView(.horizontal) {
                VStack(spacing:0) {
                    TransferTableHeader(layout:layout, sort:$sort, reversed:$reversed,
                                        settings:settings, original:original, drag:$drag) { updated in
                        if let data = try? JSONEncoder().encode(updated) { saved = data }
                    }
                    rows(layout)
                }.frame(width:layout.contentWidth)
            }
        } else { rows(nil) }
    }
}

private struct TransferTableHeader: View {
    let layout: TransferTableLayout
    @Binding var sort: String
    @Binding var reversed: Bool
    let settings: ColumnSettings
    let original: TransferTableLayout
    let drag: GestureState<ColumnSettings?>
    let save: (ColumnSettings) -> Void

    var body: some View {
        HStack(spacing:layout.spacing) {
            ForEach(layout.groups.indices, id:\.self) { index in
                VStack(spacing:0) {
                    ForEach(layout.groups[index]) { column in
                        title(column)
                    }
                }
                .frame(width:layout.widths[index],height:layout.headerHeight)
                .overlay(alignment:.trailing) { divider(index) }
            }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .font(.system(size:11,weight:.semibold))
        .foregroundStyle(.secondary)
        .padding(.leading,22).padding(.trailing,24)
        .background(Color.primary.opacity(0.035))
        .overlay(alignment:.bottom) { Divider() }
        .contentShape(Rectangle())
        .contextMenu {
            ForEach(TransferColumn.allCases) { column in
                Toggle(column.rawValue, isOn: Binding(get: { !settings.hidden.contains(column) }, set: { visible in
                    var updated = settings
                    updated.show(column,visible)
                    save(updated)
                })).disabled(settings.hidden.count == TransferColumn.allCases.count - 1 && !settings.hidden.contains(column))
            }
            Divider()
            Button("Reset Columns") { save(ColumnSettings()) }
        }
    }

    @ViewBuilder private func title(_ column: TransferColumn) -> some View {
        if column == .actions {
            Text("Actions")
        } else {
            let selected = sort == column.sortKey || (column == .number && sort == "Oldest")
            let ascending = column == .number ? sort == "Oldest" : column.ascendingFirst != reversed
            Button {
                if column == .number {
                    reversed = false
                    sort = sort == "Newest" ? "Oldest" : "Newest"
                } else {
                    reversed = selected ? !reversed : false
                    sort = column.sortKey
                }
            } label: {
                HStack(spacing:3) {
                    Text(column.rawValue).lineLimit(1).minimumScaleFactor(0.75)
                    if selected {
                        Image(systemName:ascending ? "chevron.up" : "chevron.down").font(.system(size:9,weight:.bold))
                    }
                }
                .foregroundStyle(selected ? Color.accentColor : .secondary)
                .padding(.leading,column == .name && layout.icon ? 44 : 0)
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:column == .name ? .leading : column == .status ? .center : .trailing)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(column == .number ? "Date added" : column.rawValue)
                .accessibilityValue(selected ? (ascending ? "Ascending" : "Descending") : "Unsorted")
                .help(column == .number ? "Sort by date added" : "Sort by " + column.rawValue)
        }
    }

    private func divider(_ index: Int) -> some View {
        Rectangle().fill(Color.secondary.opacity(0.32)).frame(width:1,height:layout.headerHeight - 14)
            .frame(width:10,height:layout.headerHeight)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global)
                .updating(drag) { value, state, _ in
                    state = original.resized(settings,index:index,delta:value.translation.width)
                }
                .onEnded { value in
                    save(original.resized(settings,index:index,delta:value.translation.width))
                })
            .offset(x:5 + layout.spacing/2)
            .help("Drag to resize")
    }
}

struct TransferMetric: View {
    let column: TransferColumn
    let job: Job

    private var value: String {
        switch column {
        case .size: job.displaySize > 0 ? bytes(job.displaySize) : "—"
        case .completed: bytes(job.done)
        case .download: job.state == "Active" ? bytes(job.speed) + "/s" : "—"
        case .upload: job.state == "Active" && job.kind == "Torrent" ? bytes(job.uploadSpeed ?? 0) + "/s" : "—"
        default: "—"
        }
    }

    var body: some View {
        if column == .status {
            VStack(spacing:3) {
                Text(job.state).fontWeight(.medium)
                    .foregroundStyle(job.state == "Failed" ? Color.red : job.state == "Completed" ? .green : job.state == "Active" ? .accentColor : .secondary)
                if let eta = job.remaining { Text(eta + " left").font(.caption).foregroundStyle(.secondary) }
            }.lineLimit(1).minimumScaleFactor(0.85).help(job.torrentStatus ?? job.detail)
        } else {
            Text(value).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth:.infinity,alignment:.trailing)
                .accessibilityLabel("\(column.rawValue), \(value)")
        }
    }
}
