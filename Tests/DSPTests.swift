import RadioDSP
import XCTest

@testable import Ether

final class DSPTests: XCTestCase {
    func testGPUParityAndTiming() throws {
        let device = try SpectralMetal()
        let n = 314 * 257
        let p = (0..<n).map { Double($0 % 101) / 100.0 }
        let noise = (0..<n).map { Double(($0 + 3) % 49) / 50.0 }
        var cpu = [Double](repeating: 0, count: n)
        var ct = [Double]()
        var gt = [Double]()
        for i in 0..<23 {
            let before = ProcessInfo.processInfo.systemUptime
            gains(power: p, noise: noise, output: &cpu, subtract: 0.42, wiener: 0.37)
            let middle = ProcessInfo.processInfo.systemUptime
            let result = try device.gains(p, noise, 0.42, 0.37)
            let end = ProcessInfo.processInfo.systemUptime
            if i > 1 {
                ct.append(middle - before)
                gt.append(end - middle)
            }
            if i == 0 {
                XCTAssertEqual(result.0.count, n)
                var diff = 0.0
                for j in 0..<n { diff = max(diff, abs(cpu[j] - result.0[j])) }
                print("DSP maximum Metal/CPU gain difference", diff)
                XCTAssertLessThan(diff, 0.00001)
            }
        }
        print(
            "DSP spectral gain median in ms with transfers, CPU", ct.sorted()[10] * 1000, "Metal",
            gt.sorted()[10] * 1000)
    }
}

extension DSPTests {
    func testFFTRoundTripAndBin() {
        let x = (0..<512).map { 0.3 * cos(2 * Double.pi * Double($0) / 16) + 0.05 }
        var r = x
        var im = [Double](repeating: 0, count: 512)
        SignalProcessor.fft(&r, &im)
        XCTAssertEqual(r[0], 25.6, accuracy: 1e-8)
        XCTAssertEqual(r[32], 76.8, accuracy: 1e-8)
        SignalProcessor.fft(&r, &im, inverse: true)
        for i in 0..<512 {
            XCTAssertEqual(x[i], r[i], accuracy: 1e-9)
            XCTAssertEqual(im[i], 0, accuracy: 1e-9)
        }
    }
    func testStagesAndTime() {
        let sample = (0..<80000).map { Int16(3000 * sin(2 * Double.pi * Double($0) * 0.0625) + 500) }
        var bare = DSPOptions()
        bare.dc = false
        bare.band = false
        bare.subtraction = false
        bare.wiener = false
        bare.agc = false
        bare.hum = false
        XCTAssertEqual(SignalProcessor.process(sample, bare).samples, sample)
        var settings = bare
        settings.dc = true
        let constant = SignalProcessor.process([Int16](repeating: 1234, count: 3000), settings).samples
        XCTAssertTrue(constant.allSatisfy { $0 == 0 })
        settings = bare
        settings.hum = true
        let hum = (0..<32000).map { Int16(5000 * sin(Double($0) * 2 * Double.pi * 60 / 16000)) }
        let clean = SignalProcessor.process(hum, settings)
        XCTAssertLessThan(clean.samples.suffix(4000).map { abs(Int($0)) }.max()!, 3)
        settings = bare
        settings.band = true
        let wave = sample.map { $0 - 500 }
        let pass = SignalProcessor.process(wave, settings).samples
        XCTAssertEqual(pass.count, wave.count)
        XCTAssertLessThan(zip(pass, wave).dropFirst(512).dropLast(512).map { abs(Int($0) - Int($1)) }.max()!, 4)
        let stop = (0..<16000).map { Int16(6000 * sin(Double($0) * 2 * Double.pi * 6000 / 16000)) }
        let filtered = SignalProcessor.process(stop, settings)
        XCTAssertLessThan(filtered.samples.dropFirst(512).dropLast(512).map { abs(Int($0)) }.max()!, 4)
        settings = bare
        settings.agc = true
        let leveled = SignalProcessor.process(wave, settings)
        XCTAssertGreaterThan(leveled.samples.max()!, wave.max()!)
        for size in [1, 200, 511, 512, 513, 27001] {
            settings = bare
            settings.wiener = true
            settings.smoothing = 0
            let raw = Array(sample.prefix(size))
            XCTAssertEqual(SignalProcessor.process(raw, settings).samples, raw)
        }
        let full = SignalProcessor.process(sample, DSPOptions())
        print("DSP total 5s on CPU", full.measurement)
        XCTAssertEqual(full.samples.count, sample.count)
    }
}

