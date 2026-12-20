import SQLite3
import XCTest

@testable import Ether

final class ArchiveTests: XCTestCase {
    let base = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }
    func point(_ sec: Double, _ name: String = "White Fawn", rx: Bool = false, level: Int = -80) throws -> Frame {
        try Frame.parse(
            xml: """
                <ScannerInfo Mode="Trunk Scan"><System Name="North Carolina VIPER" SystemType="P25 Trunk" Hold="On"/>
                <Site Name="\(name)"/><SiteFrequency Freq=" 851.1000MHz"/>
                <Department Name="Hills &amp; Valleys"/><TGID Name="Test" TGID="TGID: 17"/>
                <Property Mute="\(rx ? "Unmute":"Mute")" Rssi="\(level)" VOL="4" SQL="5" Sig="3" P25Status="P25"/></ScannerInfo>
                """, at: at(sec))
    }
    func temporary() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("test.sqlite")
    }
    func testArchiveRoundTripAndEvents() throws {
        let url = try temporary()
        do {
            let db = try Archive(url: url)
            XCTAssertNil(db.last)
            try db.append(point(0))
            try db.append(point(0.4, rx: true))
            try db.append(point(0.8, rx: true, level: -999))
            try db.append(point(1.2))
            try db.append(point(2, rx: true))
        }
        let db = try Archive(url: url)
        XCTAssertEqual(db.first, at(0))
        XCTAssertEqual(db.last, at(2))
        let rows = try db.frames(from: at(0.4), through: at(0.8))
        XCTAssertEqual(rows.count, 2)
        let f = try XCTUnwrap(rows.first)
        XCTAssertEqual(f.reading, try point(0.4, rx: true).reading)
        XCTAssertEqual(f.department, "Hills & Valleys")
        XCTAssertEqual(f.status, "P25")
        XCTAssertTrue(f.held)
        XCTAssertEqual(f.bars, 3)
        XCTAssertEqual(f.volume, "4")
        XCTAssertEqual(f.squelch, "5")
        XCTAssertEqual(try db.adjacent(at(0.4), forward: true, received: true), at(2))
        // Compare using the archive's Unix seconds. Date uses a different epoch internally.
        XCTAssertEqual(
            try db.adjacent(at(2), forward: false, received: true)?.timeIntervalSince1970,
            at(0.4).timeIntervalSince1970)
        XCTAssertEqual(try db.adjacent(at(2), forward: false, received: false), at(1.2))
        let b = try db.bins(from: at(0), through: at(2), count: 2)
        XCTAssertEqual(b.map(\.count), [3, 2])
        XCTAssertEqual(b.map(\.received), [2, 1])
        XCTAssertEqual(b.map(\.peak), [-80, -80])
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &raw, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(raw) }
        var stmt: OpaquePointer?
        XCTAssertEqual(
            sqlite3_prepare_v2(raw, "SELECT count(*),sum(observations) FROM receptions", -1, &stmt, nil), SQLITE_OK
        )
        defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int(stmt, 0), 2)
        XCTAssertEqual(sqlite3_column_int(stmt, 1), 3)
    }

    func testReplayAndIncomingSamples() throws {
        let db = try Archive(url: temporary())
        for i in 0..<400 { try db.append(point(Double(i), rx: i == 20)) }
        let p = Playback()
        p.refresh(db, force: true)
        XCTAssertEqual(p.left, at(99))
        p.seek(at(100), db: db)
        try db.append(point(400, rx: true))
        p.tick(db)
        XCTAssertEqual(p.frames.last?.time, at(100))
        p.step(-1, db: db, received: true)
        XCTAssertEqual(p.cursor, at(20))
        XCTAssertEqual(p.frames.last?.reading.gate, "Unmute")
        p.step(1, db: db, received: true)
        XCTAssertEqual(p.cursor, at(400))
        p.seek(at(300), db: db)
        XCTAssertEqual(p.frames.first?.time, at(180))
        XCTAssertEqual(p.frames.last?.time, at(300))
        p.live()
        XCTAssertFalse(p.historical)
        XCTAssertFalse(p.playing)
    }

    func testSignalDecayAndUnknownSite() throws {
        let stations = try JSONDecoder().decode([Station].self, from: Asset.data("Sites.json"))
        let rows = [
            try point(1), try point(2, rx: true), try point(3, "Unknown", rx: true),
            try point(50, "Tryon Pk", rx: true),
        ]
        func marks(_ seconds: Double) -> [Marker] { Marker.collect(stations, frames: rows, at: at(seconds)) }
        let scan = try XCTUnwrap(marks(1).first { $0.active })
        XCTAssertNil(scan.lastSignal)
        XCTAssertEqual(scan.energy, 0)
        let heard = try XCTUnwrap(marks(2).first { $0.active })
        XCTAssertEqual(heard.station.name, "White Fawn")
        XCTAssertGreaterThan(heard.energy, 0)
        XCTAssertGreaterThan(heard.intensity(at: at(2)), heard.intensity(at: at(20)))
        XCTAssertFalse(marks(3).contains { $0.active })
        XCTAssertTrue(marks(49).allSatisfy { $0.station.name != "Tryon Pk" || $0.latest == nil })
        XCTAssertEqual(marks(50).first { $0.active }?.station.name, "Tryon Pk")
        XCTAssertTrue(marks(200).allSatisfy { $0.energy == 0 })
    }

    func testDwellAndArea() throws {
        let db = try Archive(url: temporary())
        let stations = try JSONDecoder().decode([Station].self, from: Asset.data("Sites.json"))
        let areas = try JSONDecoder().decode([Station].self, from: Asset.data("Counties.json"))
        let data = """
            <ScannerInfo Mode="Scan Mode"><System Name="Buncombe" SystemType="Conventional"/>
            <ConvFrequency Name="Example" Freq="155.1000MHz" Hold="Off"/><Property Rssi="-89" Mute="Unmute"/></ScannerInfo>
            """
        var h = History()
        for i in 0...90 {
            let f = try Frame.parse(xml: data, at: at(Double(i) * 0.4))
            try db.append(f)
            h.accept(f)
        }
        let item = try XCTUnwrap(db.frames(from: at(35), through: at(36)).last)
        XCTAssertEqual(item.channelHold, "Off")
        XCTAssertEqual(item.elapsed, "00:00:36")
        XCTAssertEqual(item.elapsed, h.current?.elapsed)
        XCTAssertEqual(h.totals.openings, 1)
        XCTAssertEqual((stations + areas).filter { $0.matches(item) }.map(\.name), ["Buncombe area"])
        let named = try Frame.parse(
            xml: data.replacingOccurrences(of: "Example", with: "Alexander").replacingOccurrences(
                of: "155.1000", with: "224.9800"))
        XCTAssertEqual((stations + areas).filter { $0.matches(named) }.map(\.name), ["Alexander"])
    }
}
