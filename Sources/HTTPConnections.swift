import SwiftUI

extension RangeRequest {
    var number: Int { slot ?? (index + 1) }
    var tint: Color {
        let palette: [Color] = [.blue,.orange,.purple,.teal,.pink,.indigo,.cyan,.brown]
        let i = max(1,number)-1
        return i < palette.count ? palette[i] : Color(hue:Double(i%8)/8+0.04,saturation:0.8,brightness:0.75)
    }
}

struct HTTPConnections: View {
    let job: Job

    private var requests: [RangeRequest] {
        (job.requestsInFlight ?? []).sorted { $0.number < $1.number }
    }

    var body: some View {
        let live = requests
        HStack {
            Text(live.count == 1 ? "1 active request" : "\(live.count) active requests").font(.headline)
            Spacer()
            Text("\(bytes(job.speed))/s total").monospacedDigit()
        }
        if let map = job.segmentMap, job.total > 0 {
            RangeMap(ranges:map,size:job.total,requests:live)
            ForEach(live,id:\.number) { request in
                if map.indices.contains(request.index), map[request.index].count == 3 {
                    let r = map[request.index]
                    row(request,start:r[0],current:r[1],end:r[2])
                }
            }
        } else if let request = live.first {
            row(request,start:0,current:job.done,end:job.total)
        }
        if live.isEmpty {
            Text(job.detail.isEmpty ? "Waiting for HTTP activity…" : job.detail)
                .foregroundStyle(.secondary)
        }
    }

    private func row(_ request:RangeRequest,start:Int,current:Int,end:Int) -> some View {
        let fraction = min(1,max(0,Double(current-start)/Double(max(1,end-start))))
        let rate = request.speed ?? job.speed
        return HStack(spacing:10) {
            Text("\(request.number)").font(.caption.bold()).foregroundStyle(request.tint)
                .frame(width:24,height:24).background(request.tint.opacity(0.14),in:RoundedRectangle(cornerRadius:6))
            VStack(alignment:.leading,spacing:2) {
                Text(request.host).lineLimit(1).truncationMode(.middle).help(request.host)
                Text(end > start ? "\(bytes(start)) – \(bytes(end))" : "Single stream")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if end > start {
                ProgressView(value:fraction).progressViewStyle(.linear).tint(request.tint)
                    .frame(maxWidth:.infinity).animation(.linear(duration:0.32),value:fraction)
                Text("\(Int(fraction*100))%").frame(width:40,alignment:.trailing)
            } else { Text(bytes(current)) }
            Text("\(bytes(rate))/s").fontWeight(.medium).frame(width:90,alignment:.trailing)
        }
        .monospacedDigit()
        .help(end > start ? "Bytes \(start.formatted())–\((end-1).formatted()) · \(bytes(current-start)) of \(bytes(end-start)) saved" : request.host)
    }
}
