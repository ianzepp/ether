import Combine
import SwiftUI

struct Atlas: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var playback: Playback
    @State private var camera = MapCamera()
    @State private var terrain: Relief?
    @State private var loadingError = ""
    @State private var selected: String?
    @State private var showNames = true
    @State private var inspector = true
    private let timer = Timer.publish(every: 0.08, on: .main, in: .common).autoconnect()
    var body: some View {
        VStack(spacing: 0) {
            if !monitor.archiveError.isEmpty {
                HStack {
                    Text("Recording unavailable  ·  " + monitor.archiveError).foregroundStyle(gold)
                    Button("Retry") { monitor.openArchive() }
                }.padding(9)
            }
            if let scene = terrain {
                let time = playback.cursor ?? max(monitor.now, monitor.history.trace.last?.time ?? monitor.now)
                let frames = playback.historical ? playback.frames : monitor.recentFrames(at: time)
                let current = frames.last.flatMap { f in
                    time.timeIntervalSince(f.time) > 1.5 || (!playback.historical && monitor.phase != .live)
                        ? nil : f
                }
                let markers = Marker.collect(scene.sites + scene.counties, frames: frames, at: time).filter {
                    !$0.station.area || $0.latest != nil || $0.station.id == selected
                }
                let follow = markers.first { $0.active }
                let focus = selected.flatMap { id in markers.first { $0.station.id == id } }
                HStack(spacing: 0) {
                    GeometryReader { geometry in
                        ZStack {
                            TerrainView(scene: scene, camera: $camera)
                            MapAnnotations(
                                scene: scene, camera: camera, markers: markers, time: time,
                                selection: $selected, names: showNames,
                                moving: !playback.historical && monitor.phase == .live)
                            controls(size: geometry.size)
                        }.clipped()
                    }
                    if inspector {
                        ruleColor.frame(width: 1)
                        MapDetails(
                            playback: playback, monitor: monitor, chosen: focus, tuned: follow, current: current,
                            frames: frames, time: time, selection: $selected
                        )
                        .frame(width: 286).background(surface)
                    }
                }
            } else if !loadingError.isEmpty {
                ContentUnavailableView(
                    "Terrain unavailable", systemImage: "mountain.2", description: Text(loadingError)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("Preparing relief…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ruleColor.frame(height: 1)
            Scrubber(p: playback, m: monitor)
        }
        .onAppear {
            if terrain == nil {
                do { terrain = try Relief() } catch { loadingError = error.localizedDescription }
            }
            playback.refresh(monitor.archive, force: true)
        }
        .onDisappear { if playback.playing { playback.play(monitor.archive) } }
        .onReceive(timer) { _ in playback.tick(monitor.archive) }
    }

    func controls(size: CGSize) -> some View {
        VStack {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Western North Carolina").font(.system(size: 16, weight: .semibold))
                    Text(
                        playback.historical
                            ? (playback.playing ? "REPLAY   /   \(Int(playback.speed))×" : "HISTORY   /   PAUSED")
                            : "BLUE RIDGE   /   4× RELIEF"
                    )
                    .font(mono(10, .medium)).tracking(1.3).foregroundStyle(playback.historical ? gold : dim)
                }.padding(12).plate()
                Spacer()
                HStack(spacing: 3) {
                    Menu {
                        Toggle("Roads", isOn: $camera.roads)
                        Toggle("Elevation contours", isOn: $camera.contours)
                        Toggle("Site and town labels", isOn: $showNames)
                    } label: {
                        Image(systemName: "square.3.layers.3d").frame(width: 26, height: 26)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Map layers")
                    tool("sidebar.right", "Toggle map inspector") { inspector.toggle() }
                }.padding(4).plate()
            }
            Spacer()
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    let distance: Float = camera.zoom > 4 ? 2 : (camera.zoom > 1.7 ? 5 : 10)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(Int(distance)) km").font(mono(10, .medium))
                        Rectangle().frame(width: CGFloat(camera.scale(size) * distance), height: 2)
                    }.shadow(color: .black, radius: 2)
                    HStack(spacing: 12) {
                        legend(sky, "Catalog")
                        legend(sea, "Scan")
                        legend(gold, "Unmuted")
                    }.padding(.horizontal, 10).padding(.vertical, 7).plate()
                }.allowsHitTesting(false)
                Spacer()
                VStack(spacing: 2) {
                    Button {
                        camera.yaw = 0
                        camera.elevation = .pi / 2
                    } label: {
                        VStack(spacing: 1) {
                            Text("N").font(mono(10, .bold))
                            Image(systemName: "location.north.fill").rotationEffect(.radians(Double(camera.yaw)))
                                .foregroundStyle(sea)
                        }.frame(width: 30, height: 37)
                    }.buttonStyle(.plain).help("North up, overhead")
                    ruleColor.frame(width: 22, height: 1)
                    tool("plus", "Zoom in") { camera.magnify(1.25) }
                    tool("minus", "Zoom out") { camera.magnify(0.8) }
                    tool("viewfinder", "Reset camera") { camera.home() }
                }.padding(4).plate()
            }
        }.padding(16)
    }
    func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            Pilot(color: color)
            Text(text).font(.system(size: 11, weight: .medium))
        }
    }
    func tool(_ symbol: String, _ tip: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).frame(width: 30, height: 29)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(tip).help(tip)
    }
}

