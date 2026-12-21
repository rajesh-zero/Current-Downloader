import SwiftUI

struct TorrentPieceGrid: View {
    let cells: [PieceCell]
    let swarm: Swarm
    let active: Bool
    var compact = false
    @LocalState private var columns = 48
    @LocalState private var hovered: Int?
    private static let pitch: CGFloat = 8

    static func index(at point:CGPoint, columns:Int, count:Int) -> Int? {
        guard point.x >= 0, point.y >= 0, point.x < CGFloat(columns)*pitch else { return nil }
        let index = Int(point.y/pitch)*columns + Int(point.x/pitch)
        return index < count ? index : nil
    }

    private func requests(_ cell:PieceCell) -> Int { active ? cell.downloading ?? 0 : 0 }

    func detail(_ index:Int) -> String {
        let cell = cells[index]
        let start = cells.prefix(index).reduce(0) { $0 + $1.total }
        let end = start + cell.total
        var label = cell.total == 1 ? "Piece \(end.formatted())" : "Pieces \((start+1).formatted())–\(end.formatted())"
        if let length = swarm.pieceLength, let size = swarm.torrentBytes {
            label += " · " + bytes(max(0,min(size,end*length)-start*length))
        }
        label += " · \(100*cell.verified/max(1,cell.total))% verified"
        return label
    }

    var body: some View {
        let summary = PieceCell(verified:cells.reduce(0) { $0 + $1.verified },
                                available:cells.reduce(0) { $0 + $1.available },
                                missing:cells.reduce(0) { $0 + $1.missing },
                                downloading:cells.reduce(0) { $0 + ($1.downloading ?? 0) })
        let selected = hovered.flatMap { cells.indices.contains($0) ? $0 : nil }
        let cell = selected.map { cells[$0] } ?? summary
        let title = selected.map(detail) ?? "\(summary.total.formatted()) pieces"
        let downloading = requests(cell)
        let available = cell.total - cell.verified - cell.missing - downloading
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:10) {
                Text(title).fontWeight(.medium)
                key("Verified",cell.verified,.green)
                key("Downloading",downloading,.yellow)
                key("Available",available,.blue)
                key("Missing",cell.missing,.secondary.opacity(0.35))
            }.font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .accessibilityElement(children:.combine)
            if compact {
                ScrollView { tiles }
                    .frame(height:min(144,CGFloat((cells.count+columns-1)/columns)*Self.pitch))
            } else {
                tiles
            }
        }
        .help("\(title)\nVerified \(cell.verified) · Downloading \(downloading)\nAvailable \(available) · Missing \(cell.missing)")
        .frame(maxWidth:.infinity,alignment:.leading)
        .onGeometryChange(for:Int.self) { proxy in
            max(1,Int(proxy.size.width / Self.pitch))
        } action: { columns = $0; hovered = nil }
    }

    private func key(_ title:String, _ count:Int, _ color:Color) -> some View {
        HStack(spacing:3) {
            Rectangle().fill(color).frame(width:8,height:8)
            Text(title + " " + count.formatted())
        }
    }

    private var tiles: some View {
        let width = columns
        let pitch = Self.pitch
        return PieceCanvas(cells:cells, width:width, pitch:pitch, active:active)
        .equatable()
        .frame(height:CGFloat((cells.count+width-1)/width)*pitch)
        .overlay(alignment:.topLeading) {
            if let index = hovered, cells.indices.contains(index), cells[index].total > 0 {
                Rectangle().stroke(.primary, lineWidth:1.5)
                    .frame(width:pitch-1, height:pitch-1)
                    .offset(x:CGFloat(index % width)*pitch, y:CGFloat(index / width)*pitch)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            PiecePointer { point in
                let index = point.flatMap { Self.index(at:$0,columns:width,count:cells.count) }
                if hovered != index { hovered = index }
            }
        }
        .accessibilityHidden(true)
    }
}

// Pointer movement changes only the outline, leaving the colored paths intact.
private struct PieceCanvas: View, Equatable {
    let cells: [PieceCell]
    let width: Int
    let pitch: CGFloat
    let active: Bool

    var body: some View {
        Canvas { context, _ in
            var paths = [Path(),Path(),Path(),Path()]
            for (index,cell) in cells.enumerated() where cell.total > 0 {
                let x = CGFloat(index % width) * pitch
                let y = CGFloat(index / width) * pitch
                let downloading = active ? cell.downloading ?? 0 : 0
                let available = cell.total - cell.verified - downloading - cell.missing
                var left = x
                for (state,count) in [cell.verified,available,cell.missing,downloading].enumerated() where count > 0 {
                    let span = (pitch-1) * CGFloat(count) / CGFloat(cell.total)
                    paths[state].addRect(CGRect(x:left,y:y,width:span,height:pitch-1))
                    left += span
                }
                // A single request in a large group can be narrower than a pixel.
                if downloading > 0 && CGFloat(downloading)*(pitch-1) < 1.5*CGFloat(cell.total) {
                    paths[3].addRect(CGRect(x:x+pitch-2.5,y:y,width:1.5,height:pitch-1))
                }
            }
            context.fill(paths[2],with:.color(.secondary.opacity(0.35)))
            context.fill(paths[1],with:.color(.blue))
            context.fill(paths[0],with:.color(.green))
            context.fill(paths[3],with:.color(.yellow))
        }
    }
}

// One tracking area for the canvas keeps hover work independent of the cell count.
private struct PiecePointer: NSViewRepresentable {
    let changed: (CGPoint?) -> Void

    final class Surface: NSView {
        var changed: ((CGPoint?) -> Void)?
        override var isFlipped: Bool { true }

        override func mouseEntered(with event:NSEvent) { mouseMoved(with:event) }
        override func mouseMoved(with event:NSEvent) {
            let point = convert(event.locationInWindow,from:nil)
            changed?(bounds.contains(point) ? point : nil)
        }
        override func mouseExited(with event:NSEvent) { changed?(nil) }
    }

    func makeNSView(context:Context) -> Surface {
        let view = Surface()
        view.addTrackingArea(NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeAlways,.mouseEnteredAndExited,.mouseMoved],
                                           owner:view,userInfo:nil))
        return view
    }
    func updateNSView(_ view:Surface, context:Context) { view.changed = changed }
}
