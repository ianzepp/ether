import SwiftUI

extension Color {
    init(rgb: Int) {
        self.init(
            red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}
let base = Color(rgb: 0x0D1117)
let surface = Color(rgb: 0x151B23)
let ruleColor = Color(rgb: 0x29323E)
let dim = Color(rgb: 0x9CAAB9)
let bright = Color(rgb: 0xEDF4F8)
let sea = Color(rgb: 0x50E5C2)
let sky = Color(rgb: 0x80B6FF)
let gold = Color(rgb: 0xFFC574)
let clockFormat: DateFormatter = {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "HH:mm:ss"
    return format
}()
func clock(_ date: Date) -> String { clockFormat.string(from: date) }
func display(_ value: String?) -> String {
    guard let text = value, !text.isEmpty, text != "None" else { return "—" }
    return text
}
func dbm(_ value: Int) -> String { valid_signal(dbm: value) ? "\(value)" : "—" }
func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight, design: .monospaced)
}
struct Eyebrow: View {
    let label: String
    init(_ label: String) { self.label = label }
    var body: some View {
        Text(label.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(1.15).foregroundStyle(dim)
    }
}
struct Pilot: View {
    let color: Color
    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7).shadow(color: color.opacity(0.55), radius: 4)
    }
}
extension View {
    func card() -> some View {
        self.background(surface).clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(ruleColor))
    }
}
struct SoftButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).frame(height: 30)
            .background(
                .white.opacity(configuration.isPressed ? 0.15 : 0.055), in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(.white.opacity(0.09)))
            .contentShape(Rectangle())
    }
}

struct Dashboard: View {
    @ObservedObject var m: Monitor
    @State private var tab = 0
    @StateObject private var playback = Playback()
    @State private var period = 60
    @State private var selectedSite: String?
    var body: some View {
        VStack(spacing: 0) {
            header
            ruleColor.frame(height: 1)
            if m.phase != .live && !(tab == 3 && m.phase == .paused) {
                HStack(spacing: 10) {
                    Image(systemName: m.phase == .paused ? "pause.circle" : "antenna.radiowaves.left.and.right")
                    Text(m.message).lineLimit(2).help(m.message)
                    Spacer()
                    if let next = m.nextAttempt {
                        Text("Retry in \(max(0,Int(ceil(next.timeIntervalSince(m.now)))))s").monospacedDigit()
                        Button("Retry now") { m.connect() }.buttonStyle(SoftButton())
                    }
                }.padding(.horizontal, 20).frame(minHeight: 42).foregroundStyle(m.phase == .waiting ? gold : dim)
            }
            SpeechIndicator(sound: m.sound)
            if tab == 3 {
                LabView(lab: m.sound.lab, sound: m.sound) { tab = 2 }
            } else if tab == 2 {
                SpeechPanel(sound: m.sound, monitor: m) { date in
                    playback.seek(date, db: m.archive)
                    playback.refresh(m.archive, force: true)
                    tab = 0
                }
            } else if tab == 0 {
                Atlas(monitor: m, playback: playback)
            } else {
                GeometryReader { geo in
                    let right = min(370, max(300, geo.size.width * 0.294))
                    let top = min(360, max(284, geo.size.height * 0.47))
                    VStack(spacing: 16) {
                        HStack(spacing: 16) {
                            Tuner(history: m.history, period: $period).card()
                            Details(frame: m.history.current).frame(width: right).card()
                        }.frame(height: top)
                        HStack(spacing: 16) {
                            LogPanel(history: m.history, site: $selectedSite).card()
                            SitesPanel(history: m.history, selection: $selectedSite).frame(width: right).card()
                        }
                    }
                }.padding(.horizontal, 20).padding(.vertical, 16)
            }
            ruleColor.frame(height: 1)
            footer
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .font(.system(size: 13)).foregroundStyle(bright).tint(sea).background(base.ignoresSafeArea())
            .ignoresSafeArea()
    }
    var phase: String {
        switch m.phase {
        case .live: return "Connected"
        case .paused: return "USB paused"
        case .waiting: return "Offline"
        case .connecting: return "Connecting"
        }
    }
    var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform").font(.system(size: 24, weight: .bold)).foregroundStyle(sea)
            Text("Ether").font(.system(size: 21, weight: .semibold)).kerning(-0.6)
            ruleColor.frame(width: 1, height: 23).padding(.horizontal, 6)
            Text("SDS100  ·  Hub").foregroundStyle(dim).lineLimit(1)
            Spacer()
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { index in
                    Button {
                        tab = index
                    } label: {
                        Label(
                            ["Terrain", "Monitor", "Speech", "Audio Lab"][index],
                            systemImage: [
                                "mountain.2.fill", "rectangle.grid.2x2", "text.bubble", "slider.horizontal.3",
                            ][index]
                        )
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(tab == index ? sea : dim)
                        .frame(width: 92, height: 28).background(
                            tab == index ? sea.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6)
                        )
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(3).background(base, in: RoundedRectangle(cornerRadius: 9))
            Spacer()
            HStack(spacing: 7) {
                Pilot(color: m.phase == .live ? sea : gold)
                Text(phase).font(.system(size: 12, weight: .semibold))
            }.foregroundStyle(m.phase == .live ? sea : gold)
            Text(clock(m.now)).font(mono(13)).foregroundStyle(dim).padding(.trailing, 5)
            Button {
                if m.phase == .paused { m.connect() } else { m.pause() }
            } label: {
                Label(
                    m.phase == .paused ? "Connect" : "Disconnect",
                    systemImage: m.phase == .paused ? "play.fill" : "pause.fill")
            }.buttonStyle(SoftButton()).help(
                "Pause or resume this Mac’s connection (⌘P). Scanning continues on the SDS100.")
        }.padding(.leading, 90).padding(.trailing, 20).frame(height: 62).background(Color(rgb: 0x12171E))
    }
    var footer: some View {
        HStack(spacing: 9) {
            Label("Read-only", systemImage: "lock.fill").foregroundStyle(dim).help(
                "Only the MDL, VER and GSI status queries are sent.")
            ruleColor.frame(width: 1, height: 13)
            Text(m.port.isEmpty ? "Hub" : "Hub  \(m.port)").font(mono(11))
            if !m.firmware.isEmpty { Text("·  Firmware \(m.firmware)") }
            Spacer()
            Text("Session  \(m.history.totals.observations.formatted()) samples")
            Text("·")
            Text(m.history.frequencies.count == 1 ? "1 frequency" : "\(m.history.frequencies.count) frequencies")
            Text("·")
            Text(m.history.totals.openings == 1 ? "1 unmute event" : "\(m.history.totals.openings) unmute events")
                .help("Counts observed transitions to Unmute. Short events may fall between polls.")
            ruleColor.frame(width: 1, height: 13)
            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg").foregroundStyle(m.phase == .live ? sea : dim)
                Text("Feed  " + (m.history.trace.last.map { clock($0.time) } ?? "—")).monospacedDigit()
            }.help("Timestamp of the latest reply from Hub. Repeated channel readings are separate samples.")
        }.font(.system(size: 11.5)).foregroundStyle(dim).padding(.horizontal, 20).frame(height: 32)
    }
}

