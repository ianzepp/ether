import Combine
import Foundation

struct Envelope: Decodable {
    let xml: String?
    let firmware: String?
    let port: String?
}

struct Lines {
    private var pending = Data()
    mutating func append(_ data: Data) throws -> [Data] {
        pending.append(data)
        var lines = [Data]()
        while let end = pending.firstIndex(of: 10) {
            if end > pending.startIndex { lines.append(Data(pending[..<end])) }
            pending.removeSubrange(...end)
        }
        guard pending.count < 512 * 1024 else { throw RadioError("Incomplete status from Hub.") }
        return lines
    }
}

struct LineSamples {
    private var pending = Data()

    // SSH can split a sample across reads. Deliver whole 50 ms windows.
    mutating func append(_ data: Data) -> [[Int16]] {
        pending.append(data)
        var packets = [[Int16]]()
        while pending.count >= 1600 {
            let end = pending.startIndex + 1600
            let values = pending[pending.startIndex..<end].withUnsafeBytes { bytes in
                stride(from: 0, to: 1600, by: 2).map { offset in
                    Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self))
                }
            }
            packets.append(values)
            pending.removeSubrange(..<end)
        }
        return packets
    }
}

// All serial commands live in reader.py. After the source has been delivered,
// stdin only carries a keepalive. The UI has no command or tuning path.
final class HubTransport {
    private let task = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private var closed = false

    func start(onPacket: @escaping (Envelope) -> Void, onEnd: @escaping (String) -> Void) throws {
        var parser = Lines()
        try start(
            helper: "reader",
            consume: { chunk in
                for line in try parser.append(chunk) {
                    let packet = try JSONDecoder().decode(Envelope.self, from: line)
                    DispatchQueue.main.async { onPacket(packet) }
                }
            }, onEnd: onEnd)
    }

    func startLineIn(onSamples: @escaping ([Int16]) -> Void, onEnd: @escaping (String) -> Void) throws {
        var parser = LineSamples()
        try start(
            helper: "linein",
            consume: { chunk in
                for packet in parser.append(chunk) {
                    DispatchQueue.main.async { onSamples(packet) }
                }
            }, onEnd: onEnd)
    }

    private func start(helper: String, consume: @escaping (Data) throws -> Void, onEnd: @escaping (String) -> Void)
        throws
    {
        let resource =
            Bundle.main.url(forResource: helper, withExtension: "py")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Bridge/" + helper + ".py")
        let source = try Data(contentsOf: resource)
        task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        task.arguments = [
            "-T", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes", "-o", "ConnectTimeout=5",
            "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2", "-o", "ClearAllForwardings=yes",
            "-o", "ForwardAgent=no", "hub",
            "python3 -u -c 'import sys; exec(sys.stdin.buffer.read(\(source.count)))'",
        ]
        task.standardInput = input
        task.standardOutput = output
        task.standardError = errors
        try task.run()
        do { try input.fileHandleForWriting.write(contentsOf: source) } catch {
            stop()
            throw error
        }
        DispatchQueue.global(qos: .utility).async { [self] in

            var reason = "Hub closed the connection."
            do {
                while true {
                    let chunk = output.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    try consume(chunk)
                }
                let detail = errors.fileHandleForReading.readDataToEndOfFile()
                if let message = String(data: detail, encoding: .utf8)?.split(separator: "\n").last {
                    reason = String(message.prefix(240))
                }
            } catch { reason = "Invalid response from Hub. \(error.localizedDescription)" }
            let result = reason
            DispatchQueue.main.async { onEnd(result) }
        }
    }

    func heartbeat() throws { try input.fileHandleForWriting.write(contentsOf: Data([10])) }
    func stop() {
        guard !closed else { return }
        closed = true
        try? input.fileHandleForWriting.close()
        let process = task
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) {
            if process.isRunning { process.terminate() }
        }
    }
}

