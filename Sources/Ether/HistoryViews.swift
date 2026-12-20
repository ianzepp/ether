import SwiftUI

struct LogPanel: View {
    let history: History
    @Binding var site: String?
    @State private var onlyRx = false
    @State private var search = ""
    @State private var frozen: [Event]?
    @State private var selected: Int?
    var rows: [Event] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return (frozen ?? history.events).filter { event in
            let f = event.frame
            let r = f.reading
            if onlyRx && !f.receiving { return false }
            if let site, History.siteKey(f) != site { return false }
            return term.isEmpty
                || [r.systemName, f.siteLabel, r.frequency, f.detail, f.department].contains {
                    $0.localizedCaseInsensitiveContains(term)
                }
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Text("Activity").font(.system(size: 16, weight: .semibold))
                if let site, let match = history.sites[site] {
                    Button {
                        self.site = nil
                    } label: {
                        HStack(spacing: 5) {
                            Text(match.name).lineLimit(1)
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        }.font(.system(size: 11)).foregroundStyle(sky)
                    }.buttonStyle(.plain).help("Clear site filter")
                }
                Spacer(minLength: 0)
                Picker("", selection: $onlyRx) {
                    Text("All").tag(false)
                    Text("Unmuted").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 134).controlSize(.small)
                    .help("Unmuted shows only samples where the scanner reported Unmute.")
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(dim)
                    TextField("Filter activity", text: $search).textFieldStyle(.plain).font(.system(size: 12))
                    if !search.isEmpty {
                        Button {
                            search = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 8).frame(width: 147, height: 26).background(
                    base, in: RoundedRectangle(cornerRadius: 6))
                Button {
                    if frozen == nil {
                        frozen = history.events
                    } else {
                        frozen = nil
                        selected = nil
                    }
                } label: {
                    Image(systemName: frozen == nil ? "snowflake" : "play.fill").foregroundStyle(
                        frozen == nil ? dim : gold
                    )
                    .frame(width: 24, height: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).help(
                    frozen == nil ? "Freeze the activity list only" : "Resume live activity list"
                )
                .accessibilityLabel(frozen == nil ? "Freeze activity list" : "Resume activity list")
            }.padding(.horizontal, 17).frame(height: 54)
            HStack(spacing: 9) {
                Eyebrow("Time").frame(width: 74, alignment: .leading)
                Eyebrow("MHz").frame(width: 100, alignment: .leading)
                Eyebrow("Site").frame(maxWidth: .infinity, alignment: .leading)
                Eyebrow("Talkgroup / State").frame(maxWidth: .infinity, alignment: .leading)
                Eyebrow("Peak dBm").frame(width: 78, alignment: .trailing)
            }.padding(.horizontal, 18).frame(height: 31).background(.black.opacity(0.13))
            if frozen != nil {
                Text("List frozen  ·  Click ▶ to return to the latest activity").font(.system(size: 11))
                    .foregroundStyle(gold).padding(6)
            }
            let events = rows
            if events.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: onlyRx ? "waveform" : "list.bullet").font(.system(size: 22))
                    Text(onlyRx ? "No unmuted samples in this view" : "No matching activity")
                    if !search.isEmpty || site != nil || onlyRx {
                        Button("Clear filters") {
                            search = ""
                            site = nil
                            onlyRx = false
                        }.buttonStyle(.plain).foregroundStyle(sea)
                    }
                }.foregroundStyle(dim).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(events) { event in
                            row(event)
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func row(_ event: Event) -> some View {
        let f = event.frame
        let r = f.reading
        let icon = f.receiving ? gold : dim
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if selected == event.id {
                    selected = nil
                } else {
                    if frozen == nil { frozen = history.events }
                    selected = event.id
                }
            } label: {
                HStack(spacing: 9) {
                    Text(clock(f.time)).font(mono(11.5)).foregroundStyle(dim).frame(width: 74, alignment: .leading)
                    Text(display(r.frequency)).font(mono(12.5, .medium)).frame(width: 100, alignment: .leading)
                    Text(display(f.siteLabel)).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 6) {
                        Image(systemName: f.receiving ? "waveform" : "circle.dotted").font(.system(size: 11))
                        Text(f.detail.isEmpty ? f.gateLabel : f.detail)
                    }.foregroundStyle(icon).frame(maxWidth: .infinity, alignment: .leading)
                    Text(dbm(event.peak)).font(mono(12)).foregroundStyle(
                        valid_signal(dbm: event.peak) ? bright : dim
                    )
                    .frame(width: 78, alignment: .trailing)
                }.font(.system(size: 12.5)).lineLimit(1).frame(height: 37).padding(.horizontal, 18)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help("Inspect this observation and freeze the list")
            if event.id == selected {
                VStack(alignment: .leading, spacing: 5) {
                    Text(
                        [r.systemName, f.siteLabel, f.department, f.detail].filter { !$0.isEmpty }.joined(
                            separator: "  /  ")
                    ).textSelection(.enabled)
                    Text(
                        "\(clock(f.time)) – \(clock(event.end))   ·   \(event.count) samples   ·   \(r.mode)   ·   \(f.gateLabel)"
                    ).foregroundStyle(dim)
                }.font(.system(size: 12)).padding(.horizontal, 18).padding(.bottom, 12)
            }
            ruleColor.opacity(0.65).frame(height: 1)
        }.background(selected == event.id ? sky.opacity(0.08) : .clear)
    }
}

