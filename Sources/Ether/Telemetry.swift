import Foundation

struct RadioError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Frame {
    let time: Date
    let reading: Reading
    let kind: String
    let department: String
    let status: String
    let bars: Int?
    let volume: String
    let squelch: String
    let held: Bool
    var channelHold: String = ""
    var eventStart: Date?
    var dwell: TimeInterval { max(0, time.timeIntervalSince(eventStart ?? time)) }
    var elapsed: String {
        let s = Int(dwell)
        return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
    var receiving: Bool { reading.gate == "Unmute" }
    var gateLabel: String { label_for_gate(gate: reading.gate) }
    var siteLabel: String { reading.site.isEmpty ? department : reading.site }
    var detail: String {
        [reading.channel, reading.talkgroup.isEmpty ? "" : "TG \(reading.talkgroup)"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
    static func parse(xml: String, at date: Date = Date()) throws -> Frame {
        let doc = try XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever])
        guard let root = doc.rootElement(), root.name == "ScannerInfo",
            let mode = root.attribute(forName: "Mode")?.stringValue
        else {
            throw RadioError("Unexpected scanner status format.")
        }
        func field(_ node: String, _ key: String) -> String {
            let raw = root.elements(forName: node).first?.attribute(forName: key)?.stringValue ?? ""
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let freq =
            [
                "SiteFrequency", "ConvFrequency", "SrchFrequency", "WxChannel", "CcHitsChannel", "ToneOutChannel",
                "Frequency",
            ]
            .lazy.map { field($0, "Freq") }.first { !$0.isEmpty } ?? ""
        let mhz = Double(freq.replacingOccurrences(of: "MHz", with: "").trimmingCharacters(in: .whitespaces))
        var frequency = ""
        if let mhz, mhz.isFinite, mhz > 0 && mhz < 100000 {
            frequency = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), mhz)
        }
        let tg = field("TGID", "TGID").replacingOccurrences(of: "TGID:", with: "").trimmingCharacters(
            in: .whitespaces)
        let group = tg == "---" || tg == "None" ? "" : tg
        let named =
            ["TGID", "ConvFrequency", "WxChannel", "CcHitsChannel", "ToneOutChannel"]
            .lazy.map { field($0, "Name") }.first { !$0.isEmpty }
            ?? (field("WxChannel", "Freq").isEmpty ? "" : "Weather radio")
        let value = Reading(
            systemName: field("System", "Name"), site: field("Site", "Name"), frequency: frequency,
            talkgroup: group, channel: named,
            gate: field("Property", "Mute"), mode: mode, rssi: Int(field("Property", "Rssi")) ?? -999)
        return Frame(
            time: date, reading: value, kind: field("System", "SystemType"),
            department: field("Department", "Name"),
            status: field("Property", "P25Status"), bars: Int(field("Property", "Sig")),
            volume: field("Property", "VOL"), squelch: field("Property", "SQL"),
            held: field("System", "Hold") == "On",
            channelHold: ["ConvFrequency", "TGID"].map { field($0, "Hold") }.first { !$0.isEmpty } ?? "")
    }
}

struct Event: Identifiable {
    let id: Int
    let frame: Frame
    var end: Date
    var peak: Int
    var count = 1
}

struct Site: Identifiable {
    let id: String
    let name: String
    let system: String
    var stats = initial_summary()
    var frequencies: Set<String> = []
}

struct History {
    static let capacity = 600
    private(set) var totals = initial_summary()
    private(set) var sites: [String: Site] = [:]
    private(set) var frequencies: Set<String> = []
    private(set) var events: [Event] = []
    private(set) var trace: [Frame] = []
    private(set) var current: Frame?
    private(set) var lastReception: Frame?
    var orderedSites: [Site] {
        sites.values.sorted {
            if $0.stats.observations != $1.stats.observations {
                return $0.stats.observations > $1.stats.observations
            }
            return $0.id < $1.id
        }
    }
    static func siteKey(_ frame: Frame) -> String {
        frame.reading.systemName + "\u{1F}" + frame.siteLabel
    }
    mutating func disconnect() { current = nil }
    mutating func accept(_ input: Frame) {
        var frame = input
        let r = frame.reading
        let gap = current.map { frame.time.timeIntervalSince($0.time) } ?? 2.0
        let opened = begins_reception(priorGate: current?.reading.gate ?? "", nextGate: r.gate, gap: gap)
        totals = observe(prior: totals, sample: r, opened: opened)
        if frame.receiving { lastReception = frame }
        if !r.frequency.isEmpty { frequencies.insert(r.frequency) }
        if !frame.siteLabel.isEmpty {
            let key = Self.siteKey(frame)
            var site = sites[key] ?? Site(id: key, name: frame.siteLabel, system: r.systemName)
            site.stats = observe(prior: site.stats, sample: r, opened: opened)
            if !r.frequency.isEmpty { site.frequencies.insert(r.frequency) }
            sites[key] = site
        }
        let level = valid_signal(dbm: r.rssi) ? r.rssi : -999
        if let previous = current, !events.isEmpty, previous.department == frame.department,
            same_event(previous: previous.reading, current: r, gap: gap)
        {
            events[0].end = frame.time
            events[0].count += 1
            events[0].peak = max(events[0].peak, level)
        } else {
            events.insert(Event(id: totals.observations, frame: frame, end: frame.time, peak: level), at: 0)
            if events.count > Self.capacity { events.removeLast() }
        }
        frame.eventStart = events.first?.frame.time
        current = frame
        trace.append(frame)
        while trace.count > 360 || (trace.first.map { frame.time.timeIntervalSince($0.time) > 121 } ?? false) {
            trace.removeFirst()
        }
    }
}
