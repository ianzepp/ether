import MetalKit
import SwiftUI

// Monotonic sample time, in 16 ms columns. Reserve 360 ms for the filter's
// 200 ms level block, overlap, transport jitter and interpolation lookahead.
// Only packet arrival adjusts the rate. Both plots read the same clock.
struct ScopeClock {
    static let rate = 16000.0 / 256
    private var anchor: Double?
    private var position = 0.0
    private var speed = 1.0
    private var received = 0

    func cursor(at time: Double) -> Double {
        guard let anchor else { return -1 }
        return position + max(0, time - anchor) * Self.rate * speed
    }

    mutating func accept(_ samples: Int, at time: Double) {
        received += samples
        let target = (Double(received) / 16000 - 0.36) * Self.rate
        let current = cursor(at: time)
        if anchor == nil || abs(current - target) > Self.rate {
            position = target
            speed = 1
        } else {
            position = current
            speed = 1 + min(0.025, max(-0.025, (target - current) / (2 * Self.rate)))
        }
        anchor = time
    }
}

struct ScopeSlice {
    static let count = 514
    let power: [Float]
    let rms: SIMD2<Double>
}

// Confined to the analysis queue. Pair delayed DSP output with the exact
// same input sample indices. No audio or adaptive state crosses a radio event.
struct ScopeAnalysis {
    private var filter: SignalProcessor.Stream?
    private var raw = [Int16]()
    private var filtered = [Int16]()
    private var previous = [[Double]](repeating: [Double](repeating: 0, count: 256), count: 2)
    private var gap = 0

    mutating func accept(_ pcm: [Int16], options: DSPOptions, boundary: Bool = false, muted: Bool = false)
        -> [ScopeSlice]
    {
        var result = [ScopeSlice]()
        if filter != nil && (boundary || muted || filter?.options != options) {
            filtered += filter!.push([], final: true)
            result += drain()
            // A partial hop is a gap, never a blend of two channels.
            gap = raw.count
            raw.removeAll()
            filtered.removeAll()
            previous = [[Double]](repeating: [Double](repeating: 0, count: 256), count: 2)
            filter = nil
        }
        if muted {
            gap += pcm.count
            let blank = ScopeSlice(power: Array(repeating: 0, count: ScopeSlice.count), rms: .zero)
            result += Array(repeating: blank, count: gap / 256)
            gap %= 256
        } else {
            if filter == nil {
                filter = SignalProcessor.Stream(options)
                raw = Array(repeating: 0, count: gap)
                filtered = raw
                gap = 0
            }
            raw += pcm
            filtered += filter!.push(pcm)
            result += drain()
        }
        return result
    }

    private mutating func drain() -> [ScopeSlice] {
        let complete = filtered.count / 256 * 256
        guard complete > 0 else { return [] }
        var slices = [ScopeSlice]()
        var re = [Double](repeating: 0, count: 512)
        var im = re
        for start in stride(from: 0, to: complete, by: 256) {
            var power = [Float]()
            power.reserveCapacity(ScopeSlice.count)
            var rms = SIMD2<Double>.zero
            for side in 0...1 {
                let pcm = side == 0 ? raw : filtered
                let hop = pcm[start..<start + 256].map { Double($0) / 32768 }
                SignalProcessor.analyze(previous[side] + hop, 0, &re, &im)
                previous[side] = hop
                var peak = 0.0
                for k in 0..<256 {
                    power.append(Float((re[k] * re[k] + im[k] * im[k]) / 26560))
                    let square = hop[k] * hop[k]
                    peak = max(peak, square)
                    rms[side] += square / 256
                }
                power.append(Float(peak))
            }
            slices.append(ScopeSlice(power: power, rms: rms))
        }
        raw.removeFirst(complete)
        filtered.removeFirst(complete)
        return slices
    }
}

// All appends and draws share one ordered Metal queue. The CPU never
// overwrites a slot that an in-flight frame could still be reading.
final class ScopeGPU {
    static let capacity = 512
    let device: MTLDevice
    let queue: MTLCommandQueue
    let ring: MTLBuffer
    let render: MTLRenderPipelineState
    private let compute: MTLComputePipelineState
    private(set) var written = 0