struct SitesPanel: View {
    let history: History
    @Binding var selection: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Sites").font(.system(size: 16, weight: .semibold))
                Text("\(history.sites.count)").font(mono(12)).foregroundStyle(dim)
                Spacer()
                if selection != nil {
                    Button("Show all") { selection = nil }.buttonStyle(.plain).foregroundStyle(sky).font(
                        .system(size: 12))
                }
            }.frame(height: 50)
            HStack {
                Eyebrow("Sample share")
                Spacer()
                Eyebrow("Avg dBm")
            }.padding(.bottom, 8)
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(history.orderedSites) { site in
                        let fraction =
                            Double(site.stats.observations) / Double(max(1, history.totals.observations))
                        let current = history.current.map { History.siteKey($0) == site.id } ?? false
                        let selected = selection == site.id
                        Button {
                            selection = selected ? nil : site.id
                        } label: {
                            VStack(spacing: 7) {
                                HStack(spacing: 7) {
                                    if current { Pilot(color: sea) }
                                    Text(site.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                    Spacer()
                                    Text(String(format: "%.0f%%", fraction * 100)).foregroundStyle(dim).font(
                                        mono(11))
                                    Text(
                                        site.stats.measured == 0
                                            ? "—" : String(format: "%.0f", mean_signal(stats: site.stats))
                                    )
                                    .font(mono(12)).frame(width: 40, alignment: .trailing)
                                }
                                GeometryReader { geo in
                                    Capsule().fill(ruleColor).overlay(alignment: .leading) {
                                        Capsule().fill(current || selected ? sea : sky.opacity(0.8)).frame(
                                            width: max(1, geo.size.width * fraction))
                                    }
                                }.frame(height: 4)
                            }.padding(.vertical, 10).padding(.horizontal, 5)
                                .background(
                                    selected ? sky.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6)
                                )
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help(
                            "\(site.system) • \(site.stats.observations) samples • \(site.frequencies.count) frequencies. Click to filter activity."
                        )
                    }
                }
            }
            ruleColor.frame(height: 1)
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow("Last reception")
                if let f = history.lastReception {
                    Text(f.detail.isEmpty ? display(f.siteLabel) : f.detail).fontWeight(.medium).lineLimit(1)
                        .foregroundStyle(gold)
                    Text(clock(f.time) + "   ·   " + display(f.reading.frequency) + " MHz").font(mono(11))
                        .foregroundStyle(dim)
                } else {
                    Text("Waiting for an unmuted signal").font(.system(size: 12)).foregroundStyle(dim)
                }
            }.padding(.vertical, 16)
        }.padding(.horizontal, 18).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