extension View {
    func plate() -> some View {
        self.background(base.opacity(0.87), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.13)))
    }
}

struct Placed: Identifiable {
    let marker: Marker
    let basePoint, top: CGPoint
    let label: CGPoint?
    var id: String { marker.station.id }
}

struct MapAnnotations: View {
    let scene: Relief
    let camera: MapCamera
    let markers: [Marker]
    let time: Date
    @Binding var selection: String?
    let names: Bool
    let moving: Bool
    // Census Gazetteer place reference points.
    private let towns: [(String, Double, Double)] = [
        ("Asheville", 35.570972, -82.552725), ("Hendersonville", 35.323353, -82.455840),
        ("Waynesville", 35.485663, -82.999206), ("Marion", 35.676113, -82.001114),
        ("Burnsville", 35.916312, -82.297697), ("Brevard", 35.247786, -82.728546),
        ("Lake Lure", 35.448384, -82.202200), ("Canton", 35.532118, -82.833734),
    ]
    func place(_ size: CGSize) -> [Placed] {
        let screen = CGRect(origin: .zero, size: size)
        var used = [
            CGRect(x: 0, y: 0, width: 240, height: 84), CGRect(x: 0, y: size.height - 80, width: 275, height: 80),
            CGRect(x: size.width - 70, y: size.height - 175, width: 70, height: 175),
        ]
        var items = [Placed]()
        func priority(_ m: Marker) -> Int {
            m.active
                ? 0 : (selection == m.station.id ? 1 : (m.lastReception != nil ? 2 : (m.latest != nil ? 3 : 4)))
        }
        let order = markers.sorted { priority($0) < priority($1) }
        // Reserve pin centers before placing any labels, including labels for
        // higher-priority sites which might otherwise hide a neighboring pin.
        for m in markers {
            let origin = camera.project(scene.point(m.station.lat, m.station.lon), size)
            used.append(CGRect(x: origin.x - 6, y: origin.y - 6, width: 12, height: 12))
        }
        for m in order {
            let s = m.station
            let point = camera.project(scene.point(s.lat, s.lon), size)
            guard screen.insetBy(dx: 3, dy: 3).contains(point) else { continue }
            let height = m.intensity(at: time) * Double(0.4 + 0.8 * cos(camera.elevation))
            let top = CGPoint(x: point.x, y: point.y - (height > 0.01 ? 14 + height * 119 : 0))
            var label: CGPoint?
            let width = CGFloat(s.name.count) * 6.4 + 19
            if names || priority(m) < 2 {
                for (dx, dy) in [(0.0, -19.0), (0, 19), (width / 2 + 9, 0), (-width / 2 - 9, 0)] {
                    let box = CGRect(x: top.x + dx - width / 2, y: top.y + dy - 11, width: width, height: 22)
                    if screen.contains(box) && !used.contains(where: { $0.intersects(box) }) {
                        used.append(box)
                        label = CGPoint(x: box.midX, y: box.midY)
                        break
                    }
                }
            }
            used.append(CGRect(x: top.x - 6, y: top.y - 6, width: 12, height: 12))
            items.append(Placed(marker: m, basePoint: point, top: top, label: label))
        }
        return items.reversed()
    }
    var body: some View {
        GeometryReader { g in
            let placed = place(g.size)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    for item in markers where item.station.area {
                        guard let outline = item.station.outline else { continue }
                        var path = Path()
                        for (i, pair) in outline.enumerated() where pair.count == 2 {
                            let point = camera.project(scene.point(pair[0], pair[1]), size)
                            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        }
                        path.closeSubpath()
                        let ink = item.latest?.receiving == true ? gold : sea
                        ctx.fill(path, with: .color(ink.opacity(item.active ? 0.115 : 0.03)))
                        ctx.stroke(
                            path, with: .color(ink.opacity(item.active ? 0.76 : 0.45)),
                            style: StrokeStyle(lineWidth: 1.4, lineJoin: .round, dash: [5, 3]))
                    }
                }.allowsHitTesting(false)
                TimelineView(.animation(minimumInterval: 1.0 / 18, paused: !moving)) { timeline in
                    Canvas { ctx, size in
                        if names {
                            for city in towns {
                                let p = camera.project(scene.point(city.1, city.2), size)
                                let label = CGRect(x: p.x - 46, y: p.y - 10, width: 92, height: 20)
                                if placed.contains(where: { item in
                                    item.label.map { label.insetBy(dx: -32, dy: -10).contains($0) } ?? false
                                }) {
                                    continue
                                }
                                ctx.draw(
                                    Text(city.0.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(
                                        1.2
                                    ).foregroundColor(.white.opacity(0.64)), at: p)
                            }
                        }
                        for item in placed {
                            let m = item.marker
                            let p = item.basePoint
                            let volume = activity_width(weightedSeconds: m.energy)
                            let rx = m.active && m.latest?.receiving == true
                            let ink: Color = rx || item.top != p ? gold : (m.latest == nil ? sky : sea)
                            func disc(_ point: CGPoint, _ radius: CGFloat) -> Path {
                                Path(
                                    ellipseIn: CGRect(
                                        x: point.x - radius, y: point.y - radius, width: 2 * radius,
                                        height: 2 * radius))
                            }
                            if m.active || volume > 0.02 {
                                let glow = CGFloat((rx ? 22 : 15) + volume * 36)
                                ctx.fill(
                                    disc(p, glow),
                                    with: .radialGradient(
                                        Gradient(colors: [ink.opacity(0.6), .clear]), center: p, startRadius: 0,
                                        endRadius: glow))
                                let stamp =
                                    moving && abs(timeline.date.timeIntervalSince(time)) < 1.2
                                    ? timeline.date : time
                                let phase =
                                    max(0, stamp.timeIntervalSince(m.opening ?? Date(timeIntervalSince1970: 0)))
                                    .truncatingRemainder(dividingBy: 1.8) / 1.8
                                if m.active {
                                    ctx.stroke(
                                        disc(p, 8 + phase * (rx ? 34 : 14)),
                                        with: .color(ink.opacity(0.9 * (1 - phase))), lineWidth: 1.5)
                                }
                            }
                            if item.top != p {
                                let width = CGFloat(5 + volume * 9)
                                let h = p.y - item.top.y
                                let bar = CGRect(x: p.x - width / 2, y: item.top.y, width: width, height: h)
                                ctx.fill(
                                    Path(roundedRect: bar, cornerRadius: width / 3),
                                    with: .linearGradient(
                                        Gradient(colors: [ink.opacity(0.4), ink]), startPoint: p,
                                        endPoint: item.top))
                                ctx.fill(disc(item.top, 3.5), with: .color(.white))
                            }
                            if selection == item.id || m.active {
                                ctx.stroke(disc(p, 10), with: .color(.white.opacity(0.9)), lineWidth: 1.6)
                            }
                            if m.station.area {
                                ctx.stroke(
                                    disc(p, 15), with: .color(ink),
                                    style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                                continue
                            }
                            ctx.fill(disc(p, 6), with: .color(base))
                            ctx.stroke(disc(p, 5), with: .color(ink), lineWidth: 1.4)
                            ctx.fill(disc(p, 2.6), with: .color(ink))
                        }
                    }
                }.allowsHitTesting(false)
                ForEach(placed) { item in
                    let m = item.marker
                    let highlighted = selection == item.id || m.active
                    let ink: Color = m.latest?.receiving == true ? gold : (m.latest == nil ? sky : sea)
                    Button {
                        selection = selection == item.id ? nil : item.id
                    } label: {
                        Color.clear.frame(width: 20, height: 20).contentShape(Circle())
                    }.buttonStyle(.plain).position(item.basePoint).accessibilityLabel(m.station.name)
                    if let point = item.label {
                        Button {
                            selection = selection == item.id ? nil : item.id
                        } label: {
                            Text(m.station.name).font(.system(size: 11, weight: highlighted ? .bold : .medium))
                                .foregroundStyle(highlighted ? base : bright).padding(.horizontal, 6).frame(
                                    height: 18
                                )
                                .background(
                                    highlighted ? ink : base.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                        }.buttonStyle(.plain).position(point).help("Inspect " + m.station.name)
                    }
                }
            }
        }
    }
}