    init() throws {
        guard let gpu = MTLCreateSystemDefaultDevice(), let queue = gpu.makeCommandQueue(),
            let ring = gpu.makeBuffer(
                length: Self.capacity * ScopeSlice.count * MemoryLayout<Float>.stride,
                options: .storageModePrivate)
        else { throw RadioError("Metal scope unavailable.") }
        device = gpu
        self.queue = queue
        self.ring = ring
        let kernel = try gpu.makeLibrary(
            source: String(decoding: Asset.data("Scope.metal"), as: UTF8.self), options: nil)
        guard let function = kernel.makeFunction(name: "kir_k0") else { throw RadioError("Missing dB kernel.") }
        compute = try gpu.makeComputePipelineState(function: function)
        let shader = try gpu.makeLibrary(
            source: String(decoding: Asset.data("ScopePlot.metal"), as: UTF8.self), options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = shader.makeFunction(name: "scopeVertex")
        descriptor.fragmentFunction = shader.makeFunction(name: "scopeFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        render = try gpu.makeRenderPipelineState(descriptor: descriptor)
    }

    func reset() { written = 0 }

    func append(_ slices: [ScopeSlice]) {
        guard !slices.isEmpty, let command = queue.makeCommandBuffer(),
            let encoder = command.makeComputeCommandEncoder()
        else { return }
        encoder.setComputePipelineState(compute)
        let bytes = ScopeSlice.count * MemoryLayout<Float>.stride
        for slice in slices {
            slice.power.withUnsafeBytes { p in
                encoder.setBytes(p.baseAddress!, length: bytes, index: 0)
            }
            encoder.setBuffer(ring, offset: written % Self.capacity * bytes, index: 1)
            encoder.dispatchThreadgroups(
                MTLSize(width: 5, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
            written += 1
        }
        encoder.endEncoding()
        command.commit()
    }

    func encode(_ encoder: MTLRenderCommandEncoder, cursor: Double, side: Int, height: CGFloat) {
        // Reduce before converting to float so a long session keeps subpixel precision.
        let end = min(cursor, Double(written - 1))
        var params = SIMD4<Float>(
            Float(end.truncatingRemainder(dividingBy: Double(Self.capacity))),
            Float(min(end, 313)), Float(side), Float(height))
        encoder.setRenderPipelineState(render)
        encoder.setFragmentBuffer(ring, offset: 0, index: 0)
        encoder.setFragmentBytes(&params, length: MemoryLayout.size(ofValue: params), index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}

final class ScopeWorker {
    private let queue = DispatchQueue(label: "Ether.live.fft", qos: .userInitiated)
    private var analysis = ScopeAnalysis()
    func submit(
        _ pcm: [Int16], _ settings: DSPOptions, boundary: Bool, muted: Bool,
        deliver: @escaping ([ScopeSlice]) -> Void
    ) {
        queue.async { [self] in
            let slices = analysis.accept(pcm, options: settings, boundary: boundary, muted: muted)
            if !slices.isEmpty { DispatchQueue.main.async { deliver(slices) } }
        }
    }
}

final class LiveScope: ObservableObject {
    let gpu = try? ScopeGPU()
    @MainActor lazy var display = ScopeDisplay()
    private var lastCursor = -1.0
    private var worker = ScopeWorker()
    private var clock = ScopeClock()
    private var boundary = false
    private var levels = [SIMD2<Double>](repeating: .zero, count: ScopeGPU.capacity)
    @Published private(set) var db = SIMD2<Double>(repeating: -120)
    @Published private(set) var fps = 0
    private var frameStart = 0.0
    private var frames = 0
    private var lastMeter = 0.0
    func markBoundary() { boundary = true }
    func reset() {
        worker = ScopeWorker()
        clock = ScopeClock()
        lastCursor = -1
        boundary = false
        gpu?.reset()
        db = SIMD2(repeating: -120)
        fps = 0
        frames = 0
        frameStart = 0
    }
    func feed(_ pcm: [Int16], settings: DSPOptions, muted: Bool = false) {
        guard let gpu else { return }
        clock.accept(pcm.count, at: CACurrentMediaTime())
        worker.submit(pcm, settings, boundary: boundary, muted: muted) { [weak self, weak worker] slices in
            guard let self, self.worker === worker else { return }
            for (i, slice) in slices.enumerated() {
                self.levels[(gpu.written + i) % ScopeGPU.capacity] = slice.rms
            }
            gpu.append(slices)
        }
        boundary = false
    }
    // A delayed packet can re-anchor the clock after a stall. Never rewind
    // pixels that have already reached the right edge.
    func cursor(_ time: Double) -> Double {
        lastCursor = max(lastCursor, min(clock.cursor(at: time), Double((gpu?.written ?? 0) - 1)))
        return lastCursor
    }

    func beginDrawing() {
        frames = 0
        frameStart = 0
    }

    func didDraw(at now: Double) {
        if frameStart == 0 || now - frameStart > 2 {
            frameStart = now
            frames = 0
        } else {
            frames += 1
        }
        if now - frameStart >= 1 {
            fps = Int((Double(frames) / (now - frameStart)).rounded())
            frames = 0
            frameStart = now
        }
        guard let gpu, now - lastMeter >= 0.12 else { return }
        lastMeter = now
        let end = Int(min(cursor(now), Double(gpu.written - 1)))
        guard end >= 0 else { return }
        let start = max(0, end - 11)
        var level = SIMD2<Double>.zero
        for i in start...end { level += levels[i % ScopeGPU.capacity] }
        level /= Double(end - start + 1)
        db = SIMD2(10 * log10(max(1e-12, level.x)), 10 * log10(max(1e-12, level.y)))
    }
}

// One callback supplies the same presentation time to both views, even
// if one drawable takes longer to acquire. No link runs for hidden plots.
@MainActor final class ScopeDisplay: NSObject {
    private weak var original: StreamingPlot.Plot?
    private weak var processed: StreamingPlot.Plot?
    private var link: CADisplayLink?

    func attach(_ view: StreamingPlot.Plot) {
        if view.side == 0 { original = view } else { processed = view }
        guard link == nil, let original, processed != nil else { return }
        original.scope?.beginDrawing()
        let display = original.displayLink(target: self, selector: #selector(tick(_:)))
        display.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        display.add(to: .main, forMode: .common)
        link = display
    }

    func detach(_ view: StreamingPlot.Plot) {
        if original === view { original = nil }
        if processed === view { processed = nil }
        if original == nil || processed == nil {
            link?.invalidate()
            link = nil
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let original, let processed, let scope = original.scope, let gpu = scope.gpu else {
            link.invalidate()
            self.link = nil
            return
        }
        guard original.window?.occlusionState.contains(.visible) == true,
            let command = gpu.queue.makeCommandBuffer()
        else { return }
        let position = scope.cursor(link.targetTimestamp)
        let first = original.encode(command, gpu: gpu, cursor: position)
        let second = processed.encode(command, gpu: gpu, cursor: position)
        command.commit()
        if first && second { scope.didDraw(at: CACurrentMediaTime()) }
    }
}

struct StreamingPlot: NSViewRepresentable {
    let scope: LiveScope
    let side: Int

    final class Plot: MTKView {
        var scope: LiveScope?
        var side = 0
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { scope?.display.detach(self) } else { scope?.display.attach(self) }
        }

        func encode(_ command: MTLCommandBuffer, gpu: ScopeGPU, cursor: Double) -> Bool {
            guard bounds.height > 0, let layer = layer as? CAMetalLayer, let drawable = layer.nextDrawable() else {
                return false
            }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return false }
            gpu.encode(encoder, cursor: cursor, side: side, height: bounds.height)
            encoder.endEncoding()
            command.present(drawable)
            return true
        }
    }
    func makeNSView(context: Context) -> Plot {
        let view = Plot(frame: .zero, device: scope.gpu?.device)
        view.scope = scope
        view.side = side
        view.enableSetNeedsDisplay = false
        view.isPaused = true
        return view
    }
    func updateNSView(_ view: Plot, context: Context) {
        if view.scope !== scope || view.side != side {
            view.scope?.display.detach(view)
            view.scope = scope
            view.side = side
            if view.window != nil { scope.display.attach(view) }
        }
    }
    static func dismantleNSView(_ view: Plot, coordinator: ()) {
        view.scope?.display.detach(view)
        view.scope = nil
    }
}
