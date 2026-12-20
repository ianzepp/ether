import XCTest

@testable import Ether

final class HubTests: XCTestCase {
    // This integration test is opt-in to avoid opening a device during normal builds.
    @MainActor
    func testLiveReader() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ETHER_LIVE_TEST"] == "1")
        let monitor = Monitor()
        monitor.start()
        defer { monitor.pause() }
        for _ in 0..<60 {
            if monitor.phase == .live || monitor.phase == .waiting { break }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        guard monitor.phase == .live else {
            XCTFail(monitor.message)
            return
        }
        XCTAssertFalse(monitor.firmware.isEmpty)
        XCTAssertTrue(monitor.port.hasPrefix("/dev/ttyACM"))
        let first = monitor.history.totals.observations
        // Span the remote heartbeat lease.
        for _ in 0..<18 {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            guard monitor.phase == .live else {
                XCTFail(monitor.message)
                return
            }
        }
        let count = monitor.history.totals.observations - first
        print(
            "Live read-only sample: \(count) frames in 18 seconds, \(monitor.history.sites.count) sites, \(monitor.history.frequencies.count) distinct frequencies."
        )
        XCTAssertGreaterThan(count, 30)
        monitor.pause()
        let stopped = monitor.history.totals.observations
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertNil(monitor.history.current)
        XCTAssertEqual(monitor.history.totals.observations, stopped)
    }
}
