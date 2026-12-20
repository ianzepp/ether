import Foundation
import SQLite3

/// All writes are independent WAL transactions. No raw XML, unit IDs or media.
final class Archive {
    private var db: OpaquePointer?
    private var prior: Frame?
    private var eventStart = 0.0
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private(set) var first: Date?
    private(set) var last: Date?
    static var location: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Ether/Telemetry.sqlite")
    }
    init(url: URL = Archive.location) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw issue }
        sqlite3_busy_timeout(db, 200)
        let ddl = """
            PRAGMA journal_mode=WAL;
            PRAGMA synchronous=NORMAL;
            CREATE TABLE IF NOT EXISTS samples (
              id INTEGER PRIMARY KEY, t REAL NOT NULL, event REAL NOT NULL, opened INTEGER NOT NULL,
              system TEXT, site TEXT, mhz TEXT, tg TEXT, channel TEXT, gate TEXT, mode TEXT, dbm INTEGER,
              kind TEXT, department TEXT, status TEXT, bars INTEGER, volume TEXT, squelch TEXT, held INTEGER
            );
            CREATE TABLE IF NOT EXISTS speech(
                id INTEGER PRIMARY KEY, event REAL, t REAL NOT NULL, origin TEXT, label TEXT, transcript TEXT,
                level REAL, flatness REAL, variation REAL
            );
            CREATE INDEX IF NOT EXISTS speech_event ON speech(event,t);
            CREATE INDEX IF NOT EXISTS speech_time ON speech(t);
            CREATE INDEX IF NOT EXISTS sample_time ON samples(t);
            CREATE INDEX IF NOT EXISTS starts ON samples(t) WHERE opened=1;
            CREATE INDEX IF NOT EXISTS reception ON samples(t) WHERE gate='Unmute';
            CREATE VIEW IF NOT EXISTS receptions AS
            SELECT event AS start_time, max(t) AS end_time, system,site,mhz,tg,channel,department,
                   count(*) AS observations, max(CASE WHEN dbm BETWEEN -160 AND -1 THEN dbm END) AS peak
            FROM samples WHERE gate='Unmute' GROUP BY event;
            """
        guard sqlite3_exec(db, ddl, nil, nil, nil) == SQLITE_OK else { throw issue }
        if sqlite3_table_column_metadata(db, nil, "samples", "channel_hold", nil, nil, nil, nil, nil) != SQLITE_OK
        {
            guard sqlite3_exec(db, "ALTER TABLE samples ADD COLUMN channel_hold TEXT", nil, nil, nil) == SQLITE_OK
            else { throw issue }
        }
        first = try scalarDate("SELECT min(t) FROM samples")
        last = try scalarDate("SELECT max(t) FROM samples")
    }
    deinit { sqlite3_close(db) }
    private var issue: RadioError { RadioError("Archive: " + String(cString: sqlite3_errmsg(db))) }
    private func execute(_ sql: String, _ args: [Double] = [], _ each: (OpaquePointer) -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { throw issue }
        defer { sqlite3_finalize(s) }
        for (i, d) in args.enumerated() { sqlite3_bind_double(s, Int32(i + 1), d) }
        while true {
            switch sqlite3_step(s) {
            case SQLITE_DONE: return
            case SQLITE_ROW: each(s)
            default: throw issue
            }
        }
    }
    private func scalarDate(_ sql: String, _ args: [Double] = []) throws -> Date? {
        var result: Date?
        try execute(sql, args) { s in
            if sqlite3_column_type(s, 0) != SQLITE_NULL {
                result = Date(timeIntervalSince1970: sqlite3_column_double(s, 0))
            }
        }
        return result
    }
    func adjacent(_ date: Date, forward: Bool, received: Bool) throws -> Date? {
        let test = received ? "opened=1 AND " : ""
        let sql =
            forward ? "SELECT min(t) FROM samples WHERE \(test)t>?" : "SELECT max(t) FROM samples WHERE \(test)t<?"
        return try scalarDate(sql, [date.timeIntervalSince1970])
    }
    func breakSession() { prior = nil }
    func append(_ f: Frame) throws {
        let r = f.reading
        let t = f.time.timeIntervalSince1970
        let gap = prior.map { f.time.timeIntervalSince($0.time) } ?? 2
        let opened = begins_reception(priorGate: prior?.reading.gate ?? "", nextGate: r.gate, gap: gap)
        let same =
            prior.map { $0.department == f.department && same_event(previous: $0.reading, current: r, gap: gap) }
            ?? false
        let start = same ? eventStart : t
        var stmt: OpaquePointer?
        let insert = "INSERT INTO samples VALUES (NULL,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)"
        guard sqlite3_prepare_v2(db, insert, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { throw issue }
        defer { sqlite3_finalize(s) }
        sqlite3_bind_double(s, 1, t)
        sqlite3_bind_double(s, 2, start)
        sqlite3_bind_int(s, 3, opened ? 1 : 0)
        let values = [
            r.systemName, r.site, r.frequency, r.talkgroup, r.channel, r.gate, r.mode, String(r.rssi),
            f.kind, f.department, f.status, f.bars.map(String.init), f.volume, f.squelch, f.held ? "1" : "0",
            f.channelHold,
        ]
        for (i, v) in values.enumerated() {
            if let v { sqlite3_bind_text(s, Int32(i + 4), v, -1, transient) }
        }
        guard sqlite3_step(s) == SQLITE_DONE else { throw issue }
        prior = f
        eventStart = start
        first = min(first ?? f.time, f.time)
        last = max(last ?? f.time, f.time)
    }
    func frames(from: Date, through: Date) throws -> [Frame] {
        var result = [Frame]()
        try execute(
            "SELECT * FROM samples WHERE t BETWEEN ? AND ? ORDER BY t,id",
            [from.timeIntervalSince1970, through.timeIntervalSince1970]
        ) { s in
            func text(_ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
            let r = Reading(
                systemName: text(4), site: text(5), frequency: text(6), talkgroup: text(7), channel: text(8),
                gate: text(9), mode: text(10), rssi: Int(sqlite3_column_int(s, 11)))
            result.append(
                Frame(
                    time: Date(timeIntervalSince1970: sqlite3_column_double(s, 1)), reading: r,
                    kind: text(12), department: text(13), status: text(14), bars: Int(text(15)),
                    volume: text(16), squelch: text(17), held: text(18) == "1", channelHold: text(19),
                    eventStart: Date(timeIntervalSince1970: sqlite3_column_double(s, 2))))
        }
        return result
    }
    struct Bucket {
        var count = 0
        var peak = -999
        var received = 0
    }
    func bins(from: Date, through: Date, count: Int) throws -> [Bucket] {
        var result = Array(repeating: Bucket(), count: count)
        let sql = """
            SELECT CAST((t-?)*? AS INTEGER), count(*), max(CASE WHEN dbm BETWEEN -160 AND -1 THEN dbm ELSE -999 END),
                   sum(gate='Unmute') FROM samples WHERE t BETWEEN ? AND ? GROUP BY 1
            """
        let start = from.timeIntervalSince1970
        try execute(
            sql,
            [
                start, Double(count) / max(0.001, through.timeIntervalSince(from)), start,
                through.timeIntervalSince1970,
            ]
        ) { s in
            let index = min(count - 1, max(0, Int(sqlite3_column_int(s, 0))))
            result[index].count += Int(sqlite3_column_int(s, 1))
            result[index].peak = max(result[index].peak, Int(sqlite3_column_int(s, 2)))
            result[index].received += Int(sqlite3_column_int(s, 3))
        }
        return result
    }
}

struct ArchivedWords: Identifiable {
    let id: Int64
    let time: Date
    let origin: String
    let label: String
    let text: String
}

extension Archive {
    func save(_ report: SoundReport) throws {
        guard let event = report.event else { return }
        let sql =
            "INSERT INTO speech(event,t,origin,label,transcript,level,flatness,variation) VALUES(?,?,?,?,?,?,?,?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { throw issue }
        defer { sqlite3_finalize(s) }
        sqlite3_bind_double(s, 1, event.timeIntervalSince1970)
        sqlite3_bind_double(s, 2, report.end.timeIntervalSince1970)
        sqlite3_bind_text(s, 3, report.origin, -1, transient)
        sqlite3_bind_text(s, 4, report.warning ? "Possible static" : report.analysis.label, -1, transient)
        sqlite3_bind_text(s, 5, report.analysis.text, -1, transient)
        sqlite3_bind_double(s, 6, report.analysis.stats.level)
        sqlite3_bind_double(s, 7, report.analysis.stats.flatness)
        sqlite3_bind_double(s, 8, report.analysis.stats.variation)
        guard sqlite3_step(s) == SQLITE_DONE else { throw issue }
    }
    func words(search: String = "", frame: Frame? = nil) throws -> [ArchivedWords] {
        var result = [ArchivedWords]()
        let filter =
            frame == nil ? "instr(lower(origin||' '||transcript||' '||label),lower(?))>0" : "event=? AND t<=?"
        let sql =
            "SELECT id,t,origin,label,transcript FROM speech WHERE " + filter + " ORDER BY t DESC LIMIT "
            + (frame == nil ? "200" : "1")
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { throw issue }
        defer { sqlite3_finalize(s) }
        if let frame, let start = frame.eventStart {
            sqlite3_bind_double(s, 1, start.timeIntervalSince1970)
            sqlite3_bind_double(s, 2, frame.time.timeIntervalSince1970)
        } else {
            sqlite3_bind_text(s, 1, search, -1, transient)
        }
        while true {
            switch sqlite3_step(s) {
            case SQLITE_ROW:
                func text(_ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
                result.append(
                    ArchivedWords(
                        id: sqlite3_column_int64(s, 0),
                        time: Date(timeIntervalSince1970: sqlite3_column_double(s, 1)),
                        origin: text(2), label: text(3), text: text(4)))
            case SQLITE_DONE: return result
            default: throw issue
            }
        }
    }
}
