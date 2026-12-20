import XCTest

@testable import Ether

final class LineInTests: XCTestCase {
    func testSplitSamplesAndPacketBoundaries() {
        let expected = (0..<1600).map { Int16($0 - 800) }
        var bytes = expected.withUnsafeBytes { Data($0) }
        var input = LineSamples()
        XCTAssertTrue(input.append(bytes.prefix(799)).isEmpty)
        bytes.removeFirst(799)
        XCTAssertEqual(input.append(bytes.prefix(802)), [Array(expected.prefix(800))])
        bytes.removeFirst(802)
        XCTAssertEqual(input.append(bytes), [Array(expected.suffix(800))])
    }

    @MainActor func testDedicatedHubCapture() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ETHER_LINEIN_TEST"] == "1")
        let link = HubTransport()
        var samples = 0
        var packets = 0
        var ended: String?
        try link.startLineIn(
            onSamples: { chunk in
                XCTAssertEqual(chunk.count, 800)
                samples += chunk.count
                packets += 1
            }, onEnd: { message in ended = message })
        defer { link.stop() }
        for tick in 0..<15 {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            if let ended {
                XCTFail(ended)
                return
            }
            if tick % 2 == 0 { try link.heartbeat() }
        }
        print("Verified Hub audio stream over 15 seconds:", samples, "mono samples,", packets, "packets")
        XCTAssertGreaterThan(samples, 16000 * 12)
        XCTAssertLessThan(samples, 16000 * 16)
    }
}

private final class TestLine: LineInputTransport {
    var accept: (([Int16]) -> Void)?
    var stopped = false
    func startLineIn(onSamples: @escaping ([Int16]) -> Void, onEnd: @escaping (String) -> Void) throws {
        accept = onSamples
    }
    func heartbeat() throws {}
    func stop() { stopped = true }
}

extension LineInTests {
    @MainActor
    func testNoSerialMode() async throws {
        let m = Monitor()
        m.start(disconnected: true)
        XCTAssertEqual(m.phase, .paused)
        XCTAssertNil(m.nextAttempt)
        XCTAssertNil(m.history.current)
        let fake = TestLine()
        let audio = Listening { fake }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Archive(url: dir.appendingPathComponent("test.sqlite"))
        audio.archive = db
        audio.saveText = true
        audio.startHub(standalone: true)
        XCTAssertTrue(audio.audioOnly)
        let silence = [Int16](repeating: 0, count: 800)
        for _ in 0..<100 { fake.accept?(silence) }
        for _ in 0..<50 {
            if !audio.working { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(audio.currentReport?.analysis.label, "Quiet", audio.issue)
        XCTAssertNil(audio.currentReport?.event)
        XCTAssertTrue(try db.words().isEmpty)
        XCTAssertNil(db.first)
        audio.stop()
        XCTAssertTrue(fake.stopped)
        XCTAssertFalse(audio.active)
        XCTAssertFalse(audio.audioOnly)
    }
}

extension LineInTests {
    func testSpeakerHeadroom() {
        XCTAssertEqual(Speaker.monitorSample(0), 0)
        XCTAssertEqual(Speaker.monitorSample(800), -Speaker.monitorSample(-800), accuracy: 1e-6)
        XCTAssertGreaterThan(Speaker.monitorSample(100), 0.03)
        XCTAssertLessThanOrEqual(abs(Speaker.monitorSample(.min)), 1)
        XCTAssertLessThanOrEqual(abs(Speaker.monitorSample(.max)), 1)
    }
}

extension LineInTests {
    func testLiveMonitorAcrossPacketBoundaries() {
        for hz in [50.0, 60, 72, 100, 120, 375, 1000] {
            let sample = (0..<32000).map { Int16(2000 * sin(2.0 * Double.pi * Double($0) * hz / 16000)) }
            var continuous = MonitorFilter()
            let reference = continuous.process(sample, enabled: true)
            var packets = MonitorFilter()
            var result = [Double]()
            for i in stride(from: 0, to: sample.count, by: 800) {
                result += packets.process(Array(sample[i..<i + 800]), enabled: true)
            }
            XCTAssertEqual(reference, result)
            let power = result.suffix(16000).reduce(0.0) { $0 + $1 * $1 } / 16000
            let gain = 10 * log10(power / 2000000.0)
            print("Hum cut", hz, gain)
            if hz == 1000 { XCTAssertLessThan(abs(gain), 0.1) } else { XCTAssertLessThan(gain, -20) }
            let raw = packets.process(sample, enabled: false)
            XCTAssertEqual(Array(raw.suffix(800)), sample.suffix(800).map { Double($0) })
        }
    }
}
