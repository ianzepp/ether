import AVFoundation
import Speech

/// A short, mono, signed PCM window. All analysis is local.
struct Acoustics {
    let duration: Double
    let level: Double
    let variation: Double
    let flatness: Double
    let envelope: [Float]
    static let rate = 16000
    static let window = rate * 5

    // Compare frame energy changes and spectral flatness inside the narrow
    // voice band. A steady tone has low flatness, unlike broadband hiss.
    init(_ samples: [Int16]) {
        duration = Double(samples.count) / Double(Self.rate)
        let n = 480
        let hann = (0..<n).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n - 1)) }
        let frequencies = stride(from: 360, through: 2900, by: 80).map {
            2 * cos(2 * Double.pi * Double($0) / 16000)
        }
        var spectrum = [Double](repeating: 0, count: frequencies.count)
        var levels = [Double]()
        var power = 0.0
        for offset in stride(from: 0, to: samples.count, by: n) {
            let count = min(n, samples.count - offset)
            let frame = samples[offset..<(offset + count)].map { Double($0) / 32768.0 }
            let energy = frame.reduce(0.0) { $0 + $1 * $1 }
            power += energy
            if count < n / 2 { continue }
            levels.append(10 * log10(max(1e-12, energy / Double(count))))
            let tapered = zip(frame, hann).map(*)
            for (i, c) in frequencies.enumerated() {
                var a = 0.0
                var b = 0.0
                for x in tapered {
                    let next = x + c * a - b
                    b = a
                    a = next
                }
                spectrum[i] += max(0, a * a + b * b - c * a * b)
            }
        }
        let len = Double(max(1, levels.count))
        let mean = levels.reduce(0, +) / len
        variation = sqrt(levels.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / len)
        level = 10 * log10(max(1e-12, power / Double(max(1, samples.count))))
        let avg = spectrum.reduce(0, +) / Double(spectrum.count)
        flatness =
            avg > 1e-9 ? exp(spectrum.reduce(0) { $0 + log(max(1e-18, $1)) } / Double(spectrum.count)) / avg : 0
        envelope = levels.map { Float(max(0, min(1, ($0 + 63) / 63))) }
    }
    func state(words: String, voice: Bool = false, ready: Bool = true) -> String {
        acoustic_state(
            duration: duration, level: level, variation: variation, flatness: flatness,
            words: !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, voice: voice, ready: ready)
    }
}

struct LocalResult {
    let text: String
    let voice: Bool
    let stats: Acoustics
    var label: String { stats.state(words: text, voice: voice) }
}

