import AVFoundation
import SwiftUI

/// Pin capture to one explicitly selected device. Never fall back to the Mac mic.
final class SoundInput: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "Ether.selectedAudio")
    var handle: (([Int16]) -> Void)?
    var failure: ((String) -> Void)?
    static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
        ).devices
    }
    func start(id: String) throws {
        guard !id.isEmpty, let device = Self.devices().first(where: { $0.uniqueID == id }) else {
            throw RadioError("Selected input is unavailable.")
        }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw RadioError("Cannot open this input.") }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000.0,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw RadioError("This device cannot deliver PCM.") }
        session.addOutput(output)
        queue.async { [weak self] in self?.session.startRunning() }
    }
    func stop() { queue.async { [self] in session.stopRunning() } }
    func captureOutput(
        _ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        guard let block = CMSampleBufferGetDataBuffer(buffer),
            let format = CMSampleBufferGetFormatDescription(buffer),
            let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
            description.mFormatID == kAudioFormatLinearPCM, description.mSampleRate == 16000,
            description.mChannelsPerFrame == 1, description.mBitsPerChannel == 16,
            description.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0,
            description.mFormatFlags & kAudioFormatFlagIsBigEndian == 0
        else {
            failure?("This device did not provide mono 16 kHz PCM.")
            return
        }
        let length = CMBlockBufferGetDataLength(block)
        guard length > 0, length % 2 == 0 else { return }
        var pcm = [Int16](repeating: 0, count: length / 2)
        let result = pcm.withUnsafeMutableBytes { dst in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: dst.baseAddress!)
        }
        if result == noErr { handle?(pcm) } else { failure?("Audio input stopped delivering readable samples.") }
    }
}

struct ListeningWindow {
    let pcm: [Int16]
    let origin: String
    let event: Date?
    let end: Date
    let dwell: Double
    let offset: Double
    let boundary: Boundary
    var source = RadioSource()
}

struct SoundReport: Identifiable {
    let id = UUID()
    let origin: String
    let event: Date?
    let end: Date
    let offset: Double
    let analysis: LocalResult
    let warning: Bool
    var boundary: Boundary = .event
    var method: TranscriptChoice = .filtered
}

struct NoiseRun {
    var seconds = 0.0
    var previous: Date?
    var event: Date?
    mutating func accept(event: Date?, end: Date, duration: Double, label: String, dwell: Double) -> Bool {
        let gap = previous.map { end.timeIntervalSince($0) - duration } ?? 0
        if self.event != event || abs(gap) > 0.75 { seconds = 0 }
        self.event = event
        previous = end
        seconds = label == "Steady noise" ? seconds + duration : 0
        return static_warning(continuousNoise: seconds, dwell: dwell, unmuted: event != nil)
    }
}

protocol LineInputTransport: AnyObject {
    func startLineIn(onSamples: @escaping ([Int16]) -> Void, onEnd: @escaping (String) -> Void) throws
    func heartbeat() throws
    func stop()
}

extension HubTransport: LineInputTransport {}

final class Listening: ObservableObject {
    let lab = AudioWorkbench()
    let speaker = Speaker()
    var canMonitor: Bool { active && hub != nil }
    private let makeHub: () -> LineInputTransport
    init(makeHub: @escaping () -> LineInputTransport = { HubTransport() }) { self.makeHub = makeHub }

    @Published private(set) var audioOnly = false
    @Published private(set) var active = false
    @Published private(set) var pendingPermission = false
    @Published private(set) var working = false
    @Published private(set) var meter: Double = -120
    @Published private(set) var reports: [SoundReport] = []
    @Published private(set) var status = "Choose a scanner input or analyze a file."
    @Published private(set) var issue = ""
    @Published private(set) var source = ""
    @Published var saveText = false
    weak var archive: Archive?
    static let hubName = "Hub · Rear line-in"
    static let hubID = "hub:alc1220:blue"
    private var hub: LineInputTransport?
    private var activity: NSObjectProtocol?
    private var lastPing = Date()
    private var input: SoundInput?
    private var sampleFrame: Frame?
    private var event: Date?
    private var phrases = PhraseBuffer()
    private var jobs = [ListeningWindow]()
    private var generation = UUID()
    private var worker: Task<Void, Never>?
    private var noise = NoiseRun()
    private var lastBuffer = Date()
    private var meterTime = Date.distantPast
    var latest: SoundReport? { reports.first }
    var currentReport: SoundReport? {
        guard active, let report = latest, audioOnly || event != nil, report.event == event,
            Date().timeIntervalSince(report.end) < 16
        else { return nil }
        return report
    }
    func startHub(standalone: Bool = false) {
        stop()
        clear()
        let token = generation
        let transport = makeHub()
        // Keep SSH keepalives and input delivery scheduled while the window is
        // behind other applications. This still allows the Mac to sleep.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Receive scanner line-in")
        hub = transport
        audioOnly = standalone
        source = Self.hubName + (standalone ? " · Audio only" : "")
        pendingPermission = true
        status = "Verifying Hub’s blue line input…"
        lastBuffer = Date()
        lastPing = lastBuffer
        do {
            try transport.startLineIn(
                onSamples: { [weak self] packet in
                    guard let self, self.generation == token else { return }
                    if self.pendingPermission {
                        self.pendingPermission = false
                        self.active = true
                        self.status =
                            self.audioOnly
                            ? "Analyzing line-in without USB metadata." : "Waiting for a live unmute."
                    }
                    self.receive(packet)
                },
                onEnd: { [weak self] message in
                    guard let self, self.generation == token else { return }
                    self.stop()
                    self.issue = "Hub line-in stopped. " + message
                })
        } catch {
            stop()
            issue = "Unable to open Hub line-in. " + error.localizedDescription
        }
    }