extension DSPTests {
    func testNoiseReductionAndRawVerdict() async throws {
        guard let dir = ProcessInfo.processInfo.environment["ETHER_AUDIO_TESTS"] else {
            throw XCTSkip("Supply synthetic audio fixtures.")
        }
        let folder = URL(fileURLWithPath: dir)
        let noise = try LocalSpeech.read(folder.appendingPathComponent("radio_noise.wav"))
        let speech = try LocalSpeech.read(folder.appendingPathComponent("reference.wav"))
        var options = DSPOptions()
        options.dc = false
        options.hum = false
        options.band = false
        options.agc = false
        let clean = SignalProcessor.process(noise, options)
        let before = Acoustics(noise)
        let after = Acoustics(clean.samples)
        print("Stationary radio noise input and output levels", before.level, after.level)
        XCTAssertLessThan(after.level, before.level - 1)
        options.metal = true
        let gpu = SignalProcessor.process(noise, options)
        XCTAssertEqual(gpu.measurement.backend, "CPU + Metal")
        let maxError = zip(gpu.samples, clean.samples).map { abs(Int($0) - Int($1)) }.max()
        XCTAssertLessThanOrEqual(maxError ?? 10, 1)
        let pair = try await Comparison.evaluate(noise, DSPOptions())
        XCTAssertEqual(pair.input.label, "Steady noise")
        XCTAssertEqual(pair.chosen(preferFiltered: true).label, "Steady noise")
        XCTAssertEqual(pair.chosen(preferFiltered: true).stats.level, before.level, accuracy: 1e-9)
        let talk = try await Comparison.evaluate(speech, DSPOptions())
        XCTAssertTrue(talk.input.text.lowercased().contains("weather"))
        XCTAssertTrue(talk.filtered?.text.lowercased().contains("weather") == true)
        XCTAssertEqual(talk.chosen(preferFiltered: true).stats.level, talk.input.stats.level)
        XCTAssertFalse(talk.useProcessed(preferFiltered: false))
        XCTAssertTrue(talk.useProcessed(preferFiltered: true))
        XCTAssertNotNil(talk.scope.filtered.image)
        let missed = LocalResult(text: "", voice: true, stats: talk.input.stats)
        let secondChance = Comparison(
            input: missed, filtered: talk.filtered, failure: nil, scope: talk.scope, asrMS: 0)
        XCTAssertTrue(secondChance.useProcessed(preferFiltered: false))
        let falsePositive = Comparison(
            input: pair.input, filtered: talk.filtered, failure: nil, scope: talk.scope, asrMS: 0)
        XCTAssertFalse(falsePositive.useProcessed(preferFiltered: true))
    }

    @MainActor func testHeldPreviewIsNotNewInput() async throws {
        let lab = AudioWorkbench()
        let pcm = [Int16](repeating: 0, count: 16000)
        let first = try await Comparison.evaluate(pcm, DSPOptions())
        lab.publish(pcm, first, "first")
        lab.settings.enabled = false
        XCTAssertTrue(lab.frozen)
        lab.publish(pcm, first, "second")
        XCTAssertEqual(lab.stamp, "first")
        for _ in 0..<30 {
            if !lab.recalculating { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(lab.scope?.performance.backend, "Bypass")
        lab.toggleFreeze()
        XCTAssertFalse(lab.frozen)
        XCTAssertEqual(lab.stamp, "second")
        for _ in 0..<30 {
            if !lab.recalculating {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        XCTAssertEqual(lab.scope?.performance.backend, "Bypass")
        XCTAssertFalse(lab.frozen)
        lab.reset()
        XCTAssertNil(lab.pair)
    }
}
