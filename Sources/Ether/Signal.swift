import SwiftUI

struct Tuner: View {
    let history: History
    @Binding var period: Int
    var body: some View {
        let frame = history.current
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Eyebrow("Tuned frequency")
                Spacer()
                if let frame {
                    HStack(spacing: 7) {
                        Image(systemName: frame.receiving ? "waveform" : "speaker.slash.fill")
                        Text(frame.gateLabel)
                    }.font(.system(size: 12, weight: .medium))
                        .foregroundStyle(frame.receiving ? gold : dim)
                }
            }
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                Text(display(frame?.reading.frequency)).font(mono(49, .medium)).tracking(-2).lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .foregroundStyle(sea).shadow(color: sea.opacity(0.14), radius: 10)
                Text("MHz").font(mono(19, .medium)).foregroundStyle(sea.opacity(0.82))
                Spacer()
                HStack(alignment: .lastTextBaseline, spacing: 5) {
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(0..<4, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 1.5).fill(
                                i < (frame?.bars ?? 0) ? sea : Color(rgb: 0x36444F)
                            )
                            .frame(width: 4, height: CGFloat(6 + i * 4))
                        }
                    }.padding(.trailing, 4).help("Scanner signal bars")
                    Text(dbm(frame?.reading.rssi ?? -999)).font(mono(23, .medium))
                    Text("dBm").font(mono(12)).foregroundStyle(dim)
                }.fixedSize()
            }.padding(.top, 3).padding(.bottom, 14)
            ruleColor.frame(height: 1)
            HStack(spacing: 14) {
                Text("Signal history").font(.system(size: 13, weight: .semibold))
                if let latest = history.trace.last {
                    let peak =
                        history.trace.lazy.filter { latest.time.timeIntervalSince($0.time) <= Double(period) }
                        .map { $0.reading.rssi }.filter { valid_signal(dbm: $0) }.max() ?? -999
                    Text("Peak  \(dbm(peak)) dBm").font(mono(11)).foregroundStyle(dim)
                }
                Spacer()
                HStack(spacing: 1) {
                    ForEach([30, 60, 120], id: \.self) { value in
                        Button {
                            period = value
                        } label: {
                            Text(value == 30 ? "30s" : "\(value/60)m").font(mono(11, .medium)).frame(
                                width: 38, height: 22
                            )
                            .foregroundStyle(period == value ? bright : dim)
                            .background(
                                period == value ? Color(rgb: 0x303C4B) : .clear,
                                in: RoundedRectangle(cornerRadius: 5)
                            )
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(2).background(base, in: RoundedRectangle(cornerRadius: 7))
            }.padding(.vertical, 10)
            Trace(frames: history.trace, period: Double(period), active: frame != nil)
        }.padding(.horizontal, 22).padding(.vertical, 18).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                LinearGradient(colors: [sea.opacity(0.04), .clear], startPoint: .topLeading, endPoint: .center))
    }
}

