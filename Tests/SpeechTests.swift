import XCTest

@testable import Ether

final class SpeechTests: XCTestCase {
    func testEvidence() {
        let quiet = Acoustics([Int16](repeating: 0, count: 48000))
        XCTAssertEqual(quiet.state(words: ""), "Quiet")
        var rng: UInt32 = 123
        let noise = Acoustics(
            (0..<48000).map { _ in
                rng = rng &* 1_664_525 &+ 1_013_904_223
                return Int16(Int(rng >> 20) - 2048)
            })
        XCTAssertEqual(noise.state(words: ""), "Steady noise")
        XCTAssertEqual(noise.state(words: "weather"), "Speech")
        XCTAssertEqual(noise.state(words: "", voice: true), "Possible speech")
        XCTAssertEqual(noise.state(words: "", ready: false), "Unavailable")
        let tone = Acoustics((0..<48000).map { Int16(sin(Double($0) * 0.32) * 1600) })
        XCTAssertEqual(tone.state(words: ""), "Uncertain")
        XCTAssertFalse(static_warning(continuousNoise: 10, dwell: 42, unmuted: true))
        XCTAssertFalse(static_warning(continuousNoise: 20, dwell: 20, unmuted: false))
        XCTAssertTrue(static_warning(continuousNoise: 15, dwell: 16, unmuted: true))
    }
    func testOnDevice() async throws {
        guard let dir = ProcessInfo.processInfo.environment["ETHER_AUDIO_TESTS"] else {
            throw XCTSkip("Supply local test files.")
        }
        for (name, label) in [
            ("reference", "Speech"), ("hiss", "Steady noise"), ("radio_noise", "Steady noise"),
            ("tone", "Uncertain"), ("silent", "Quiet"),
        ] {
            let samples = try LocalSpeech.read(URL(fileURLWithPath: dir).appendingPathComponent(name + ".wav"))
            let result = try await LocalSpeech.recognize(samples)
            print(
                "Fixture", name, result.label, result.stats.level, result.stats.variation, result.stats.flatness,
                result.text)
            XCTAssertEqual(result.label, label)
            if name == "reference" { XCTAssertTrue(result.text.lowercased().contains("weather")) }
        }
    }
}

extension SpeechTests {
    func testStaticNeedsOneContinuousEvent() {
        let start = Date(timeIntervalSince1970: 100)
        var run = NoiseRun()
        func noise(_ end: Double, _ label: String = "Steady noise", _ change: Double = 0) -> Bool {
            run.accept(
                event: start.addingTimeInterval(change), end: start.addingTimeInterval(end), duration: 5,
                label: label, dwell: 45)
        }
        XCTAssertFalse(noise(5))
        XCTAssertFalse(noise(10))
        XCTAssertTrue(noise(15))
        XCTAssertFalse(noise(20, "Speech"))
        XCTAssertFalse(noise(25))
        XCTAssertFalse(noise(30))
        XCTAssertFalse(noise(35, "Steady noise", 30))
        XCTAssertFalse(noise(40, "Steady noise", 30))
        XCTAssertFalse(noise(50, "Steady noise", 30))
        XCTAssertFalse(noise(55, "Quiet", 30))
        XCTAssertFalse(
            run.accept(
                event: nil, end: start.addingTimeInterval(80), duration: 25, label: "Steady noise", dwell: 70))
    }

