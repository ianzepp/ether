import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct SpeakerControls: View {
    @ObservedObject var output: Speaker
    var body: some View {
        HStack(spacing: 8) {
            if !output.error.isEmpty { Text(output.error).lineLimit(1).foregroundStyle(gold).help(output.error) }
            Button {
                if output.enabled { output.stop() } else { output.start() }
            } label: {
                Label(
                    output.enabled ? (output.rendered ? "Speaker on" : "Buffering") : "Speaker off",
                    systemImage: output.enabled && output.level > 0 ? "speaker.wave.2.fill" : "speaker.slash"
                )
                .foregroundStyle(output.enabled ? sea : bright).font(.system(size: 12, weight: .medium))
                .fixedSize()
            }.buttonStyle(.plain).help(
                "Play the live Hub input on the Mac’s audio output. Independent of the transcript and replay controls."
            )
            if output.enabled {
                Toggle("Hum cut", isOn: $output.humCut).toggleStyle(.checkbox).controlSize(.small).fixedSize()
                    .help("Speaker only. Cuts frequencies below 220 Hz and the narrow 375 Hz tone.")
                Slider(value: $output.level, in: 0...1).controlSize(.small).frame(width: 91)
                    .accessibilityLabel("Speaker volume").help("Ether monitor volume only")
                Text("\(Int((output.level*100).rounded()))%").font(mono(11)).frame(width: 35)
            }
            ruleColor.frame(width: 1, height: 16)
        }.layoutPriority(1)
    }
}

struct SpeechIndicator: View {
    @ObservedObject var sound: Listening
    var body: some View {
        if sound.active || sound.pendingPermission {
            HStack {
                Pilot(color: gold)
                Text(sound.pendingPermission ? "Opening " + sound.source : "Input active  ·  " + sound.source)
                    .fontWeight(.medium)
                if let item = sound.currentReport {
                    Text("·").foregroundStyle(dim)
                    Text(item.warning ? "Possible static" : item.analysis.label)
                        .foregroundStyle(item.warning ? gold : sea)
                    Text(item.analysis.text).foregroundStyle(dim).lineLimit(1)
                }
                Spacer()
                if sound.canMonitor { SpeakerControls(output: sound.speaker) }
                Button("Stop input") { sound.stop() }.buttonStyle(.plain).foregroundStyle(gold)
            }.padding(.horizontal, 20).frame(height: 32).background(gold.opacity(0.06))
        } else if !sound.issue.isEmpty {
            HStack {
                Text(sound.issue).foregroundStyle(gold).lineLimit(2)
                Spacer()
                Button("Dismiss") { sound.dismissIssue() }.buttonStyle(.plain)
            }.padding(.horizontal, 20).frame(minHeight: 34)
        }
    }
}

