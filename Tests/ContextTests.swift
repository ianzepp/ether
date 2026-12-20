import XCTest

@testable import Ether

final class ContextTests: XCTestCase {
    func testAutomaticProfile() throws {
        func profile(_ system: String, _ channel: String, _ frequency: String, department: String = "")
            -> RadioSource
        {
            let r = Reading(
                systemName: system, site: "", frequency: frequency, talkgroup: "", channel: channel,
                gate: "Unmute", mode: "Scan Mode", rssi: -80)
            return RadioSource(
                Frame(
                    time: Date(), reading: r, kind: "", department: department, status: "", bars: nil, volume: "",
                    squelch: "", held: false))
        }
        let weather = profile("National Weather Service - USA", "Weather Radio 162.400", "162.400000")
        XCTAssertEqual(weather.profile, .weather)
        XCTAssertTrue(weather.vocabulary(.auto).contains("Weather Radio"))
        XCTAssertTrue(weather.vocabulary(.auto).contains("Swannanoa"))
        XCTAssertFalse(weather.vocabulary(.auto).contains { $0.contains("162.") })
        XCTAssertEqual(profile("", "", "162.550000").profile, .weather)
        XCTAssertEqual(profile("Buncombe", "Spivey", "224.60", department: "Amateur Radio").profile, .amateur)
        XCTAssertEqual(profile("North Carolina VIPER", "", "852.5").profile, .regional)
        XCTAssertEqual(RadioSource().profile, .general)
        XCTAssertFalse(RadioSource().vocabulary(.auto).contains("Buncombe"))
        XCTAssertTrue(weather.vocabulary(.off).isEmpty)
        for option in Vocabulary.allCases {
            let words = weather.vocabulary(option)
            XCTAssertLessThanOrEqual(words.count, 100)
            XCTAssertEqual(Set(words.map { $0.lowercased() }).count, words.count)
        }
    }
    func testWeatherBenchmark() async throws {
        guard let path = ProcessInfo.processInfo.environment["ETHER_CONTEXT_TESTS"] else {
            throw XCTSkip("Requires synthetic weather benchmark")
        }
        let folder = URL(fileURLWithPath: path)
        let cases = try JSONDecoder().decode(
            [[String: String]].self, from: Data(contentsOf: folder.appendingPathComponent("cases.json")))
        let file = folder.appendingPathComponent("results.jsonl")
        try Data().write(to: file)
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        for (i, item) in cases.enumerated() {
            let input = try LocalSpeech.read(folder.appendingPathComponent(item["file"]!))
            let filtered = SignalProcessor.process(input, DSPOptions()).samples
            var row = item
            let source = RadioSource()
            do {
                let baseline = try await LocalSpeech.recognize(filtered)
                row["filtered"] = baseline.text
            } catch { row["filteredError"] = error.localizedDescription }
            let result = try await ContextSpeech.compare(
                filtered, hints: source.vocabulary(.weather), reverse: (i / 2 + i % 2) % 2 == 1)
            if let issue = result.error { row["error"] = issue }
            row["ms"] = String(result.elapsedMS)
            row["plain"] = result.plain
            row["context"] = result.biased
            row["first"] = (i / 2 + i % 2) % 2 == 1 ? "context" : "plain"
            try writer.write(contentsOf: JSONEncoder().encode(row))
            try writer.write(contentsOf: Data([10]))
            if i == 0 {
                XCTAssertNil(result.error)
                XCTAssertFalse(result.biased.isEmpty)
            }
        }
    }
}

