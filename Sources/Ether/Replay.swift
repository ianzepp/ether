import SwiftUI

struct Station: Decodable, Identifiable {
    let name, county, reference: String
    let lat, lon: Double
    let outline: [[Double]]?
    var area: Bool { outline != nil }
    var id: String { reference }
    var approximate: Bool { reference == "KG4LGY" || reference == "Spivey" }
    func matches(_ f: Frame) -> Bool {
        let r = f.reading
        if !r.site.isEmpty {
            return !area && !approximate && r.systemName == "North Carolina VIPER" && name == r.site
        }
        if area {
            return f.kind == "Conventional" && !r.frequency.isEmpty && r.systemName == county
                && Self.repeater(r) == nil
        }
        return reference == Self.repeater(r)
    }
    private static func repeater(_ r: Reading) -> String? {
        guard r.systemName == "Buncombe" else { return nil }
        if r.channel.hasPrefix("Spivey Mtn") && ["224.600000", "146.910000"].contains(r.frequency) {
            return "Spivey"
        }
        if r.channel == "Alexander" && r.frequency == "224.980000" { return "KG4LGY" }
        return nil
    }
}

struct Marker {
    let station: Station
    var latest: Frame?
    var lastSignal: Frame?
    var lastReception: Date?
    var opening: Date?
    var energy = 0.0
    var samples = 0
    var active = false
    func intensity(at time: Date) -> Double {
        guard let lastSignal else { return 0 }
        return signal_column(
            dbm: lastSignal.reading.rssi, secondsSinceReception: time.timeIntervalSince(lastSignal.time))
    }
    static func collect(_ stations: [Station], frames: [Frame], at time: Date) -> [Marker] {
        var markers = stations.map { Marker(station: $0) }
        var previous: Frame?
        for frame in frames {
            let age = time.timeIntervalSince(frame.time)
            guard age >= 0, age <= 120 else { continue }
            defer { previous = frame }
            guard let index = stations.firstIndex(where: { $0.matches(frame) }) else { continue }
            markers[index].latest = frame
            markers[index].samples += 1
            if frame.receiving {
                markers[index].lastReception = frame.time
                markers[index].energy += activity_weight(age: age)
                if valid_signal(dbm: frame.reading.rssi) { markers[index].lastSignal = frame }
                let gap = previous.map { frame.time.timeIntervalSince($0.time) } ?? 2
                if begins_reception(
                    priorGate: previous?.reading.gate ?? "", nextGate: frame.reading.gate, gap: gap)
                    || previous.map({ !stations[index].matches($0) }) == true
                {
                    markers[index].opening = frame.time
                }
            }
        }
        if let previous, time.timeIntervalSince(previous.time) < 1.5,
            let index = stations.firstIndex(where: { $0.matches(previous) })
        {
            markers[index].active = true
        }
        return markers
    }
}

final class Playback: ObservableObject {
    @Published private(set) var cursor: Date?
    @Published private(set) var playing = false
    @Published var speed: Double = 1
    @Published var span: Double = 300
    @Published var error = ""
    @Published private(set) var frames: [Frame] = []
    @Published private(set) var bins: [Archive.Bucket] = []
    @Published private(set) var left = Date()
    @Published private(set) var right = Date()
    private var cache: [Frame] = []
    private var lower = Date.distantFuture, upper = Date.distantPast
    private var refreshed = Date.distantPast
    private var lastTick = ProcessInfo.processInfo.systemUptime
    private var storedSpan: Double = 0
    var historical: Bool { cursor != nil }

