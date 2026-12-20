import SwiftUI

struct MapDetails: View {
    @ObservedObject var playback: Playback
    @ObservedObject var monitor: Monitor
    let chosen: Marker?
    let tuned: Marker?
    let current: Frame?
    let frames: [Frame]
    let time: Date
    @Binding var selection: String?
    var visible: [Frame] {
        if let chosen { return frames.filter { chosen.station.matches($0) } }
        return frames
    }
    var events: [Frame] {
        var result = [Frame]()
        var last: Frame?
        for f in visible.reversed() {
            // Collapse repeated observations to ten-second checkpoints.
            defer { last = f }
            if let last,
                same_event(previous: f.reading, current: last.reading, gap: last.time.timeIntervalSince(f.time)),
                let end = result.last, end.time.timeIntervalSince(f.time) < 10
            {
                continue
            }
            result.append(f)
        }
        return result
    }
    var body: some View {
        let focus = chosen ?? tuned
        let frame = chosen != nil ? chosen?.latest : current
        let r = frame?.reading
        let ink = frame?.receiving == true ? gold : sea
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Eyebrow(
                        chosen == nil ? (playback.historical ? "Historical reading" : "Receiver") : "Pinned site")
                    Spacer()
                    if chosen != nil {
                        Button {
                            selection = nil
                        } label: {
                            Label("Follow", systemImage: "xmark").font(.system(size: 11)).foregroundStyle(sea)
                        }
                        .buttonStyle(.plain).help("Follow the receiver")
                    } else if let frame {
                        HStack(spacing: 6) {
                            Pilot(color: ink)
                            Text(
                                frame.receiving ? "Unmuted" : (frame.reading.gate == "Mute" ? "Muted" : "Unknown"))
                        }
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(ink)
                    }
                }
                Text(
                    focus?.station.name ?? frame.map {
                        display(
                            $0.reading.site.isEmpty
                                ? ($0.reading.channel.isEmpty ? $0.reading.mode : $0.reading.channel)
                                : $0.reading.site)
                    } ?? "No reading"
                )
                .font(.system(size: 22, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.65)
                if let s = focus?.station {
                    Text(
                        s.area
                            ? "County coverage  ·  No site reported"
                            : s.county + " County  ·  " + (s.approximate ? "Approx. location" : "Site reference")
                    ).foregroundStyle(dim)
                        .font(.system(size: 11)).help(
                            String(format: "%.5f°, %.5f°  ·  %@", s.lat, s.lon, s.reference))
                } else {
                    Text(frame == nil ? "No sample at this time" : "Location unavailable").foregroundStyle(dim)
                        .font(.system(size: 11))
                }
                HStack(alignment: .lastTextBaseline, spacing: 5) {
                    Text(display(r?.frequency)).font(mono(24, .medium)).tracking(-0.9).foregroundStyle(ink)
                    Text("MHz").font(mono(12)).foregroundStyle(dim)
                }.padding(.top, 3)
                field("Signal", r.flatMap { valid_signal(dbm: $0.rssi) ? dbm($0.rssi) + " dBm" : nil } ?? "—")
                field(
                    "System", r?.systemName ?? (focus?.station.approximate == false ? "North Carolina VIPER" : "—")
                )
                field("Channel", display(r?.channel))
                if r?.talkgroup.isEmpty == false { field("Talkgroup", display(r?.talkgroup)) }
                if let frame {
                    field("Mode", frame.reading.mode + (frame.channelHold == "On" ? "  ·  Hold" : ""))
                    if !frame.reading.frequency.isEmpty {
                        HStack {
                            Text("State duration").foregroundStyle(dim)
                            Spacer()
                            Text(frame.elapsed).font(mono(12, .medium)).foregroundStyle(
                                frame.dwell >= 30 ? gold : bright)
                        }.font(.system(size: 12)).help("Time observed in the same channel, mode and mute state")
                        SpeechNote(
                            sound: monitor.sound, frame: frame, historical: playback.historical,
                            archive: monitor.archive)
                    }
                }
                field("Observed", frame.map { clock($0.time) } ?? "—")
                if focus?.station.area == true {
                    Text("Dashed boundary shows the database area. The bar summarizes the county.").font(
                        .system(size: 11)
                    ).foregroundStyle(dim).fixedSize(horizontal: false, vertical: true)
                }
                if let station = focus?.station, station.approximate {
                    Text(
                        station.reference == "Spivey"
                            ? "Summit reference. Actual transmitter position is unverified."
                            : "Community location for KG4LGY. Actual transmitter position is unverified."
                    ).font(.system(size: 11)).foregroundStyle(dim).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(18)
            ruleColor.frame(height: 1)
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Eyebrow("Signal")
                    Spacer()
                    Text("Past 2 min").foregroundStyle(dim).font(.system(size: 11))
                }
                MiniSignal(frames: visible, time: time).frame(height: 54)
            }.padding(.horizontal, 18).padding(.vertical, 14)
            ruleColor.frame(height: 1)
            HStack {
                Eyebrow("Observations")
                Spacer()
                Text("Jump to time").font(.system(size: 11)).foregroundStyle(dim)
            }.padding(.horizontal, 18).padding(.vertical, 12)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if visible.isEmpty {
                        Text("No readings in the past two minutes.").foregroundStyle(dim).font(.caption).padding(
                            12)
                    }
                    ForEach(events.prefix(60), id: \.time) { f in
                        Button {
                            playback.seek(f.time, db: monitor.archive)
                            playback.refresh(monitor.archive, force: true)
                        } label: {
                            HStack(spacing: 9) {
                                Pilot(color: f.receiving ? gold : sky)
                                Text(clock(f.time)).font(mono(11)).foregroundStyle(dim)
                                Text(f.reading.frequency).font(mono(11.5, .medium))
                                Spacer()
                                Text(dbm(f.reading.rssi)).font(mono(11)).foregroundStyle(dim)
                            }.frame(height: 32).padding(.horizontal, 18).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(f.siteLabel + "  " + f.detail + "  ·  " + f.gateLabel)
                    }
                }
            }
        }
    }
    func field(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(dim)
            Spacer()
            Text(value).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(value)
        }
        .font(.system(size: 12))
    }
}

struct MiniSignal: View {
    let frames: [Frame]
    let time: Date
    var body: some View {
        Canvas { ctx, size in
            for line in [0.0, 0.5, 1.0] {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: line * size.height))
                path.addLine(to: CGPoint(x: size.width, y: line * size.height))
                ctx.stroke(path, with: .color(ruleColor), lineWidth: 1)
            }
            var prev: CGPoint?
            var previous = Date.distantPast
            for frame in frames {
                let db = frame.reading.rssi
                guard valid_signal(dbm: db) else {
                    prev = nil
                    continue
                }
                let x = size.width * (1 - time.timeIntervalSince(frame.time) / 120)
                let y = size.height * min(1, max(0, (-Double(db) - 55) / 75))
                let p = CGPoint(x: x, y: y)
                let color = frame.receiving ? gold : sea
                if let prev, frame.time.timeIntervalSince(previous) < 1.5 {
                    var path = Path()
                    path.move(to: prev)
                    path.addLine(to: p)
                    ctx.stroke(path, with: .color(color), lineWidth: 1.5)
                }
                ctx.fill(
                    Path(ellipseIn: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)), with: .color(color))
                prev = p
                previous = frame.time
            }
        }.clipped()
    }
}