    func start(_ device: AVCaptureDevice) {
        stop()
        clear()
        let token = generation
        issue = ""
        source = device.localizedName
        pendingPermission = true
        status = "Waiting for input access…"
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.pendingPermission = false
                guard granted else {
                    self.issue = "Allow microphone access for Ether in Privacy & Security."
                    self.status = "Input disabled."
                    return
                }
                let capture = SoundInput()
                capture.handle = { [weak self] pcm in
                    DispatchQueue.main.async {
                        guard let self, self.generation == token else { return }
                        self.receive(pcm)
                    }
                }
                capture.failure = { [weak self] msg in
                    DispatchQueue.main.async {
                        guard let self, self.generation == token else { return }
                        self.stop()
                        self.issue = msg
                    }
                }
                do {
                    try capture.start(id: device.uniqueID)
                    self.input = capture
                    self.active = true
                    self.lastBuffer = Date()
                    self.status =
                        self.audioOnly ? "Analyzing line-in without USB metadata." : "Waiting for a live unmute."
                } catch {
                    self.issue = error.localizedDescription
                    self.status = "Input disabled."
                }
            }
        }
    }
    func stop() {
        generation = UUID()
        worker?.cancel()
        worker = nil
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        speaker.stop()
        hub?.stop()
        hub = nil
        audioOnly = false
        input?.stop()
        input = nil
        phrases = PhraseBuffer()
        jobs = []
        noise = NoiseRun()
        lab.live.reset()
        sampleFrame = nil
        event = nil
        meter = -120
        active = false
        pendingPermission = false
        working = false
        status = "Analysis stopped."
    }
    func dismissIssue() { issue = "" }
    func clear() {
        lab.reset()
        reports = []
        issue = ""
    }
    func tick(_ date: Date) {
        guard active || hub != nil else { return }
        if let hub, date.timeIntervalSince(lastPing) >= 2 {
            do {
                try hub.heartbeat()
                lastPing = date
            } catch {
                stop()
                issue = "Could not reach Hub’s line input."
                return
            }
        }
        if date.timeIntervalSince(lastBuffer) > (pendingPermission ? 9 : 4) {
            stop()
            issue = "Input disconnected or no buffers arrived. Check the selected device."
        }
    }
    func update(_ frame: Frame?) {
        guard active, !audioOnly else { return }
        let next = frame.flatMap { $0.receiving && !$0.reading.frequency.isEmpty ? $0.eventStart : nil }
        if event != next {
            if let tail = phrases.finish(), tail.pcm.count >= 4000, let prior = sampleFrame {
                enqueue(tail, frame: prior)
            }
            lab.live.markBoundary()
            event = next
            if hub == nil { meter = -120 }
            status = next == nil ? "Waiting for a live unmute." : "Listening for phrase breaks…"
        }
        sampleFrame = frame
    }
    private func receive(_ pcm: [Int16]) {
        guard active else { return }
        let now = Date()
        lastBuffer = now
        if hub != nil { speaker.push(pcm) }
        // Show the dedicated wire's input level even between unmute events.
        // A local mic is metered only during live scanner events.
        if (hub != nil || event != nil) && now.timeIntervalSince(meterTime) > 0.12 {
            let power = pcm.reduce(0.0) { $0 + pow(Double($1) / 32768.0, 2) } / Double(pcm.count)
            meter = 10 * log10(max(power, 1e-12))
            meterTime = now
        }
        guard audioOnly || (event != nil && (sampleFrame.map { now.timeIntervalSince($0.time) < 1.5 } ?? false))
        else {
            phrases = PhraseBuffer()
            lab.feed(Array(repeating: 0, count: pcm.count), muted: true)
            return
        }
        lab.feed(pcm)
        for phrase in phrases.accept(pcm) {
            enqueue(phrase, frame: audioOnly ? nil : sampleFrame)
        }
    }

    private func enqueue(_ phrase: Phrase, frame: Frame?) {
        let pcm = phrase.pcm
        if jobs.count >= 8 {
            jobs.removeFirst()
            issue = "Recognition fell behind. One window was skipped."
        }
        let job: ListeningWindow
        if let frame {
            let r = frame.reading
            let origin = [r.channel.isEmpty ? frame.siteLabel : r.channel, r.frequency + " MHz"].filter {
                !$0.isEmpty
            }.joined(separator: " · ")
            job = ListeningWindow(
                pcm: pcm, origin: origin, event: frame.eventStart,
                end: max(frame.eventStart ?? .distantPast, frame.time.addingTimeInterval(-phrase.lag)),
                dwell: max(0, frame.dwell - phrase.lag), offset: 0, boundary: phrase.boundary,
                source: RadioSource(frame))
        } else {
            guard audioOnly else { return }
            job = ListeningWindow(
                pcm: pcm, origin: Self.hubName, event: nil, end: Date().addingTimeInterval(-phrase.lag), dwell: 0,
                offset: 0, boundary: phrase.boundary)
        }
        jobs.append(job)
        run()
    }
    func openFile(_ url: URL) {
        stop()
        clear()
        self.source = url.lastPathComponent
        working = true
        status = "Reading local audio…"
        let token = generation
        worker = Task { @MainActor [weak self] in
            do {
                let parts = try await Task.detached(priority: .userInitiated) {
                    PhraseBuffer.splitFile(try LocalSpeech.read(url))
                }.value
                guard let self, self.generation == token else { return }
                let origin = Date()
                var pos = 0
                for phrase in parts {
                    let end = pos + phrase.pcm.count
                    self.jobs.append(
                        ListeningWindow(
                            pcm: phrase.pcm, origin: url.lastPathComponent, event: nil,
                            end: origin.addingTimeInterval(Double(end) / 16000), dwell: 0,
                            offset: Double(pos) / 16000, boundary: phrase.boundary))
                    pos = end
                }
                self.worker = nil
                self.status = "Transcribing on this Mac…"
                self.run()
            } catch {
                guard let self, self.generation == token else { return }
                self.stop()
                self.issue = error.localizedDescription
            }
        }
    }
    private func run() {
        guard worker == nil, !jobs.isEmpty else { return }
        working = true
        let token = generation
        worker = Task { @MainActor [weak self] in
            guard let self else { return }
            var failures = 0
            while !self.jobs.isEmpty && self.generation == token {
                let job = self.jobs.removeFirst()
                do {
                    let comparison = try await Comparison.evaluate(
                        job.pcm, self.lab.settings, source: job.source, profile: self.lab.profile,
                        method: self.lab.method)
                    guard self.generation == token else { return }
                    let stamp =
                        (job.event != nil || self.audioOnly)
                        ? clock(job.end) : String(format: "+%.1f s", job.offset)
                    let duration = String(format: "%.2f s", Double(job.pcm.count) / 16000)
                    self.lab.count(comparison)
                    self.lab.publish(
                        job.pcm, comparison,
                        stamp + "  ·  " + job.origin + "  ·  " + duration + "  ·  " + job.boundary.rawValue)
                    let value = comparison.transcript(self.lab.preference)
                    failures = 0
                    let linkedWarning = self.noise.accept(
                        event: job.event, end: job.end, duration: value.stats.duration,
                        label: comparison.input.label,
                        dwell: job.dwell)
                    let report = SoundReport(
                        origin: job.origin, event: job.event, end: job.end, offset: job.offset, analysis: value,
                        warning: linkedWarning || (self.audioOnly && self.noise.seconds >= 15),
                        boundary: job.boundary, method: comparison.selected(self.lab.preference))
                    self.reports.insert(report, at: 0)
                    if self.reports.count > 150 { self.reports.removeLast() }
                    if self.saveText, job.event != nil {
                        if let archive = self.archive {
                            do { try archive.save(report) } catch { self.issue = error.localizedDescription }
                        } else {
                            self.issue = "Local archive is unavailable. Results are in memory only."
                        }
                    }
                } catch {
                    guard self.generation == token else { return }
                    // A rejected segment must never become evidence for static.
                    // Keep later queued clips, but do stop on a persistent failure.
                    self.noise = NoiseRun()
                    failures += 1
                    if error is RadioError || failures >= 3 {
                        self.stop()
                        self.issue = "Analysis unavailable. " + error.localizedDescription
                        return
                    }
                    self.issue = "Skipped one audio window. " + error.localizedDescription
                }
            }
            self.working = false
            self.worker = nil
            if !self.active { self.status = "File analysis complete." }
        }
    }
}