    func live() {
        cursor = nil
        playing = false
        cache = []
        frames = []
        error = ""
        lower = .distantFuture
        upper = .distantPast
        refreshed = .distantPast
    }
    func seek(_ time: Date, db: Archive?, stop: Bool = true) {
        guard let db, let first = db.first, let last = db.last else { return }
        if stop { playing = false }
        let date = min(last, max(first, time))
        do {
            if date < lower || date > upper {
                let start = date.addingTimeInterval(-10)
                let end = min(last, date.addingTimeInterval(45))
                let data = try db.frames(from: start.addingTimeInterval(-120), through: end)
                cache = data
                lower = start
                upper = end
            }
            frames = cache.filter { $0.time <= date && date.timeIntervalSince($0.time) <= 120 }
            cursor = date
            error = ""
        } catch {
            self.error = error.localizedDescription
            playing = false
        }
    }
    func step(_ direction: Int, db: Archive?, received: Bool = false) {
        guard let db, let t = cursor ?? db.last else { return }
        do {
            if let next = try db.adjacent(t, forward: direction > 0, received: received) {
                seek(next, db: db)
                refresh(db, force: true)
            } else {
                error = received ? "No further unmute starts in this direction." : "End of the archive."
                playing = false
            }
        } catch { self.error = error.localizedDescription }
    }
    func play(_ db: Archive?) {
        if playing {
            playing = false
            return
        }
        guard let db, let last = db.last else { return }
        if (cursor ?? last) >= last { seek(left, db: db) }
        guard cursor != nil else { return }
        lastTick = ProcessInfo.processInfo.systemUptime
        playing = true
    }
    func tick(_ db: Archive?) {
        guard let db, let last = db.last else { return }
        if playing, let cursor {
            let now = ProcessInfo.processInfo.systemUptime
            let time = cursor.addingTimeInterval((now - lastTick) * speed)
            lastTick = now
            if time >= last { live() } else { seek(time, db: db, stop: false) }
        }
        refresh(db)
    }
    func refresh(_ db: Archive?, force: Bool = false) {
        guard let db, let first = db.first, let last = db.last else { return }
        let moved = cursor.map { $0 < left || $0 > right } ?? false
        guard force || moved || storedSpan != span || (!historical && Date().timeIntervalSince(refreshed) > 2)
        else { return }
        let end: Date
        if cursor != nil, !moved, storedSpan == span {
            end = min(last, right)
        } else if let cursor {
            end = min(last, max(first.addingTimeInterval(span), cursor.addingTimeInterval(span * 0.7)))
        } else {
            end = last
        }
        let start = max(first, end.addingTimeInterval(-span))
        do {
            bins = try db.bins(from: start, through: end, count: 240)
            left = start
            right = end
            storedSpan = span
            refreshed = Date()
        } catch { self.error = error.localizedDescription }
    }
    func page(_ direction: Double, db: Archive?) {
        guard let db, let first = db.first, let last = db.last else { return }
        let end = min(last, max(first.addingTimeInterval(span), right.addingTimeInterval(span * direction)))
        right = end
        left = max(first, end.addingTimeInterval(-span))
        seek(left, db: db)
        refresh(db, force: true)
    }
}

