import AVFoundation
import RadioDSP

struct MonitorFilter {
    private var memory = [Double](repeating: 0, count: 6)
    private var mix = 1.0
    // Four-pole Butterworth low cut and a narrow notch at the measured
    // cable tone. Keep processing in bypass for click-free A/B transitions.
    mutating func process(_ samples: [Int16], enabled: Bool) -> [Double] {
        var x = samples.map { Double($0) }
        monitor_filter(samples: &x, memory: &memory, slot: 0, hz: 220, quality: 0.5411961, highpass: true)
        monitor_filter(samples: &x, memory: &memory, slot: 2, hz: 220, quality: 1.306563, highpass: true)
        monitor_filter(samples: &x, memory: &memory, slot: 4, hz: 375, quality: 32, highpass: false)
        for i in x.indices {
            mix = enabled ? min(1, mix + 1.0 / 160) : max(0, mix - 1.0 / 160)
            x[i] = mix * x[i] + (1 - mix) * Double(samples[i])
        }
        return x
    }
}

/// Low-latency local monitoring for the dedicated Hub cable only. No microphone
/// graph is created. macOS owns the output route, volume and mute state.
final class Speaker: ObservableObject {
    private let engine = AVAudioEngine()
    private var filter = MonitorFilter()
    @Published var humCut = true
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
    private var generation = 0
    private var pending = 0
    private var attached = false
    private var started = false
    @Published private(set) var enabled = false
    @Published private(set) var rendered = false
    @Published private(set) var error = ""
    @Published var level: Double = 0.45 {
        didSet { player.volume = Float(max(0, min(level, 1))) }
    }

    func start() {
        guard !enabled else { return }
        error = ""
        if !attached {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            attached = true
        }
        do {
            let output = engine.outputNode.outputFormat(forBus: 0)
            guard output.sampleRate > 0, output.channelCount > 0 else {
                throw RadioError("No output device available.")
            }
            player.volume = Float(level)
            engine.prepare()
            try engine.start()
            enabled = true
        } catch {
            stop()
            self.error = error.localizedDescription
        }
    }
    func stop() {
        generation += 1
        if attached {
            player.stop()
            engine.stop()
        }
        pending = 0
        filter = MonitorFilter()
        started = false
        enabled = false
        rendered = false
    }
    // Scanner headphone output is typically around -42 dBFS. Apply modest
    // software gain with a soft ceiling for bursts, only on the monitor copy.
    static func monitorSample(_ value: Int16) -> Float {
        tanhf(Float(value) * (12.0 / 32768.0))
    }

    func push(_ samples: [Int16]) {
        guard enabled, !samples.isEmpty else { return }
        guard engine.isRunning else {
            stop()
            error = "Audio output changed. Start the speaker again."
            return
        }
        // 50 ms per Hub packet. Bound queue growth after a network stall.
        if pending >= 8 {
            generation += 1
            player.stop()
            pending = 0
            started = false
            rendered = false
        }
        let count = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
            let dst = buffer.floatChannelData?[0]
        else { return }
        buffer.frameLength = count
        let clean = filter.process(samples, enabled: humCut)
        for i in samples.indices { dst[i] = Self.monitorSample(Int16(clamping: Int(clean[i].rounded()))) }
        pending += 1
        let token = generation
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.generation == token, self.enabled else { return }
                self.pending = max(0, self.pending - 1)
                if !self.rendered { self.rendered = true }
            }
        }
        if !started && pending >= 3 {
            started = true
            player.play()
        }
    }
}