struct Trace: View {
    let frames: [Frame]
    let period: Double
    let active: Bool
    @State private var cursor: CGFloat?
    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 42)
            let height = max(1, geo.size.height - 25)
            let end = frames.last?.time ?? Date()
            let visible = frames.filter { end.timeIntervalSince($0.time) <= period }
            let levels = visible.map { $0.reading.rssi }.filter { valid_signal(dbm: $0) }
            let bottom = min(-130, Double(levels.min() ?? -130) - 5)
            let top = max(-55, Double(levels.max() ?? -60) + 5)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    for i in 0...3 {
                        let y = height * CGFloat(i) / 3 + 5
                        let label = Int((top - Double(i) * (top - bottom) / 3).rounded())
                        ctx.draw(
                            Text("\(label)").font(mono(10)).foregroundColor(dim), at: CGPoint(x: 30, y: y),
                            anchor: .trailing)
                        var line = Path()
                        line.move(to: CGPoint(x: 41, y: y))
                        line.addLine(to: CGPoint(x: size.width, y: y))
                        ctx.stroke(line, with: .color(ruleColor), lineWidth: 1)
                    }
                    for i in 0...6 {
                        let x = 41 + width * CGFloat(i) / 6
                        var line = Path()
                        line.move(to: CGPoint(x: x, y: 5))
                        line.addLine(to: CGPoint(x: x, y: height + 5))
                        ctx.stroke(
                            line, with: .color(ruleColor.opacity(0.76)),
                            style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        let caption = i == 6 ? (active ? "Now" : "Last") : "−\(Int(period)*(6-i)/6)s"
                        ctx.draw(
                            Text(caption).font(mono(10)).foregroundColor(dim),
                            at: CGPoint(x: x, y: size.height - 5),
                            anchor: i == 6 ? .trailing : (i == 0 ? .leading : .center))
                    }
                    let ink = active ? sea : dim
                    let gradient = Gradient(colors: [ink.opacity(0.32), ink.opacity(0.015)])
                    var prev: CGPoint?
                    var lastTime: Date?
                    for sample in visible {
                        let value = sample.reading.rssi
                        guard valid_signal(dbm: value) else {
                            prev = nil
                            continue
                        }
                        let x = 41 + width * (1 - end.timeIntervalSince(sample.time) / period)
                        let y = 5 + height * (top - Double(value)) / (top - bottom)
                        let point = CGPoint(x: x, y: y)
                        if let p = prev, let lastTime, sample.time.timeIntervalSince(lastTime) <= 1.5 {
                            var segment = Path()
                            segment.move(to: p)
                            segment.addLine(to: point)
                            var area = segment
                            area.addLine(to: CGPoint(x: x, y: height + 5))
                            area.addLine(to: CGPoint(x: p.x, y: height + 5))
                            area.closeSubpath()
                            ctx.fill(
                                area,
                                with: .linearGradient(
                                    gradient, startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: height)))
                            ctx.stroke(
                                segment, with: .color(ink), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        }
                        let radius: CGFloat = sample.receiving ? 2.6 : 1.0
                        ctx.fill(
                            Path(
                                ellipseIn: CGRect(
                                    x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)),
                            with: .color(sample.receiving ? gold : ink))
                        prev = point
                        lastTime = sample.time
                    }
                    if let p = prev, active {
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)),
                            with: .color(ink.opacity(0.25)))
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(ink)
                        )
                    }
                }
                if levels.isEmpty {
                    Text("Waiting for signal readings").foregroundStyle(dim).frame(
                        maxWidth: .infinity, maxHeight: .infinity)
                }
                if let cursor, cursor >= 41 {
                    let when = end.addingTimeInterval(-period * (1 - (cursor - 41) / width))
                    if let nearest = visible.min(by: {
                        abs($0.time.timeIntervalSince(when)) < abs($1.time.timeIntervalSince(when))
                    }),
                        abs(nearest.time.timeIntervalSince(when)) < 0.8
                    {
                        Rectangle().fill(dim.opacity(0.55)).frame(width: 1, height: height).offset(x: cursor, y: 5)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(clock(nearest.time) + "  ·  " + dbm(nearest.reading.rssi) + " dBm")
                                .foregroundStyle(sea)
                            Text(display(nearest.reading.frequency) + " MHz")
                            Text(display(nearest.siteLabel)).foregroundStyle(dim).lineLimit(1)
                        }.font(mono(11)).padding(9).frame(width: 175, alignment: .leading)
                            .background(base, in: RoundedRectangle(cornerRadius: 8)).overlay(
                                RoundedRectangle(cornerRadius: 8).stroke(ruleColor)
                            )
                            .offset(x: cursor > geo.size.width - 188 ? cursor - 184 : cursor + 9, y: 3)
                            .allowsHitTesting(false)
                    }
                }
            }.contentShape(Rectangle()).onContinuousHover { state in
                if case .active(let p) = state { cursor = p.x } else { cursor = nil }
            }
        }
    }
}
