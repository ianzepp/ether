import SwiftUI

struct LabView: View {
    @ObservedObject var lab: AudioWorkbench
    @ObservedObject var sound: Listening
    let sources: () -> Void
    @State private var contextView = true
    @State private var hintsVisible = false
    private var streaming: Bool { sound.active && !lab.frozen && lab.live.gpu != nil }
    var body: some View {
        HStack(spacing: 16) {
            controls.frame(width: 265).card()
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Signal comparison").font(.system(size: 17, weight: .semibold))
                        if streaming {
                            ScopeStatus(scope: lab.live)
                        } else {
                            Text(
                                lab.frozen
                                    ? "Held phrase  ·  Capture follows current settings"
                                    : (sound.active
                                        ? "Metal unavailable  ·  Completed phrases"
                                        : "Same input, before and after filtering")
                            )
                            .font(.system(size: 11)).foregroundStyle(dim)
                        }
                    }
                    Spacer()
                    Button(action: sources) { Label("Source", systemImage: "waveform") }.buttonStyle(SoftButton())
                    Button {
                        lab.toggleFreeze()
                    } label: {
                        Label(
                            lab.frozen ? "Follow" : "Hold A/B",
                            systemImage: lab.frozen ? "play.fill" : "pause.fill"
                        )
                        .foregroundStyle(lab.frozen ? gold : bright)
                    }.buttonStyle(SoftButton()).disabled(lab.pair == nil)
                        .help(
                            "Inspect the last completed window and compare changes without stopping the scanner.")
                }
                if streaming || lab.scope != nil {
                    HStack(spacing: 12) {
                        if streaming {
                            ScopeColumn(
                                title: "Original", color: sky, data: nil, duration: 5, processed: false,
                                live: lab.live)
                            ScopeColumn(
                                title: lab.settings.bypass ? "Bypassed" : "Processed", color: sea,
                                data: nil, duration: 5, processed: true, live: lab.live)
                        } else if let scope = lab.scope {
                            ScopeColumn(
                                title: "Original", color: sky, data: scope.raw, duration: scope.duration,
                                processed: false)
                            ScopeColumn(
                                title: scope.options.bypass ? "Bypassed" : "Processed", color: sea,
                                data: scope.filtered, duration: scope.duration, processed: true)
                        }
                    }
                    if let pair = lab.pair {
                        comparison(pair)
                    } else {
                        Text("Waiting for the first complete phrase…").font(.callout).foregroundStyle(dim)
                            .frame(maxWidth: .infinity).frame(height: 177).card()
                    }
                    metrics(lab.scope)
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "waveform.path.ecg").font(.system(size: 38)).foregroundStyle(sea)
                        Text(sound.active || sound.working ? "Waiting for samples" : "Choose a signal").font(
                            .title3.weight(.semibold))
                        Text(
                            sound.active || sound.working
                                ? sound.status
                                : "Use a live input or analyze a file in Speech, then return here to compare the results."
                        )
                        .multilineTextAlignment(.center).foregroundStyle(dim).frame(maxWidth: 330)
                        Button(action: sources) { Label("Open Speech", systemImage: "text.bubble") }.buttonStyle(
                            SoftButton())
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).card()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding(16)
    }
    func comparison(_ pair: Comparison) -> some View {
        let context = contextView && pair.requested != .off && !pair.scope.options.bypass
        let choice = pair.selected(lab.preference)
        let ranked = pair.method == .alternatives
        let tally = (ranked ? lab.totals : lab.dictationTotals)[pair.activeVocabulary] ?? ContextTotals()
        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                Picker("Compare", selection: $contextView) {
                    Text("Audio").tag(false)
                    Text("Context").tag(true)
                }.labelsHidden().pickerStyle(.segmented).controlSize(.small).frame(width: 145)
                    .disabled(pair.requested == .off || pair.scope.options.bypass)
                    .help("Compare raw and filtered audio, or compare recognizers on the same filtered phrase.")
                Picker("Prefer", selection: $lab.preference) {
                    Text("Raw").tag(TranscriptChoice.raw)
                    Text("Filtered").tag(TranscriptChoice.filtered)
                    if lab.profile != .off { Text("Context").tag(TranscriptChoice.context) }
                }.controlSize(.small).frame(width: 143)
                    .help(
                        "Which result feeds Speech and optional storage. Fallbacks preserve the original static checks."
                    )
                Spacer(minLength: 2)
                if lab.recalculating { ProgressView().controlSize(.small) }
                if context && choice == .raw { Text("Using raw").font(.caption).foregroundStyle(dim) }
                Text(lab.message.isEmpty ? lab.stamp : lab.message)
                    .foregroundStyle(lab.message.isEmpty ? dim : gold).font(mono(10.5)).lineLimit(1)
                    .truncationMode(.middle)
                    .help(lab.stamp)
            }
            HStack(alignment: .top, spacing: 13) {
                if !context {
                    transcript(pair.input.text, "Raw", sky, choice == .raw, pair.input.label)
                    ruleColor.frame(width: 1)
                }
                transcript(
                    pair.filtered?.text ?? "", "Filtered", sea, choice == .filtered, pair.filtered?.label ?? "",
                    pair.failure)
                if context {
                    let why = pair.trial == nil ? "Skipped · " + pair.input.label : pair.trial?.error
                    ruleColor.frame(width: 1)
                    transcript(
                        pair.trial?.plain ?? "", ranked ? "First choice" : "Dictation", sky, false, "No hints", why
                    )
                    ruleColor.frame(width: 1)
                    transcript(
                        pair.trial?.biased ?? "", "+ Context", gold, choice == .context,
                        pair.activeVocabulary.rawValue, why)
                }
            }
            if context {
                HStack(spacing: 10) {
                    Button {
                        hintsVisible.toggle()
                    } label: {
                        Label(
                            "\(pair.activeVocabulary.rawValue) · \(pair.hints.count) hints",
                            systemImage: "text.book.closed"
                        )
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(gold)
                    }.buttonStyle(.plain).popover(isPresented: $hintsVisible) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(pair.activeVocabulary.rawValue + " vocabulary").font(.headline)
                            Text(
                                ranked
                                    ? "First choice and + Context use the same Apple recognition alternatives. Ether prefers alternatives matching these phrases without changing numeric tokens."
                                    : "Only + Context receives these words. Dictation uses the same model and audio with an empty vocabulary."
                            ).foregroundStyle(dim)
                            ScrollView {
                                Text(pair.hints.joined(separator: "  ·  ")).textSelection(.enabled).lineSpacing(4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.frame(width: 355, height: 245).padding(16)
                    }
                    if let trial = pair.trial, trial.error == nil {
                        Text(trial.empty ? "No dictation" : (trial.changed ? "Wording changed" : "Same wording"))
                            .foregroundStyle(
                                trial.changed ? gold : dim)
                        Text(String(format: "+%.0f ms", trial.elapsedMS)).font(mono(10.5)).foregroundStyle(dim)
                    }
                    Spacer()
                    Text("Changed \(tally.changed) of \(tally.count) phrases").foregroundStyle(dim)
                        .help(
                            "This session and profile only. Compares the middle column with + Context after ignoring case and punctuation. A change may be better or worse."
                        )
                }.font(.system(size: 11))
            }
        }.padding(13).frame(height: 177).card()
    }
    func transcript(
        _ words: String, _ title: String, _ color: Color, _ selected: Bool, _ detail: String,
        _ error: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Pilot(color: color)
                Text(title).fontWeight(.semibold)
                Spacer(minLength: 0)
                Text(selected ? "Selected" : detail).font(.system(size: 10.5, weight: .medium)).foregroundStyle(
                    selected ? color : dim)
            }.lineLimit(1)
            ScrollView {
                Text(error ?? (words.isEmpty ? "No words recognized" : words))
                    .lineSpacing(2).font(.system(size: 13.5)).foregroundStyle(words.isEmpty ? dim : bright)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.id(words)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    func metrics(_ view: LabViewData?) -> some View {
        let perf = view?.performance
        let duration = max(1, (view?.duration ?? 0) * 1000)
        return HStack(spacing: 12) {
            metric("Engine", perf?.backend ?? "—")
            metric("DSP", perf.map { String(format: "%.2f ms", $0.ms) } ?? "—")
            metric("CPU duty", perf.map { String(format: "%.2f%%", $0.cpuMS / duration * 100) } ?? "—")
            metric("GPU duty", perf.map { String(format: "%.3f%%", $0.gpuMS / duration * 100) } ?? "—")
            metric("Speech", lab.pair.map { String(format: "%.0f ms", $0.asrMS) } ?? "—")
        }.padding(.vertical, 10).padding(.horizontal, 14).card()
            .help(
                "Last completed phrase. DSP duty is the filter thread CPU time or Metal command GPU time divided by audio duration, not system-wide load. Speech shows recognition time for the last comparison."
            )
    }
    func metric(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Eyebrow(key)
            Text(value).font(mono(12, .medium)).lineLimit(1).minimumScaleFactor(0.78)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var controls: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Processing").font(.system(size: 16, weight: .semibold))
                Spacer()
                Toggle("Processing", isOn: $lab.settings.enabled).labelsHidden().toggleStyle(.switch).controlSize(
                    .small)
            }.padding(15)
            ruleColor.frame(height: 1)
            HStack {
                Text("Vocabulary").font(.system(size: 12, weight: .medium))
                Spacer()
                Picker("Vocabulary", selection: $lab.profile) {
                    ForEach(Vocabulary.allCases) { profile in
                        Text(profile.rawValue).tag(profile)
                    }
                }.labelsHidden().frame(width: 115).controlSize(.small)
            }.padding(.horizontal, 15).padding(.vertical, 10)
                .help(
                    "Auto uses scanner metadata, falling back to General for files and audio-only capture. Editing this holds the current phrase."
                )
            HStack {
                Text("Context engine").font(.system(size: 12, weight: .medium))
                Spacer()
                Picker("Context engine", selection: $lab.method) {
                    Text("Speech").tag(ContextMethod.alternatives)
                    Text("Dictation").tag(ContextMethod.dictation)
                }.labelsHidden().frame(width: 115).controlSize(.small)
            }.padding(.horizontal, 15).padding(.bottom, 10).disabled(lab.profile == .off)
                .help(
                    "Speech ranks alternatives from a single pass. Dictation tests Apple's vocabulary hints against an empty list."
                )
            ruleColor.frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    stage("Remove DC", $lab.settings.dc)
                    HStack {
                        stage("Hum notch", $lab.settings.hum)
                        Spacer()
                        Picker("Mains", selection: $lab.settings.mains) {
                            Text("50 Hz").tag(50)
                            Text("60 Hz").tag(60)
                        }.labelsHidden().frame(width: 84).disabled(!lab.settings.hum)
                    }
                    ruleColor.frame(height: 1)
                    stage("Band-pass", $lab.settings.band)
                    adjust("Low cut", $lab.settings.low, 60...800, 10, "Hz").disabled(!lab.settings.band)
                    adjust("High cut", $lab.settings.high, 1800...7200, 50, "Hz").disabled(!lab.settings.band)
                    ruleColor.frame(height: 1)
                    stage("Spectral subtraction", $lab.settings.subtraction)
                    adjust("Reduction", $lab.settings.attenuation, 0...1, 0.01, "%").disabled(
                        !lab.settings.subtraction)
                    stage("Wiener filter", $lab.settings.wiener)
                    adjust("Mix", $lab.settings.smoothing, 0...1, 0.01, "%").disabled(!lab.settings.wiener)
                    ruleColor.frame(height: 1)
                    stage("Automatic gain", $lab.settings.agc)
                    adjust("Target", $lab.settings.target, -32 ... -12, 1, "dBFS").disabled(!lab.settings.agc)
                    HStack {
                        Text("Gain engine").foregroundStyle(dim)
                        Spacer()
                        Picker("Gain engine", selection: $lab.settings.metal) {
                            Text("CPU").tag(false)
                            Text("Metal").tag(true)
                        }.pickerStyle(.segmented).frame(width: 119).labelsHidden()
                    }.disabled(!lab.settings.subtraction && !lab.settings.wiener)
                }.padding(15).controlSize(.small).disabled(!lab.settings.enabled)
            }
            ruleColor.frame(height: 1)
            HStack {
                Button("Reset") {
                    lab.settings = DSPOptions()
                    lab.preference = .filtered
                    lab.profile = .auto
                    lab.method = .alternatives
                }.buttonStyle(.plain).foregroundStyle(sea)
                Spacer()
                Text("16 kHz  ·  Mono").font(mono(11)).foregroundStyle(dim)
            }.padding(14)
        }
    }
    func stage(_ title: String, _ enabled: Binding<Bool>) -> some View {
        Toggle(title, isOn: enabled).toggleStyle(.checkbox).font(.system(size: 13, weight: .medium))
    }
    func adjust(
        _ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ suffix: String
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(name).foregroundStyle(dim).font(.system(size: 12))
                Spacer()
                Text("\(Int((value.wrappedValue*(suffix=="%" ? 100:1)).rounded())) \(suffix)").font(mono(11))
                    .foregroundStyle(bright)
            }
            Slider(
                value: Binding(
                    get: { value.wrappedValue },
                    set: {
                        value.wrappedValue = min(
                            range.upperBound, max(range.lowerBound, ($0 / step).rounded() * step))
                    }), in: range
            ).accessibilityLabel(name)
        }
    }
}