enum Phase { case connecting, live, waiting, paused }

final class Monitor: ObservableObject {
    let sound = Listening()
    private var previousTrace: [Frame] = []
    func recentFrames(at date: Date) -> [Frame] {
        previousTrace.filter { date.timeIntervalSince($0.time) <= 120 }
            + history.trace.filter { date.timeIntervalSince($0.time) <= 120 }
    }
    private(set) var archive: Archive?
    @Published var archiveError = ""
    func openArchive() {
        do {
            let store = try Archive()
            let now = Date()
            if history.trace.isEmpty {
                previousTrace = try store.frames(from: now.addingTimeInterval(-120), through: now)
            }
            archive = store
            sound.archive = store
            archiveError = ""
        } catch { archiveError = error.localizedDescription }
    }
    @Published private(set) var history = History()
    @Published private(set) var phase = Phase.paused
    @Published private(set) var message = ""
    @Published private(set) var firmware = ""
    @Published private(set) var port = ""
    @Published private(set) var nextAttempt: Date?
    @Published private(set) var now = Date()
    private var link: HubTransport?
    private var lastFrame = Date()
    private var lastPing = Date()
    private var failures = 0
    private var timer: AnyCancellable?

    func start(disconnected: Bool = false) {
        if timer == nil {
            timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect().sink { [weak self] date in
                self?.tick(date)
            }
        }
        if disconnected { pause() } else { connect() }
    }
    func pause() {
        link?.stop()
        link = nil
        nextAttempt = nil
        archive?.breakSession()
        history.disconnect()
        if sound.active || sound.pendingPermission { sound.stop() }
        phase = .paused
        failures = 0
        message = "USB telemetry is paused. Hub line-in can run independently in Speech."
    }
    func connect() {
        guard link == nil else { return }
        if sound.audioOnly { sound.stop() }
        let active = HubTransport()
        link = active
        phase = .connecting
        nextAttempt = nil
        lastFrame = Date()
        lastPing = lastFrame
        message = "Connecting to Hub over SSH…"
        do {
            try active.start(
                onPacket: { [weak self, weak active] packet in
                    guard let self, let active, self.link === active else { return }
                    if let version = packet.firmware {
                        self.firmware = version
                        self.port = packet.port ?? ""
                    }
                    if let xml = packet.xml {
                        do {
                            let frame = try Frame.parse(xml: xml)
                            do { try self.archive?.append(frame) } catch {
                                self.archiveError = error.localizedDescription
                                self.archive = nil
                            }
                            self.history.accept(frame)
                            self.sound.update(self.history.current)
                            self.lastFrame = Date()
                            self.failures = 0
                            if self.phase != .live {
                                self.phase = .live
                                self.message = ""
                            }
                        } catch { self.fail("Invalid scanner XML. \(error.localizedDescription)") }
                    }
                },
                onEnd: { [weak self, weak active] reason in
                    guard let self, let active, self.link === active else { return }
                    self.fail(reason)
                })
        } catch { fail(error.localizedDescription) }
    }
    private func fail(_ reason: String) {
        link?.stop()
        link = nil
        archive?.breakSession()
        history.disconnect()
        if sound.active || sound.pendingPermission { sound.stop() }
        failures += 1
        phase = .waiting
        message = reason
        nextAttempt = Date().addingTimeInterval(Double(retry_delay(failures: failures)))
    }
    private func tick(_ date: Date) {
        now = date
        sound.tick(date)
        if let retry = nextAttempt, date >= retry {
            connect()
            return
        }
        guard let link else { return }
        if date.timeIntervalSince(lastFrame) > (phase == .connecting ? 10 : 4) {
            fail("Scanner updates stopped.")
            return
        }
        if date.timeIntervalSince(lastPing) >= 3 {
            do {
                try link.heartbeat()
                lastPing = date
            } catch { fail("Lost connection to Hub.") }
        }
    }
}
