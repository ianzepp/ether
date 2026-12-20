import AVFoundation
import Foundation
import Speech

enum Vocabulary: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case weather = "Weather"
    case amateur = "Amateur"
    case regional = "Regional"
    case general = "General"
    case off = "Off"
    var id: String { rawValue }

    var phrases: [String] {
        let radio = [
            "radio", "transmission", "channel", "frequency", "repeater", "megahertz", "kilohertz", "stand by",
            "copy", "over",
        ]
        // Place references are words, never an assertion about the speaker's location.
        let local = [
            "Asheville", "Buncombe", "Hendersonville", "Swannanoa", "Weaverville", "Pisgah", "Blue Ridge",
            "Black Mountain", "French Broad", "Waynesville", "Brevard", "Haywood", "Yancey", "Madison", "McDowell",
            "Transylvania", "Polk", "Rutherford", "Mitchell", "Tryon", "Chimney Rock", "Bearwallow",
            "Mount Mitchell",
            "Greenville", "Spartanburg", "Balsam", "Watauga", "Appalachians", "North Carolina", "South Carolina",
        ]
        switch self {
        case .weather:
            return local + [
                "NOAA", "Weather Radio", "National Weather Service", "forecast", "weather conditions", "highs",
                "lows",
                "highs in", "lows in", "upper", "lower", "overnight", "mostly cloudy", "partly cloudy",
                "mostly sunny", "partly sunny",
                "sunny", "clear", "overcast", "precipitation", "showers", "thunderstorms", "freezing rain",
                "flash flood",
                "advisory", "warning", "wind chill", "heat index", "dew point", "relative humidity",
                "barometric pressure",
                "visibility", "wind gusts", "light winds", "northwest", "southwest", "northeast", "southeast",
                "miles per hour",
                "degrees", "Fahrenheit", "below normal", "above normal", "record high", "record low",
                "degree days", "sunrise",
                "sunset", "temperature", "rainfall", "snowfall", "inches", "percent", "regional airport",
                "mountains", "foothills",
            ]
        case .amateur:
            return radio + local + [
                "call sign", "amateur radio", "portable", "mobile", "net control", "check in",
                "signal report", "standing by", "simplex", "duplex", "antenna", "squelch", "radio check", "CQ",
                "QSL", "QTH", "QSO",
                "alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliett",
                "kilo", "lima", "mike",
                "november", "oscar", "papa", "quebec", "romeo", "sierra", "tango", "uniform", "victor", "whiskey",
                "x-ray", "yankee", "zulu",
            ]
        case .regional:
            return radio + local + [
                "dispatch", "county", "highway", "interstate", "station", "en route", "on scene", "clear",
                "rescue",
            ]
        case .general: return radio
        case .auto, .off: return []
        }
    }
}

struct RadioSource: Equatable {
    let profile: Vocabulary
    let labels: [String]
    init(_ frame: Frame? = nil) {
        guard let frame else {
            profile = .general
            labels = []
            return
        }
        let r = frame.reading
        let khz = Int(((Double(r.frequency) ?? 0) * 1000).rounded())
        let name = radio_profile(
            systemName: r.systemName.lowercased(), department: frame.department.lowercased(),
            channel: r.channel.lowercased(), mode: r.mode.lowercased(), khz: khz)
        profile = Vocabulary(rawValue: name) ?? .general
        labels = [r.site, r.channel, frame.department, r.systemName].map { value in
            value.split(whereSeparator: { $0.isWhitespace }).filter {
                !$0.contains(where: { $0.isNumber }) && $0.contains(where: { $0.isLetter })
            }.joined(separator: " ")
        }.filter { !$0.isEmpty && $0.count <= 40 && $0.split(separator: " ").count <= 3 }
    }
    func vocabulary(_ override: Vocabulary) -> [String] {
        if override == .off { return [] }
        let active = override == .auto ? profile : override
        var seen = Set<String>()
        return Array((labels + active.phrases).filter { seen.insert($0.lowercased()).inserted }.prefix(100))
    }
}

struct ContextTrial {
    let plain: String
    let biased: String
    let error: String?
    let elapsedMS: Double
    static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    var empty: Bool { plain.isEmpty && biased.isEmpty }
    var changed: Bool { Self.tokens(plain) != Self.tokens(biased) }
}

enum ContextSpeech {
    static func compare(_ samples: [Int16], hints: [String], reverse: Bool = false) async throws -> ContextTrial {
        let start = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Double { (ProcessInfo.processInfo.systemUptime - start) * 1000 }
        do {
            guard #available(macOS 26.0, *) else { throw RadioError("Requires macOS 26.") }
            guard
                let locale = await DictationTranscriber.installedLocales.first(where: {
                    $0.identifier.replacingOccurrences(of: "-", with: "_") == "en_US"
                })
            else {
                throw RadioError("US English Dictation model is not installed.")
            }
            let a = try await transcribe(samples, locale: locale, hints: reverse ? hints : [])
            try Task.checkCancellation()
            let b = try await transcribe(samples, locale: locale, hints: reverse ? [] : hints)
            return ContextTrial(plain: reverse ? b : a, biased: reverse ? a : b, error: nil, elapsedMS: elapsed())
        } catch {
            try Task.checkCancellation()
            return ContextTrial(plain: "", biased: "", error: error.localizedDescription, elapsedMS: elapsed())
        }
    }