struct Scrubber: View {
    @ObservedObject var p: Playback
    @ObservedObject var m: Monitor
    @State private var selecting = false
    @State private var chosen = Date()
    private let format: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d  HH:mm:ss"
        return f
    }()
    var db: Archive? { m.archive }
    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 13) {
                tool("backward.end.fill", "Previous unmute start") { p.step(-1, db: db, received: true) }
                tool("backward.frame.fill", "Previous sample") { p.step(-1, db: db) }
                Button {
                    p.play(db)
                } label: {
                    Image(systemName: p.playing ? "pause.fill" : "play.fill").foregroundStyle(base).font(
                        .system(size: 13, weight: .bold)
                    )
                    .frame(width: 32, height: 32).background(sea, in: Circle())
                }.buttonStyle(.plain).help(p.playing ? "Pause playback" : "Play recorded telemetry")
                    .accessibilityLabel(p.playing ? "Pause playback" : "Play telemetry")
                tool("forward.frame.fill", "Next sample") { p.step(1, db: db) }
                tool("forward.end.fill", "Next unmute start") { p.step(1, db: db, received: true) }
                Picker("Speed", selection: $p.speed) {
                    ForEach([1.0, 5, 10, 30, 60], id: \.self) { v in Text("\(Int(v))×").tag(v) }
                }.labelsHidden().frame(width: 69).controlSize(.small)
                ruleColor.frame(width: 1, height: 18)
                Button {
                    chosen = p.cursor ?? db?.last ?? Date()
                    selecting = true
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "calendar")
                        Text(format.string(from: p.cursor ?? db?.last ?? m.now)).font(mono(12, .medium))
                    }.foregroundStyle(p.historical ? gold : bright)
                }.buttonStyle(.plain).help("Go to date and time")
                    .popover(isPresented: $selecting) {
                        if let start = db?.first, let end = db?.last {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Go to archived time").font(.headline)
                                DatePicker(
                                    "Time", selection: $chosen, in: start...end,
                                    displayedComponents: [.date, .hourAndMinute]
                                ).labelsHidden()
                                HStack {
                                    Button("First reading") {
                                        p.seek(start, db: db)
                                        p.refresh(db, force: true)
                                        selecting = false
                                    }
                                    Spacer()
                                    Button("Go") {
                                        p.seek(chosen, db: db)
                                        p.refresh(db, force: true)
                                        selecting = false
                                    }.keyboardShortcut(.defaultAction)
                                }
                            }.padding(16)
                        }
                    }
                Spacer(minLength: 2)
                if let cursor = p.cursor, let last = db?.last {
                    Text("\(max(0,Int(last.timeIntervalSince(cursor))))s behind").font(mono(11)).foregroundStyle(
                        dim)
                }
                Picker("Timeline range", selection: $p.span) {
                    Text("5 min").tag(300.0)
                    Text("15 min").tag(900.0)
                    Text("1 hr").tag(3600.0)
                    Text("6 hr").tag(21600.0)
                }.labelsHidden().frame(width: 87).controlSize(.small)
                Button {
                    p.live()
                    p.error = ""
                    p.refresh(db, force: true)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: p.historical ? "forward.fill" : "circle.fill").font(.system(size: 9))
                        Text(p.historical ? "Go live" : (m.phase == .live ? "Live" : "Latest")).fontWeight(
                            .semibold)
                    }.foregroundStyle(sea).frame(width: 83, height: 29).background(
                        sea.opacity(0.11), in: Capsule())
                }.buttonStyle(.plain)
            }
            HStack(spacing: 10) {
                tool("chevron.left", "Earlier window") { p.page(-1, db: db) }.disabled(
                    p.left <= (db?.first ?? p.left))
                GeometryReader { geo in
                    let duration = max(0.01, p.right.timeIntervalSince(p.left))
                    let w = geo.size.width
                    let ratio = p.cursor.map { min(1, max(0, $0.timeIntervalSince(p.left) / duration)) } ?? 1
                    ZStack(alignment: .topLeading) {
                        Canvas { ctx, size in
                            guard !p.bins.isEmpty else { return }
                            let step = size.width / CGFloat(p.bins.count)
                            let h = size.height - 19
                            for (i, b) in p.bins.enumerated() where b.count > 0 {
                                let value = min(1, max(0.08, Double(b.peak + 130) / 70))
                                let height = max(3, h * value)
                                let bar = CGRect(
                                    x: CGFloat(i) * step, y: h - height + 2, width: max(1, step - 1),
                                    height: height)
                                let color: Color = b.received > 0 ? gold : sky
                                ctx.fill(
                                    Path(roundedRect: bar, cornerRadius: 0.8),
                                    with: .color(color.opacity(bar.minX > w * ratio ? 0.32 : 0.83)))
                            }
                            for i in 0...6 {
                                let x = CGFloat(i) * size.width / 6
                                let t = p.left.addingTimeInterval(duration * Double(i) / 6)
                                ctx.draw(
                                    Text(clock(t)).font(mono(10)).foregroundColor(dim),
                                    at: CGPoint(x: x, y: size.height - 5),
                                    anchor: i == 0 ? .leading : (i == 6 ? .trailing : .center))
                            }
                        }
                        Rectangle().fill(sea).frame(width: 2, height: geo.size.height - 15).offset(
                            x: w * ratio - 1)
                        Circle().fill(sea).frame(width: 9, height: 9).offset(x: w * ratio - 4.5, y: -1)
                    }.contentShape(Rectangle()).gesture(
                        DragGesture(minimumDistance: 0).onChanged { value in
                            p.seek(
                                p.left.addingTimeInterval(duration * max(0, min(1, value.location.x / w))), db: db)
                        }
                    ).help(
                        "Drag to inspect telemetry. Blue marks scan samples, amber marks unmuted samples. Bar height is peak RSSI."
                    )
                }
                tool("chevron.right", "Later window") { p.page(1, db: db) }.disabled(
                    !p.historical || p.right >= (db?.last ?? p.right))
            }.frame(height: 55)
            if !p.error.isEmpty {
                HStack {
                    Text(p.error).foregroundStyle(gold)
                    Button("Dismiss") { p.error = "" }
                }.font(.caption)
            }
        }.padding(.horizontal, 23).padding(.vertical, 12).background(surface)
            .disabled(db?.first == nil)
    }
    func tool(_ icon: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 18, height: 24).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}