enum LocalSpeech {
    static func recognize(_ samples: [Int16]) async throws -> LocalResult {
        guard #available(macOS 26.0, *) else {
            throw RadioError("Local speech analysis requires macOS 26 or later.")
        }
        guard !samples.isEmpty else { throw RadioError("No audio samples.") }
        let stats = Acoustics(samples)
        guard SpeechTranscriber.isAvailable,
            let locale = await SpeechTranscriber.installedLocales.first(where: {
                $0.identifier.replacingOccurrences(of: "-", with: "_") == "en_US"
            })
        else { throw RadioError("Install the US English speech model on this Mac to analyze speech.") }
        try Task.checkCancellation()
        if stats.level < -65 { return LocalResult(text: "", voice: false, stats: stats) }
        let first = try await pass(samples, locale: locale, stats: stats, gated: true)
        // On a real SDS100 weather broadcast, Apple's detector rejected clear
        // speech that SpeechTranscriber decoded from the same PCM alone.
        return try await retryIfNeeded(first, samples: samples, locale: locale)
    }

    @available(macOS 26.0, *)
    static func retryIfNeeded(_ first: LocalResult, samples: [Int16], locale: Locale) async throws -> LocalResult {
        guard first.text.isEmpty, first.stats.duration >= 1,
            first.label == "Possible speech" || (first.label == "Uncertain" && first.stats.variation > 0.75)
        else { return first }
        try Task.checkCancellation()
        let second = try await pass(samples, locale: locale, stats: first.stats, gated: false)
        return LocalResult(text: second.text, voice: first.voice, stats: first.stats)
    }

    @available(macOS 26.0, *)
    private static func pass(_ samples: [Int16], locale: Locale, stats: Acoustics, gated: Bool) async throws
        -> LocalResult
    {
        // A short tail may be rejected by SpeechAnalyzer before producing
        // any results. Pad only the recognition buffer, never the level metrics.
        let capacity = max(3 * Acoustics.rate, samples.count)
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let detector = SpeechDetector(detectionOptions: .init(sensitivityLevel: .medium), reportResults: true)
        let modules: [any SpeechModule] = gated ? [detector, transcriber] : [transcriber]
        let analyzer = SpeechAnalyzer(modules: modules)
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity)),
            let ptr = buffer.int16ChannelData?[0]
        else { throw RadioError("Cannot prepare speech buffer.") }
        buffer.frameLength = AVAudioFrameCount(capacity)
        ptr.update(repeating: 0, count: capacity)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { ptr.update(from: base, count: samples.count) }
        }
        let stream = AsyncStream<AnalyzerInput>.makeStream()
        stream.continuation.yield(AnalyzerInput(buffer: buffer))
        stream.continuation.finish()
        let textTask = Task { () throws -> String in
            var text = ""
            for try await result in transcriber.results {
                if result.isFinal { text += String(result.text.characters) }
            }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let detectorTask = Task { () throws -> Bool in
            guard gated else { return false }
            var speech = false
            for try await result in detector.results {
                if result.speechDetected { speech = true }
            }
            return speech
        }
        do {
            guard let end = try await analyzer.analyzeSequence(stream.stream) else {
                throw RadioError("Speech recognizer received no audio.")
            }
            try await analyzer.finalizeAndFinish(through: end)
            let result = try await LocalResult(text: textTask.value, voice: detectorTask.value, stats: stats)
            try Task.checkCancellation()
            return result
        } catch {
            textTask.cancel()
            detectorTask.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    /// Adapted from Dictate's AVAudioConverter path. The source is a bounded
    /// user-selected file. Conversion never opens a recording device.
    static func read(_ url: URL) throws -> [Int16] {
        let file = try AVAudioFile(forReading: url)
        let source = file.processingFormat
        guard file.length > 0, source.sampleRate > 0, Double(file.length) / source.sampleRate <= 600 else {
            throw RadioError("Choose a nonempty audio file up to 10 minutes.")
        }
        guard
            let mono = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: source, to: mono),
            let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 8192),
            let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 4096)
        else {
            throw RadioError("Unsupported audio format.")
        }
        var pcm = [Int16]()
        var readError: Error?
        while pcm.count < 16000 * 600 + 4096 {
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { count, state in
                let remaining = file.length - file.framePosition
                guard remaining > 0 else {
                    state.pointee = .endOfStream
                    return nil
                }
                let size = min(Int64(count), Int64(input.frameCapacity), remaining)
                do { try file.read(into: input, frameCount: AVAudioFrameCount(size)) } catch {
                    readError = error
                    state.pointee = .endOfStream
                    return nil
                }
                if input.frameLength == 0 {
                    state.pointee = .endOfStream
                    return nil
                }
                state.pointee = .haveData
                return input
            }
            if let readError { throw readError }
            if let error { throw error }
            if let ptr = output.int16ChannelData?[0], output.frameLength > 0 {
                pcm.append(contentsOf: UnsafeBufferPointer(start: ptr, count: Int(output.frameLength)))
            }
            if status == .endOfStream { break }
            if status == .error || output.frameLength == 0 { throw RadioError("Audio conversion stopped.") }
        }
        guard !pcm.isEmpty else { throw RadioError("This file contains no readable audio.") }
        return pcm
    }
}