private struct ScopeStatus: View {
    @ObservedObject var scope: LiveScope
    var body: some View {
        Text(
            "5 s live  ·  Metal  ·  " + (scope.fps == 0 ? "Starting" : "\(scope.fps) fps")
                + "  ·  Transcripts follow pauses"
        )
        .font(.system(size: 11)).monospacedDigit().foregroundStyle(dim)
    }
}

private struct ScopeLevel: View {
    @ObservedObject var scope: LiveScope
    let side: Int
    var body: some View {
        Text(String(format: "%.1f dBFS", scope.db[side])).font(mono(12))
    }
}

struct ScopeColumn: View {
    let title: String
    let color: Color
    let data: ScopeData?
    let duration: Double
    let processed: Bool
    var live: LiveScope? = nil
    var body: some View {
        VStack(spacing: 9) {
            HStack {
                Text(processed ? "B" : "A").font(mono(12, .bold)).foregroundStyle(color).frame(
                    width: 24, height: 23
                )
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                Text(title).fontWeight(.semibold)
                Spacer()
                if let live {
                    ScopeLevel(scope: live, side: processed ? 1 : 0).foregroundStyle(color)
                } else if let data {
                    Text(String(format: "%.1f dBFS", data.db)).font(mono(12)).foregroundStyle(color)
                }
            }
            GeometryReader { g in
                let waveH = max(42, g.size.height * 0.32)
                if let live {
                    StreamingPlot(scope: live, side: processed ? 1 : 0)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay { frequencyScale.padding(.top, waveH + 8).allowsHitTesting(false) }
                        .help("Live peak envelope and spectrum · −72 to 0 dBFS peaks · −100 to −13 dBFS per bin")
                } else if let data {
                    VStack(spacing: 8) {
                        Canvas { ctx, size in
                            let mid = size.height / 2
                            let width = size.width / CGFloat(max(1, data.peaks.count))
                            for i in 0..<5 {
                                let x = size.width * Double(i) / 4
                                ctx.fill(
                                    Path(CGRect(x: x, y: 0, width: 1, height: size.height)),
                                    with: .color(ruleColor))
                            }
                            ctx.fill(
                                Path(CGRect(x: 0, y: mid, width: size.width, height: 1)),
                                with: .color(color.opacity(0.55)))
                            for (i, peak) in data.peaks.enumerated() {
                                // Logarithmic amplitude keeps low-level scanner audio visible.
                                let height = mid * max(0, min(1, 1 + 20 * log10(max(Double(peak), 0.00001)) / 72))
                                ctx.fill(
                                    Path(
                                        CGRect(
                                            x: Double(i) * width, y: mid - height, width: max(1, width),
                                            height: 2 * height)), with: .color(color.opacity(0.86)))
                            }
                        }.frame(height: waveH).background(base).clipShape(RoundedRectangle(cornerRadius: 6))
                            .help("Peak envelope, logarithmic scale from −72 to 0 dBFS")
                        ZStack {
                            if let image = data.image {
                                Image(decorative: image, scale: 1).resizable().interpolation(.medium)
                            }
                            frequencyScale
                        }.frame(height: max(70, g.size.height - waveH - 8)).clipShape(
                            RoundedRectangle(cornerRadius: 6)
                        )
                        .help("Frequency over time, dark blue to amber represents about −100 to −13 dBFS per bin")
                    }
                }
            }
            HStack {
                ForEach(0...4, id: \.self) { i in
                    if i > 0 { Spacer() }
                    Text(
                        live == nil
                            ? String(format: "%.2fs", duration * Double(i) / 4)
                            : (i == 4 ? "Live" : String(format: "−%.2fs", duration * Double(4 - i) / 4))
                    ).font(mono(10)).foregroundStyle(dim)
                }
            }
        }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity).card()
    }
    private var frequencyScale: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach([8, 6, 4, 2, 0], id: \.self) { k in
                HStack(spacing: 6) {
                    Text(k == 8 ? "8 kHz" : "\(k)").font(mono(10)).foregroundStyle(
                        .white.opacity(0.86)
                    )
                    .padding(.horizontal, 4).background(
                        base.opacity(0.6), in: RoundedRectangle(cornerRadius: 3))
                    Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5)
                }
                if k != 0 { Spacer(minLength: 0) }
            }
        }.padding(5)
    }
}