extension ContextTests {
    func testPreferenceAndControl() async throws {
        let raw = LocalResult(text: "raw text", voice: true, stats: Acoustics([100, 101, 102]))
        let filtered = LocalResult(text: "clean text", voice: true, stats: raw.stats)
        let x = [Int16](repeating: 0, count: 8000)
        let options = DSPOptions()
        let scope = LabViewData(x, SignalProcessor.process(x, options), options)
        var pair = Comparison(input: raw, filtered: filtered, failure: nil, scope: scope, asrMS: 5)
        pair.requested = .weather
        pair.trial = ContextTrial(plain: "Expected", biased: "Weather forecast", error: nil, elapsedMS: 10)
        XCTAssertEqual(pair.transcript(.filtered).text, "clean text")
        XCTAssertEqual(pair.transcript(.context).text, "Weather forecast")
        XCTAssertEqual(pair.transcript(.raw).text, "raw text")
        XCTAssertEqual(pair.transcript(.context).stats.level, raw.stats.level)
        let lab = AudioWorkbench()
        lab.count(pair)
        XCTAssertEqual(lab.totals[.weather]?.changed, 1)
        pair.trial = ContextTrial(plain: "Cloudy.", biased: "cloudy", error: nil, elapsedMS: 10)
        lab.count(pair)
        XCTAssertEqual(lab.totals[.weather]?.changed, 1)
        XCTAssertEqual(lab.totals[.weather]?.count, 2)
        pair.trial = ContextTrial(plain: "", biased: "", error: "No local model", elapsedMS: 0)
        lab.count(pair)
        XCTAssertEqual(lab.totals[.weather]?.count, 2)
        XCTAssertEqual(pair.transcript(.context).text, "clean text")
        lab.reset()
        XCTAssertTrue(lab.totals.isEmpty)
    }
    func testContextIsNotAppliedToSilenceOrBypass() async throws {
        let quiet = [Int16](repeating: 0, count: 16000)
        let pair = try await Comparison.evaluate(quiet, DSPOptions(), profile: .weather)
        XCTAssertNil(pair.trial)
        XCTAssertEqual(pair.transcript(.context).label, "Quiet")
        var opts = DSPOptions()
        opts.enabled = false
        let result = try await Comparison.evaluate(quiet, opts, profile: .weather)
        XCTAssertNil(result.trial)
    }
    func testSameWeatherProfileAsBenchmark() throws {
        let f = try Frame.parse(
            xml: """
                <ScannerInfo Mode="Scan Mode"><System Name="National Weather Service - USA"/><Department Name="Weather Radio"/>
                <ConvFrequency Name="Weather Radio 162.400" Freq="162.400000MHz"/><Property Mute="Unmute"/></ScannerInfo>
                """)
        let live = RadioSource(f)
        XCTAssertEqual(live.profile, .weather)
        XCTAssertEqual(Set(live.vocabulary(.auto)), Set(RadioSource().vocabulary(.weather)))
    }
}

extension ContextTests {
    func testSpeechAlternativesBenchmark() async throws {
        guard let path = ProcessInfo.processInfo.environment["ETHER_CONTEXT_TESTS"] else {
            throw XCTSkip("Requires synthetic weather benchmark")
        }
        let folder = URL(fileURLWithPath: path)
        let cases = try JSONDecoder().decode(
            [[String: String]].self, from: Data(contentsOf: folder.appendingPathComponent("cases.json")))
        let file = folder.appendingPathComponent("alternatives.jsonl")
        try Data().write(to: file)
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        for (i, item) in cases.enumerated() {
            let input = try LocalSpeech.read(folder.appendingPathComponent(item["file"]!))
            let filtered = SignalProcessor.process(input, DSPOptions()).samples
            let alt = try await ContextSpeech.rank(filtered, hints: RadioSource().vocabulary(.weather))
            var row = item
            if let issue = alt.error { row["error"] = issue }
            row["ms"] = String(alt.elapsedMS)
            row["top"] = alt.plain
            row["ranked"] = alt.biased
            try writer.write(contentsOf: JSONEncoder().encode(row))
            try writer.write(contentsOf: Data([10]))
            if i == 0 {
                XCTAssertNil(alt.error)
                XCTAssertFalse(alt.plain.isEmpty)
            }
        }
    }
}

extension ContextTests {
    func testRankingIsConstrainedToOfferedWords() {
        let rank = PhraseRanker(hints: ["Asheville", "highs in", "sunny", "lows", "north", "55", "seven"])
        XCTAssertEqual(
            rank.select(" Nashville", ["Nashville", "Asheville"], before: "In", after: " it was"), " Asheville")
        XCTAssertEqual(rank.select(" Nashville", ["Nashville"], before: "In", after: " it was"), " Nashville")
        XCTAssertEqual(rank.select(" pies", ["highs"], before: "Clear,", after: " in the upper"), " highs")
        XCTAssertEqual(rank.select(" 45", ["55"], before: "", after: ""), " 45")
        XCTAssertEqual(rank.select("three", ["seven"], before: "", after: ""), "three")
        XCTAssertEqual(rank.select("south", ["north"], before: "", after: ""), "south")
        XCTAssertEqual(rank.select("lows", ["sunny"], before: "", after: ""), "lows")
    }
    func testLiveComparisonHasBothCandidates() async throws {
        guard let dir = ProcessInfo.processInfo.environment["ETHER_AUDIO_TESTS"] else {
            throw XCTSkip("Supply local test files.")
        }
        let samples = try LocalSpeech.read(URL(fileURLWithPath: dir).appendingPathComponent("reference.wav"))
        for engine in [ContextMethod.alternatives, .dictation] {
            let comparison = try await Comparison.evaluate(
                samples, DSPOptions(), profile: .weather, method: engine)
            let trial = try XCTUnwrap(comparison.trial)
            XCTAssertNil(trial.error)
            XCTAssertFalse(trial.empty)
            XCTAssertEqual(comparison.selected(.context), .context)
            XCTAssertTrue(comparison.transcript(.context).text.lowercased().contains("weather"))
        }
    }
}
