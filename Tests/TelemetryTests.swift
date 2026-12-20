import XCTest

@testable import Ether

final class TelemetryTests: XCTestCase {
    private func frame(
        _ time: Double = 0, frequency: String = "851.250000", gate: String = "Mute",
        rssi: Int = -91, site: String = "Ridge", group: String = "---"
    ) throws -> Frame {
        let xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <ScannerInfo Mode="Trunk Scan">
              <System Name="Example &amp; Co" SystemType="P25 Trunk" Hold="On"/>
              <Department Name="Test"/>
              <TGID TGID="TGID: \(group)"/>
              <Site Name="\(site)"/>
              <SiteFrequency Freq=" \(frequency)MHz"/>
              <Property VOL="4" SQL="5" Sig="3" P25Status="None" Mute="\(gate)" Rssi="\(rssi)"/>
            </ScannerInfo>
            """
        return try Frame.parse(xml: xml, at: Date(timeIntervalSince1970: time))
    }

    func testTrunkMetadata() throws {
        let sample = try frame()
        XCTAssertEqual(sample.reading.frequency, "851.250000")
        XCTAssertEqual(sample.reading.systemName, "Example & Co")
        XCTAssertEqual(sample.reading.talkgroup, "")
        XCTAssertTrue(sample.held)
        XCTAssertEqual(sample.kind, "P25 Trunk")
        XCTAssertEqual(sample.gateLabel, "Muted")
        XCTAssertEqual(sample.bars, 3)
        XCTAssertEqual(sample.squelch, "5")
        XCTAssertEqual(try frame(group: "101").reading.talkgroup, "101")
        XCTAssertEqual(try frame(gate: "").gateLabel, "Unknown")
    }

    func testConventionalAndAbsentFields() throws {
        let sample = try Frame.parse(
            xml: """
                <ScannerInfo Mode="Conventional Scan"><ConvFrequency Name="Demo" Freq=" 145.1000MHz"/>
                <Property Mute="Unmute"/></ScannerInfo>
                """)
        XCTAssertTrue(sample.receiving)
        XCTAssertEqual(sample.reading.frequency, "145.100000")
        XCTAssertEqual(sample.detail, "Demo")
        XCTAssertFalse(valid_signal(dbm: sample.reading.rssi))
        XCTAssertThrowsError(try Frame.parse(xml: "<Other/>"))
        XCTAssertEqual(try frame(frequency: "NaN").reading.frequency, "")
    }

    func testWeatherChannelFeedsUnmuteWindow() throws {
        let sample = try Frame.parse(
            xml: """
                <ScannerInfo Mode="Weather"><WxMode Mode="Monitor Weather"/>
                <WxChannel Freq=" 162.5500MHz"/><Property Mute="Unmute" Rssi="-71"/></ScannerInfo>
                """)
        XCTAssertEqual(sample.reading.frequency, "162.550000")
        XCTAssertEqual(sample.reading.channel, "Weather radio")
        XCTAssertTrue(sample.receiving)
    }

    func testGapAndUnmuteBoundaries() throws {
        var h = History()
        h.accept(try frame())
        h.accept(try frame(0.4, rssi: -70))
        XCTAssertEqual(h.events.count, 1)
        XCTAssertEqual(h.events.first?.peak, -70)
        h.accept(try frame(0.8, gate: "Unmute", group: "42"))
        h.accept(try frame(1.2, gate: "Unmute", group: "42"))
        h.accept(try frame(1.6, frequency: "853.2", gate: "Unmute", group: "42"))
        XCTAssertEqual(h.events.count, 3)
        XCTAssertEqual(h.totals.openings, 1)
        h.accept(try frame(5, frequency: "853.2", gate: "Unmute", group: "42"))
        XCTAssertEqual(h.events.count, 4)
        XCTAssertEqual(h.totals.openings, 2)
        h.disconnect()
        XCTAssertNil(h.current)
        h.accept(try frame(5.2, frequency: "853.2", gate: "Unmute", group: "42"))
        XCTAssertEqual(h.events.count, 5)
        XCTAssertEqual(h.totals.openings, 3)
    }

    func testInvalidSignalExcluded() throws {
        var h = History()
        for (i, value) in [-999, 0, -80, -120, -999].enumerated() {
            h.accept(try frame(Double(i) * 0.4, rssi: value))
        }
        XCTAssertEqual(h.totals.measured, 2)
        XCTAssertEqual(h.totals.observations, 5)
        XCTAssertEqual(h.totals.peak, -80)
        XCTAssertEqual(mean_signal(stats: h.totals), -100)
        XCTAssertEqual(h.events.count, 1)
        XCTAssertEqual(h.events.first?.count, 5)
        XCTAssertEqual(h.totals.openings, 0)
        XCTAssertNil(h.lastReception)
    }

    func testRetentionAndOrdering() throws {
        var h = History()
        for i in 0..<700 {
            h.accept(
                try frame(
                    Double(i) * 0.4, frequency: i % 2 == 0 ? "851.25" : "852.25",
                    site: i % 4 == 0 ? "South" : "North"))
        }
        XCTAssertEqual(h.events.count, History.capacity)
        XCTAssertEqual(h.events.first?.id, 700)
        XCTAssertLessThan(h.trace.count, 310)
        XCTAssertEqual(h.orderedSites.first?.name, "North")
        XCTAssertEqual(h.orderedSites.first?.stats.observations, 525)
        XCTAssertEqual(h.frequencies.count, 2)
        XCTAssertEqual(h.totals.observations, 700)
    }
    func testFragmentedSSHFramesAndRetry() throws {
        var lines = Lines()
        XCTAssertTrue(try lines.append(Data("hel".utf8)).isEmpty)
        XCTAssertEqual(try lines.append(Data("lo\nsecond\nth".utf8)), [Data("hello".utf8), Data("second".utf8)])
        XCTAssertEqual(try lines.append(Data("ird\n".utf8)), [Data("third".utf8)])
        XCTAssertThrowsError(try lines.append(Data(count: 512 * 1024)))
        XCTAssertEqual((1...5).map { retry_delay(failures: $0) }, [2, 5, 10, 30, 30])
    }
}