    @available(macOS 26.0, *)
    private static func transcribe(_ samples: [Int16], locale: Locale, hints: [String]) async throws -> String {
        try Task.checkCancellation()
        let transcriber = DictationTranscriber(locale: locale, preset: .longDictation)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let context = AnalysisContext()
        context.contextualStrings = [.general: hints]
        try await analyzer.setContext(context)
        let stream = try pcmStream(samples)
        let results = Task { () throws -> String in
            var parts = [String]()
            for try await part in transcriber.results where part.isFinal {
                let words = String(part.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if !words.isEmpty { parts.append(words) }
            }
            return parts.joined(separator: " ")
        }
        do {
            guard let end = try await analyzer.analyzeSequence(stream) else {
                throw RadioError("No dictation audio.")
            }
            try await analyzer.finalizeAndFinish(through: end)
            let text = try await results.value
            try Task.checkCancellation()
            return text
        } catch {
            results.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
}

struct ContextTotals {
    var count = 0
    var changed = 0
    var elapsed = 0.0
    mutating func accept(_ trial: ContextTrial) {
        guard trial.error == nil, !trial.empty else { return }
        count += 1
        if trial.changed { changed += 1 }
        elapsed += trial.elapsedMS
    }
}

enum ContextMethod: String, CaseIterable {
    case alternatives = "Speech"
    case dictation = "Dictation"
}

struct PhraseRanker {
    let phrases: Set<String>
    static let numbers = Set(
        "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred thousand million minus negative above below north south east west"
            .split(separator: " ").map(String.init))
    init(hints: [String]) {
        phrases = Set(hints.map { ContextTrial.tokens($0).joined(separator: " ") })
    }
    // Choose only entire alternatives returned by Apple, preserving digits,
    // explicit number words and direction. Never synthesize missing words.
    func select(_ original: String, _ options: [String], before: String, after: String) -> String {
        let source = ContextTrial.tokens(original)
        guard !source.isEmpty else { return original }
        func protected(_ words: [String]) -> [String] {
            words.filter { Self.numbers.contains($0) || $0.contains(where: { $0.isNumber }) }
        }
        let previous = Array(ContextTrial.tokens(before).suffix(2))
        let next = Array(ContextTrial.tokens(after).prefix(2))
        func score(_ words: [String]) -> Int {
            let all = previous + words + next
            var best = 0
            for i in 0..<(previous.count + words.count) {
                for length in 1...min(3, all.count - i) where i + length > previous.count {
                    if phrases.contains(all[i..<(i + length)].joined(separator: " ")) {
                        best = max(best, length)
                    }
                }
            }
            return best
        }
        var result = original
        var highest = score(source)
        let locked = protected(source)
        for alternative in options {
            let words = ContextTrial.tokens(alternative)
            guard !words.isEmpty, words != source, abs(words.count - source.count) <= 1,
                protected(words) == locked
            else { continue }
            let value = score(words)
            guard value > highest else { continue }
            // An alternative can split a word, so respect the top candidate's
            // boundary whitespace when concatenating adjacent result ranges.
            let trimmed = alternative.trimmingCharacters(in: .whitespacesAndNewlines)
            result =
                (original.first?.isWhitespace == true ? " " : "") + trimmed
                + (original.last?.isWhitespace == true ? " " : "")
            highest = value
        }
        return result
    }
}

extension ContextSpeech {
    @available(macOS 26.0, *)
    static func pcmStream(_ samples: [Int16]) throws -> AsyncStream<AnalyzerInput> {
        let capacity = max(samples.count, Acoustics.rate * 3)
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity)),
            let target = buffer.int16ChannelData?[0]
        else { throw RadioError("Cannot prepare dictation input.") }
        buffer.frameLength = AVAudioFrameCount(capacity)
        target.update(repeating: 0, count: capacity)
        samples.withUnsafeBufferPointer { src in
            if let ptr = src.baseAddress { target.update(from: ptr, count: src.count) }
        }
        let stream = AsyncStream<AnalyzerInput>.makeStream()
        stream.continuation.yield(AnalyzerInput(buffer: buffer))
        stream.continuation.finish()
        return stream.stream
    }

    static func rank(_ samples: [Int16], hints: [String]) async throws -> ContextTrial {
        let start = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Double { (ProcessInfo.processInfo.systemUptime - start) * 1000 }
        guard #available(macOS 26.0, *) else {
            return ContextTrial(plain: "", biased: "", error: "Requires macOS 26.", elapsedMS: 0)
        }
        let module = SpeechTranscriber(locale: Locale(identifier: "en_US"), preset: .transcriptionWithAlternatives)
        let engine = SpeechAnalyzer(modules: [module])
        let task = Task { () throws -> [(String, [String])] in
            var pieces = [(String, [String])]()
            for try await part in module.results where part.isFinal {
                pieces.append((String(part.text.characters), part.alternatives.map { String($0.characters) }))
            }
            return pieces
        }
        do {
            try Task.checkCancellation()
            let stream = try pcmStream(samples)
            if let end = try await engine.analyzeSequence(stream) {
                try await engine.finalizeAndFinish(through: end)
            } else {
                throw RadioError("Empty recognition input.")
            }
            let pieces = try await task.value
            try Task.checkCancellation()
            let ranker = PhraseRanker(hints: hints)
            var base = ""
            var ranked = ""
            for (i, part) in pieces.enumerated() {
                let before = pieces[max(0, i - 2)..<i].map { $0.0 }.joined()
                let after = pieces[(i + 1)..<min(pieces.count, i + 3)].map { $0.0 }.joined()
                base += part.0
                ranked += ranker.select(part.0, part.1, before: before, after: after)
            }
            return ContextTrial(
                plain: base.trimmingCharacters(in: .whitespacesAndNewlines),
                biased: ranked.trimmingCharacters(in: .whitespacesAndNewlines), error: nil, elapsedMS: elapsed())
        } catch {
            task.cancel()
            await engine.cancelAndFinishNow()
            try Task.checkCancellation()
            return ContextTrial(plain: "", biased: "", error: error.localizedDescription, elapsedMS: elapsed())
        }
    }
}