struct SpeechNote: View {
    @ObservedObject var sound: Listening
    let frame: Frame
    let historical: Bool
    let archive: Archive?
    var body: some View {
        let live = (!historical && sound.currentReport?.event == frame.eventStart) ? sound.currentReport : nil
        let saved = historical ? (try? archive?.words(frame: frame))?.first : nil
        if let label = live.map({ $0.warning ? "Possible static" : $0.analysis.label }) ?? saved?.label {
            let text = live?.analysis.text ?? saved?.text ?? ""
            VStack(alignment: .leading, spacing: 5) {
                Label(label, systemImage: "waveform").foregroundStyle(label == "Speech" ? sea : gold)
                if !text.isEmpty { Text(text).lineLimit(2).help(text) }
            }.font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
        } else if frame.receiving && frame.dwell >= 30 {
            Text("Prolonged unmute. No audio verdict for this reading.").font(.system(size: 11)).foregroundStyle(
                gold
            )
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SpeechPanel: View {
    @ObservedObject var sound: Listening
    @ObservedObject var monitor: Monitor
    var jump: (Date) -> Void
    @State private var devices: [AVCaptureDevice] = []
    @State private var selected = Listening.hubID
    @State private var saved = false
    @State private var term = ""
    @State private var previous: [ArchivedWords] = []
    @State private var searchError = ""
    @State private var showConfirm = false

    var device: AVCaptureDevice? { devices.first { $0.uniqueID == selected } }
    var standalone: Bool { isHub && monitor.phase == .paused }
    var isHub: Bool { selected == Listening.hubID }
    var selectedName: String { isHub ? Listening.hubName : device?.localizedName ?? "selected device" }
    var busy: Bool { sound.active || sound.pendingPermission || sound.working }
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 14) {
                sourcePanel.card()
                evidencePanel.card()
                Spacer(minLength: 0)
            }.frame(width: 330)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("Transcripts").font(.system(size: 18, weight: .semibold))
                    Picker("Scope", selection: $saved) {
                        Text("Session").tag(false)
                        Text("Saved").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 148)
                    Spacer()
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(dim)
                        TextField("Search text or channel", text: $term).textFieldStyle(.plain)
                        if !term.isEmpty {
                            Button {
                                term = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 10).frame(width: 190, height: 30).background(
                        base, in: RoundedRectangle(cornerRadius: 7))
                    if !saved {
                        Button("Clear") { sound.clear() }.buttonStyle(.plain).disabled(sound.reports.isEmpty)
                            .help("Clear the in-memory session. Saved rows are retained.")
                    }
                }.padding(17)
                ruleColor.frame(height: 1)
                if saved {
                    if !searchError.isEmpty { Text(searchError).foregroundStyle(gold).padding() }
                    if previous.isEmpty {
                        emptyState(
                            "No saved matches", "Live transcripts are saved only when you enable local storage.")
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(previous) { item in
                                    Button {
                                        jump(item.time)
                                    } label: {
                                        row(
                                            name: item.origin,
                                            stamp: item.time.formatted(date: .abbreviated, time: .standard),
                                            label: item.label, text: item.text, detail: "View on terrain  ↗")
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                } else {
                    let hits = sound.reports.filter { item in
                        term.isEmpty
                            || [item.origin, item.analysis.text, item.analysis.label].contains {
                                $0.localizedCaseInsensitiveContains(term)
                            }
                    }
                    if hits.isEmpty {
                        emptyState(
                            term.isEmpty
                                ? (busy ? "Listening for audio" : "Ready for audio") : "No matching audio",
                            term.isEmpty
                                ? (busy
                                    ? sound.status
                                    : "Choose a local file or start a connected scanner input. USB status alone contains no sound.")
                                : "Try another word or channel.")
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(hits) { item in
                                    let stats = item.analysis.stats
                                    let stamp =
                                        item.event == nil && item.origin != Listening.hubName
                                        ? String(
                                            format: "+%02d:%02d", Int(item.offset) / 60, Int(item.offset) % 60)
                                        : clock(item.end)
                                    let label = item.warning ? "Possible static" : item.analysis.label
                                    let details =
                                        String(
                                            format: "%.1f s    %.1f dBFS    Flatness %.2f", stats.duration,
                                            stats.level, stats.flatness) + "    ·    " + item.boundary.rawValue
                                        + "  ·  " + item.method.rawValue
                                    row(
                                        name: item.origin, stamp: stamp, label: label, text: item.analysis.text,
                                        detail: details)
                                }
                            }
                        }
                    }
                }
                ruleColor.frame(height: 1)
                HStack {
                    Label("On-device English", systemImage: "lock.fill")
                    Spacer()
                    Text(saved ? "Select a saved result to replay telemetry" : "Newest first  ·  No audio saved")
                }.font(.system(size: 11)).foregroundStyle(dim).padding(14)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).card()
        }.padding(18)
            .onAppear {
                devices = SoundInput.devices()
                refresh()
            }
            .onChange(of: saved) { _, _ in refresh() }
            .onChange(of: term) { _, _ in refresh() }
            .onChange(of: sound.reports.first?.id) { _, _ in refresh() }
            .alert("Start listening to this input?", isPresented: $showConfirm) {
                Button("Cancel", role: .cancel) {}
                Button("Start input") {
                    guard monitor.phase == .live || standalone else { return }
                    saved = false
                    term = ""
                    if isHub { sound.startHub(standalone: standalone) } else if let device { sound.start(device) }
                }
            } message: {
                Text(
                    (isHub
                        ? "Ether will temporarily select the blue rear Line In on Hub and stream it to this Mac over SSH. Stopping restores the prior capture settings. No microphone is used. "
                        : "Ether will open " + selectedName
                            + " until stopped. A microphone can pick up room conversations. ")
                        + (standalone
                            ? "USB remains disconnected. The whole line input will be analyzed until stopped. "
                            : "Only unmuted scanner intervals are transcribed. ")
                        + (sound.saveText && !standalone
                            ? "Results will be stored in the local archive." : "Results will stay in memory."))
            }
    }
    func refresh() {
        guard saved else { return }
        do {
            previous = try monitor.archive?.words(search: term) ?? []
            searchError = monitor.archive == nil ? "Archive unavailable." : ""
        } catch { searchError = error.localizedDescription }
    }
    func emptyState(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 13) {
            Image(systemName: "text.bubble").font(.system(size: 34)).foregroundStyle(sea)
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(subtitle).multilineTextAlignment(.center).foregroundStyle(dim).frame(maxWidth: 345)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    func row(name: String, stamp: String, label: String, text: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(stamp).font(mono(11)).foregroundStyle(dim)
                Text(name).lineLimit(1).fontWeight(.medium)
                Spacer()
                Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(
                    label == "Speech" ? sea : gold)
            }
            if !text.isEmpty { Text(text).font(.system(size: 15)).lineSpacing(3).textSelection(.enabled) }
            Text(detail).font(.system(size: 11)).foregroundStyle(dim)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).contentShape(Rectangle())
            .overlay(alignment: .bottom) { ruleColor.frame(height: 1) }
    }
    var sourcePanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Eyebrow("Live input")
                Spacer()
                Button {
                    devices = SoundInput.devices()
                    if !isHub && device == nil { selected = "" }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain).disabled(busy).help("Refresh input devices")
            }
            Picker("Scanner input", selection: $selected) {
                Text(Listening.hubName).tag(Listening.hubID)
                Divider()
                Text("Select a Mac input").tag("")
                ForEach(devices, id: \.uniqueID) { item in Text(item.localizedName).tag(item.uniqueID) }
            }.labelsHidden().disabled(busy)
            Text(
                isHub
                    ? "Scanner headphone jack → Hub’s blue rear input. Audio travels over SSH and is processed on this Mac."
                    : "Choose a connected audio interface. A room microphone can mistake nearby speech for radio traffic."
            )
            .font(.system(size: 12)).foregroundStyle(dim).fixedSize(horizontal: false, vertical: true)
            if standalone {
                Label("Audio only · No USB or storage", systemImage: "cable.connector").foregroundStyle(sea).font(
                    .system(size: 12, weight: .medium))
            } else {
                Toggle("Save live results to SQLite", isOn: $sound.saveText).disabled(busy)
                    .help("Save transcripts and signal statistics with each live event. Audio is never saved.")
            }
            if busy {
                Button(sound.active ? "Stop input" : "Cancel") { sound.stop() }.buttonStyle(SoftButton())
                    .foregroundStyle(gold)
            } else if isHub && monitor.phase != .live && !standalone {
                Button("Pause USB for audio only") { monitor.pause() }.buttonStyle(SoftButton())
            } else {
                Button {
                    showConfirm = true
                } label: {
                    Label(
                        standalone ? "Start audio only" : "Start input",
                        systemImage: isHub ? "cable.connector" : "mic.fill")
                }.buttonStyle(SoftButton())
                    .disabled((!isHub && device == nil) || (monitor.phase != .live && !standalone))
            }
            ruleColor.frame(height: 1)
            Button {
                let picker = NSOpenPanel()
                picker.allowedContentTypes = [.wav, .aiff, .mpeg4Audio, .mp3]
                if picker.runModal() == .OK, let url = picker.url {
                    term = ""
                    saved = false
                    sound.openFile(url)
                }
            } label: {
                Label("Analyze audio file…", systemImage: "waveform.badge.plus")
            }.buttonStyle(SoftButton()).disabled(busy)
            Text("Up to 10 minutes  ·  Session only").font(.caption).foregroundStyle(dim)
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
    }
    var evidencePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Eyebrow("Audio evidence")
                Spacer()
                if sound.working { ProgressView().controlSize(.small) }
            }
            if !sound.source.isEmpty { Text(sound.source).fontWeight(.medium).lineLimit(1) }
            Text(sound.status).foregroundStyle(dim).font(.system(size: 12))
            if let latest = sound.latest {
                let value = latest.analysis
                let samples = value.stats.envelope
                Canvas { ctx, size in
                    let step = size.width / Double(max(1, samples.count))
                    for (i, v) in samples.enumerated() {
                        let height = max(1, size.height * CGFloat(v))
                        let bar = CGRect(
                            x: Double(i) * step, y: (size.height - height) * 0.5, width: max(1, step * 0.70),
                            height: height)
                        ctx.fill(Path(bar), with: .color(value.label == "Speech" ? sea : gold))
                    }
                }.frame(height: 43)
                Text(latest.warning ? "Possible static" : value.label).font(.headline)
                    .foregroundStyle(value.label == "Speech" ? sea : gold)
                Text(String(format: "%.1f dBFS  ·  %.1f dB variation", value.stats.level, value.stats.variation))
                    .font(mono(11)).foregroundStyle(dim)
            }
            if sound.active {
                HStack {
                    Text("Input level").foregroundStyle(dim)
                    Spacer()
                    Text(String(format: "%.1f dBFS", sound.meter)).font(mono(12, .medium))
                }
                ProgressView(value: max(0, min(1, (sound.meter + 85) / 85))).tint(sound.meter > -3 ? gold : sea)
            }
            Text(
                standalone
                    ? "Steady noise for 15 seconds triggers a possible static warning. Without USB, Ether cannot identify the channel."
                    : "A static warning needs 15 seconds of steady broadband noise on one unmuted channel. Quiet audio is reported separately."
            )
            .font(.system(size: 12)).foregroundStyle(dim).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
    }
}
