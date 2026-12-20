import Metal
import XCTest

@testable import Ether

final class LiveScopeTests: XCTestCase {
    func tone(_ n: Int) -> [Int16] {
        (0..<n).map { Int16(14000 * sin(Double($0) * Double.pi / 8)) }
    }

    func testStreamingMatchesWholePhrase() {
        let samples = tone(32113)
        var opts = DSPOptions()
        for variant in 0...4 {
            switch variant {
            case 1: opts.metal = true
            case 2: opts.agc = false
            case 3:
                opts.band = false
                opts.subtraction = false
                opts.wiener = false
            case 4: opts.enabled = false
            default: break
            }
            let reference = SignalProcessor.process(samples, opts).samples
            var stream = SignalProcessor.Stream(opts)
            var out = [Int16]()
            var start = 0
            for block in [1, 255, 256, 257, 79, 800, 1200, 3200, 8000, 40000] {
                let end = min(start + block, samples.count)
                out += stream.push(Array(samples[start..<end]))
                start = end
            }
            out += stream.push([], final: true)
            XCTAssertEqual(out.count, samples.count)
            XCTAssertTrue(out == reference, "packet split altered DSP output for variant \(variant)")
        }
    }

    func testIncrementalFFTAndMute() {
        var analysis = ScopeAnalysis()
        var options = DSPOptions()
        options.enabled = false
        let input = tone(800)
        var slices = [ScopeSlice]()
        for _ in 0..<200 { slices += analysis.accept(input, options: options) }
        XCTAssertEqual(slices.count, 625)
        let spectrum = slices[2].power
        XCTAssertEqual(spectrum.count, 514)
        XCTAssertEqual(spectrum[0..<257], spectrum[257..<514])
        XCTAssertEqual(spectrum[0..<256].indices.max(by: { spectrum[$0] < spectrum[$1] }), 32)
        XCTAssertEqual(spectrum[256], pow(14000.0 / 32768, 2), accuracy: 0.0001)
        _ = analysis.accept(input, options: options)
        let muted = analysis.accept(input, options: options, boundary: true, muted: true)
        XCTAssertEqual(muted.count, 3)
        XCTAssertTrue(muted.allSatisfy { $0.power.allSatisfy { $0 == 0 } })
        let quiet = analysis.accept(Array(repeating: 0, count: 704), options: options, boundary: true)
        XCTAssertTrue(quiet.allSatisfy { $0.power.allSatisfy { $0 == 0 } })
        XCTAssertEqual(quiet.count, 3)
    }

    func testJitterDoesNotStepClock() {
        var clock = ScopeClock()
        var prior = -Double.infinity
        for frame in 0..<3600 {
            let now = Double(frame) / 60
            if frame % 3 == 0 {
                let arrival = now - (frame % 6 == 0 ? 0.008 : 0.001)
                let before = clock.cursor(at: arrival)
                clock.accept(800, at: arrival)
                if frame > 0 { XCTAssertEqual(before, clock.cursor(at: arrival), accuracy: 1e-8) }
            }
            let cursor = clock.cursor(at: now)
            if frame > 0 { XCTAssertEqual(cursor - prior, 62.5 / 60, accuracy: 0.03) }
            prior = cursor
        }
    }

    func testMetalWrapAndFractionalScroll() throws {
        let gpu = try ScopeGPU()
        let off = ScopeSlice(power: Array(repeating: 0, count: 514), rms: .zero)
        let on = ScopeSlice(power: Array(repeating: 0.001, count: 514), rms: .zero)
        for _ in 0..<32 { gpu.append(Array(repeating: off, count: 16)) }
        gpu.append([on, off, off])
        XCTAssertEqual(gpu.written, 515)
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: 625, height: 128, mipmapped: false)
        desc.usage = .renderTarget
        desc.storageMode = .shared
        let texture = try XCTUnwrap(gpu.device.makeTexture(descriptor: desc))
        func plot(_ cursor: Double) throws -> [UInt8] {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].storeAction = .store
            let command = try XCTUnwrap(gpu.queue.makeCommandBuffer())
            let encoder = try XCTUnwrap(command.makeRenderCommandEncoder(descriptor: pass))
            gpu.encode(encoder, cursor: cursor, side: 0, height: 128)
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            XCTAssertNil(command.error)
            var row = [UInt8](repeating: 0, count: 625 * 4)
            texture.getBytes(&row, bytesPerRow: 625 * 4, from: MTLRegionMake2D(0, 100, 625, 1), mipmapLevel: 0)
            return stride(from: 2, to: row.count, by: 4).map { row[$0] }
        }
        let a = try plot(512.25)
        let b = try plot(512.75)
        let c = try plot(512.5)
        XCTAssertGreaterThan(a[624], 175)
        XCTAssertEqual(a[622], 9, accuracy: 1)
        XCTAssertEqual(b[623], a[624])
        XCTAssertLessThan(c[624], a[624])
        XCTAssertGreaterThan(c[624], b[624])
        gpu.reset()
        let blank = try plot(0)
        XCTAssertTrue(blank.allSatisfy { $0 == 9 })
    }

    @MainActor func testHoldAndPublishLeaveHistoryRunning() async throws {
        let lab = AudioWorkbench()
        let gpu = try XCTUnwrap(lab.live.gpu)
        let pcm = [Int16](repeating: 0, count: 16000)
        let result = try await Comparison.evaluate(pcm, DSPOptions())
        lab.feed(pcm)
        for _ in 0..<100 where gpu.written == 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        let initial = gpu.written
        XCTAssertGreaterThan(initial, 0)
        lab.publish(pcm, result, "one")
        XCTAssertEqual(gpu.written, initial)
        lab.toggleFreeze()
        lab.live.markBoundary()
        lab.feed(pcm, muted: true)
        lab.publish(pcm, result, "two")
        for _ in 0..<100 where gpu.written == initial { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(lab.stamp, "one")
        XCTAssertEqual(gpu.written, 125)
        lab.toggleFreeze()
        XCTAssertEqual(lab.stamp, "two")
        XCTAssertEqual(gpu.written, 125)
        lab.feed(pcm)
        lab.reset()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(gpu.written, 0)
    }
}