struct Details: View {
    let frame: Frame?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Eyebrow("System")
                Spacer()
                if frame?.held == true {
                    Label("System hold", systemImage: "pin.fill").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(sky)
                }
            }
            Text(display(frame?.reading.systemName)).font(.system(size: 20, weight: .semibold)).lineLimit(1)
                .minimumScaleFactor(0.68).padding(.top, 10)
            Text(
                [frame?.kind, frame?.reading.mode].compactMap { $0 }.filter { !$0.isEmpty }.joined(
                    separator: "  ·  ")
            )
            .font(.system(size: 12)).foregroundStyle(dim).padding(.top, 6)
            Spacer(minLength: 8)
            ruleColor.frame(height: 1)
            Spacer(minLength: 8)
            row("Site", display(frame?.reading.site), tint: sky)
            Spacer(minLength: 5)
            row("Department", display(frame?.department))
            Spacer(minLength: 5)
            row("Channel", display(frame?.reading.channel))
            Spacer(minLength: 5)
            row("Talkgroup", display(frame?.reading.talkgroup))
            Spacer(minLength: 5)
            if let frame, frame.dwell > 10 {
                row(frame.channelHold == "On" ? "Channel hold" : "State duration", frame.elapsed, tint: gold)
            } else {
                row("Decoder", display(frame?.status))
            }
            Spacer(minLength: 8)
            ruleColor.frame(height: 1)
            Spacer(minLength: 8)
            HStack {
                Label("Volume", systemImage: "speaker.wave.2").foregroundStyle(dim)
                Text(display(frame?.volume)).font(mono(13, .medium))
                Spacer()
                Label("Squelch", systemImage: "slider.horizontal.3").foregroundStyle(dim)
                Text(display(frame?.squelch)).font(mono(13, .medium))
            }.font(.system(size: 12))
        }.padding(.horizontal, 20).padding(.vertical, 19).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    func row(_ key: String, _ value: String, tint: Color = bright) -> some View {
        HStack {
            Text(key).foregroundStyle(dim)
            Spacer()
            Text(value).fontWeight(.medium).foregroundStyle(tint).lineLimit(1).truncationMode(.middle).help(value)
        }.font(.system(size: 12.5))
    }
}
