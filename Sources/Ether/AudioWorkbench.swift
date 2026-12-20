import SwiftUI

struct ScopeData {
    let peaks: [Float]
    let image: CGImage?
    let db: Double
    init(_ pcm: [Int16]) {
        let x = pcm.map { Double($0) / 32768.0 }
        db = 10 * log10(max(1e-12, x.reduce(0) { $0 + $1 * $1 } / Double(max(1, x.count))))
        let block = max(1, (x.count + 479) / 480)
        var envelope = [Float]()
        for i in stride(from: 0, to: x.count, by: block) {
            var peak = 0.0
            for j in i..<min(x.count, i + block) { peak = max(peak, abs(x[j])) }
            envelope.append(Float(peak))
        }
        peaks = envelope
        // Both displays share the same absolute dB scale and frequency axes.
        let columns = max(1, min(320, (x.count + 255) / 256))
        let rows = 256
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        var r = [Double](repeating: 0, count: 512)
        var im = r
        for col in 0..<columns {
            SignalProcessor.analyze(x, Int((Double(col) + 0.5) * Double(x.count) / Double(columns)) - 256, &r, &im)
            for k in 0..<rows {
                let power = (r[k] * r[k] + im[k] * im[k]) / 26560.0
                let dB = 10 * log10(max(power, 1e-14))
                let index = Int(min(255, max(0, (dB + 101) * 2.9)))
                let color = Self.palette[index]
                let offset = 4 * ((rows - k - 1) * columns + col)
                pixels[offset] = color.0
                pixels[offset + 1] = color.1
                pixels[offset + 2] = color.2
                pixels[offset + 3] = 255
            }
        }
        if let provider = CGDataProvider(data: Data(pixels) as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        {
            image = CGImage(
                width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4,
                space: space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        } else {
            image = nil
        }
    }
    static let palette: [(UInt8, UInt8, UInt8)] = (0...255).map { i in
        let colors = [0x090f1c, 0x17243f, 0x234585, 0x367bb5, 0x37cfca, 0xc4efb5, 0xffbe5f, 0xff7256]
        let p = Double(i) * 6.999 / 255
        let j = Int(p)
        func component(_ shift: Int) -> UInt8 {
            let a = (colors[j] >> shift) & 255
            let b = (colors[j + 1] >> shift) & 255
            return UInt8(Double(a) + Double(b - a) * (p - Double(j)))
        }
        return (component(16), component(8), component(0))
    }
}

final class LabViewData {
    // Only Hold and file inspection need the immutable phrase plots.
    private let input, output: [Int16]
    private(set) lazy var raw = ScopeData(input)
    private(set) lazy var filtered = options.bypass ? raw : ScopeData(output)
    let duration: Double
    let performance: DSPMeasurement
    let options: DSPOptions
    init(_ pcm: [Int16], _ output: DSPOutput, _ options: DSPOptions) {
        duration = Double(pcm.count) / 16000
        performance = output.measurement
        input = pcm
        self.output = output.samples
        self.options = options
    }
}

enum TranscriptChoice: String, CaseIterable {
    case raw = "Raw"
    case filtered = "Filtered"
    case context = "Context"
}
struct Comparison {
    let input: LocalResult
    let filtered: LocalResult?
    let failure: String?
    let scope: LabViewData
    let asrMS: Double
    var source = RadioSource()
    var requested: Vocabulary = .off
    var method: ContextMethod = .alternatives
    var trial: ContextTrial?
    var activeVocabulary: Vocabulary { requested == .auto ? source.profile : requested }
    var hints: [String] { source.vocabulary(requested) }
    func selected(_ preference: TranscriptChoice) -> TranscriptChoice {
        if preference == .context, !scope.options.bypass, let trial, trial.error == nil, !trial.biased.isEmpty,
            !["Quiet", "Steady noise", "Too short"].contains(input.label)
        {
            return .context
        }
        return useProcessed(preferFiltered: preference != .raw) ? .filtered : .raw
    }
    func transcript(_ preference: TranscriptChoice) -> LocalResult {
        if selected(preference) == .context, let trial {
            return LocalResult(text: trial.biased, voice: input.voice, stats: input.stats)
        }
        return chosen(preferFiltered: preference != .raw)
    }
    func useProcessed(preferFiltered: Bool) -> Bool {
        if !preferFiltered && !input.text.isEmpty { return false }
        guard let filtered, !scope.options.bypass, !filtered.text.isEmpty else { return false }
        return !["Quiet", "Steady noise", "Too short"].contains(input.label)
    }
    func chosen(preferFiltered: Bool = true) -> LocalResult {
        guard useProcessed(preferFiltered: preferFiltered), let filtered else { return input }
        return LocalResult(text: filtered.text, voice: input.voice, stats: input.stats)
    }
    // Keep recognition passes serial so they don't compete for the same model.
    // The raw observations remain authoritative for the static decision.
    static func evaluate(
        _ pcm: [Int16], _ settings: DSPOptions, reference: LocalResult? = nil,
        source: RadioSource = RadioSource(), profile: Vocabulary = .off, method: ContextMethod = .alternatives
    ) async throws
        -> Comparison
    {
        let output = SignalProcessor.process(pcm, settings)
        let scope = LabViewData(pcm, output, settings)
        try Task.checkCancellation()
        let start = ProcessInfo.processInfo.systemUptime
        let original: LocalResult
        if let reference { original = reference } else { original = try await LocalSpeech.recognize(pcm) }
        try Task.checkCancellation()
        var filtered: LocalResult?
        var failure: String?
        if settings.bypass || output.samples == pcm {
            filtered = original
        } else {
            do { filtered = try await LocalSpeech.recognize(output.samples) } catch is CancellationError {
                throw CancellationError()
            } catch { failure = error.localizedDescription }
        }
        try Task.checkCancellation()
        // Keep the control and contextual requests identical except for the
        // phrase list. Neither pass changes raw noise evidence.
        var trial: ContextTrial?
        // A raw steady-noise verdict can coexist with real filtered speech.
        // Show the comparison, while retaining the raw guard for selection.
        let eligible = !["Quiet", "Steady noise", "Too short"].contains(original.label)
        if profile != .off && !settings.bypass && (eligible || filtered?.text.isEmpty == false) {
            let hints = source.vocabulary(profile)
            switch method {
            case .alternatives: trial = try await ContextSpeech.rank(output.samples, hints: hints)
            case .dictation: trial = try await ContextSpeech.compare(output.samples, hints: hints)
            }
        }
        try Task.checkCancellation()
        return Comparison(
            input: original, filtered: filtered, failure: failure, scope: scope,
            asrMS: (ProcessInfo.processInfo.systemUptime - start) * 1000,
            source: source, requested: profile, method: method, trial: trial)
    }
}

final class AudioWorkbench: ObservableObject {
    @Published var preference: TranscriptChoice = .filtered
    var preferFiltered: Bool { preference != .raw }
    @Published var profile: Vocabulary = .auto {
        didSet {
            if profile != oldValue {
                if profile == .off && preference == .context { preference = .filtered }
                tune()
            }
        }
    }
    @Published var method: ContextMethod = .alternatives {
        didSet { if method != oldValue { tune() } }
    }
    @Published private(set) var dictationTotals: [Vocabulary: ContextTotals] = [:]
    @Published private(set) var totals: [Vocabulary: ContextTotals] = [:]
    func count(_ result: Comparison) {
        guard let trial = result.trial, trial.error == nil else { return }
        switch result.method {
        case .dictation: dictationTotals[result.activeVocabulary, default: ContextTotals()].accept(trial)
        case .alternatives: totals[result.activeVocabulary, default: ContextTotals()].accept(trial)
        }
    }
    @Published var settings = DSPOptions() { didSet { if settings != oldValue { tune() } } }
    var scope: LabViewData? { pair?.scope }
    @Published private(set) var pair: Comparison?
    @Published private(set) var stamp = ""
    @Published private(set) var frozen = false
    @Published private(set) var recalculating = false
    @Published private(set) var message = ""
    let live = LiveScope()
    private var held = [Int16]()
    private var newest: ([Int16], Comparison, String)?
    private var tweak: Task<Void, Never>?
    func reset() {
        live.reset()
        tweak?.cancel()
        tweak = nil
        held = []
        totals = [:]
        dictationTotals = [:]
        newest = nil
        pair = nil
        stamp = ""
        message = ""
        frozen = false
        recalculating = false
    }
    func feed(_ samples: [Int16], muted: Bool = false) {
        live.feed(samples, settings: settings, muted: muted)
    }
    func publish(_ pcm: [Int16], _ result: Comparison, _ label: String) {
        newest = (pcm, result, label)
        guard !frozen else { return }
        tweak?.cancel()
        recalculating = false
        held = pcm
        pair = result
        stamp = label
        message = ""
        if result.scope.options != settings || result.requested != profile || result.method != method {
            tune(hold: false)
        }
    }
    func toggleFreeze() {
        if frozen {
            frozen = false
            tweak?.cancel()
            recalculating = false
            // A window may finish with the old options during a slider edit.
            // Follow it immediately, then update its comparison without re-pinning.
            if let newest,
                newest.2 != stamp || newest.0 != held || pair?.scope.options != settings
                    || pair?.requested != profile || pair?.method != method
            {
                publish(newest.0, newest.1, newest.2)
            }
        } else if let pair {
            frozen = true
            if pair.scope.options != settings || pair.requested != profile || pair.method != method { tune() }
        }
    }
    private func tune(hold: Bool = true) {
        guard let pair, !held.isEmpty else { return }
        // Hold both timelines to the exact same samples while editing.
        if hold { frozen = true }
        recalculating = true
        message = ""
        tweak?.cancel()
        let pcm = held
        let opts = settings
        let chosenProfile = profile
        let chosenMethod = method
        tweak = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 260_000_000)
                let result = try await Comparison.evaluate(
                    pcm, opts, reference: pair.input, source: pair.source, profile: chosenProfile,
                    method: chosenMethod)
                guard let self, !Task.isCancelled else { return }
                self.pair = result
                self.recalculating = false
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.message = error.localizedDescription
                self.recalculating = false
            }
        }
    }
}