    func testArchiveIsTimeAndEventScoped() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Archive(url: dir.appendingPathComponent("test.sqlite"))
        let start = Date(timeIntervalSince1970: 100)
        let result = LocalResult(text: "weather forecast", voice: true, stats: Acoustics([100, 101, 102]))
        let file = SoundReport(origin: "file", event: nil, end: start, offset: 0, analysis: result, warning: false)
        try db.save(file)
        XCTAssertTrue(try db.words().isEmpty)
        let note = SoundReport(
            origin: "Example", event: start, end: start.addingTimeInterval(5), offset: 0, analysis: result,
            warning: false)
        try db.save(note)
        XCTAssertEqual(try db.words(search: "WEATHER").first?.text, "weather forecast")
        XCTAssertTrue(try db.words(search: "unrelated").isEmpty)
        func frame(_ offset: Double, _ event: Date) throws -> Frame {
            var f = try Frame.parse(xml: "<ScannerInfo Mode=\"Scan Mode\"/>", at: start.addingTimeInterval(offset))
            f.eventStart = event
            return f
        }
        XCTAssertTrue(try db.words(frame: frame(4, start)).isEmpty)
        XCTAssertEqual(try db.words(frame: frame(5, start)).first?.label, "Speech")
        XCTAssertTrue(try db.words(frame: frame(7, start.addingTimeInterval(6))).isEmpty)
    }

    @MainActor func testFileQueueDoesNotJoinLiveHistory() async throws {
        guard let dir = ProcessInfo.processInfo.environment["ETHER_AUDIO_TESTS"] else {
            throw XCTSkip("Supply local test files.")
        }
        let session = Listening()
        session.openFile(URL(fileURLWithPath: dir).appendingPathComponent("reference.wav"))
        for _ in 0..<100 {
            if !session.working { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertFalse(session.working)
        XCTAssertTrue(session.issue.isEmpty, session.issue)
        XCTAssertFalse(session.active)
        XCTAssertNil(session.currentReport)
        XCTAssertTrue(session.reports.allSatisfy { $0.event == nil })
        XCTAssertTrue(session.reports.map { $0.analysis.text }.joined().lowercased().contains("weather"))
    }

    @MainActor func testFileWithShortNoiseTail() async throws {
        guard let dir = ProcessInfo.processInfo.environment["ETHER_AUDIO_TESTS"] else {
            throw XCTSkip("Supply local test files.")
        }
        let session = Listening()
        let url = URL(fileURLWithPath: dir).appendingPathComponent("radio_noise.wav")
        session.openFile(url)
        for _ in 0..<100 {
            if !session.working { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertFalse(session.working)
        XCTAssertTrue(session.issue.isEmpty, session.issue)
        XCTAssertEqual(session.latest?.analysis.label, "Steady noise")
        XCTAssertTrue(session.latest?.warning == false)
        let short = try await LocalSpeech.recognize(Array(LocalSpeech.read(url).suffix(10000)))
        XCTAssertEqual(short.label, "Too short")
        XCTAssertEqual(short.stats.duration, 0.625)
    }
}

extension SpeechTests {
    func testRadioSpeechWhenVoiceDetectorMisses() async throws {
        guard #available(macOS 26.0, *), let dir = ProcessInfo.processInfo.environment["ETHER_AUDIO_TESTS"] else {
            throw XCTSkip("Requires macOS 26 and speech fixtures")
        }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("reference.wav")
        let samples = try LocalSpeech.read(url).map { $0 / 20 }
        let first = LocalResult(text: "", voice: false, stats: Acoustics(samples))
        XCTAssertEqual(first.label, "Uncertain")
        let retry = try await LocalSpeech.retryIfNeeded(
            first, samples: samples, locale: Locale(identifier: "en_US"))
        XCTAssertTrue(retry.text.lowercased().contains("weather"))
        XCTAssertEqual(retry.stats.level, first.stats.level)
        // Use the same speech as a canary to prove the noise verdict never requests a retry.
        let noise = try LocalSpeech.read(URL(fileURLWithPath: dir).appendingPathComponent("radio_noise.wav"))
        let rejected = LocalResult(text: "", voice: false, stats: Acoustics(noise))
        XCTAssertEqual(rejected.label, "Steady noise")
        let kept = try await LocalSpeech.retryIfNeeded(
            rejected, samples: samples, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(kept.label, "Steady noise")
        XCTAssertTrue(kept.text.isEmpty)
    }
}
