import Foundation
import RadioDSP

struct DSPOptions: Equatable {
    var enabled = true
    var dc = true
    var hum = true
    var mains = 60
    var band = true
    var low = 240.0
    var high = 3600.0
    var subtraction = true
    var attenuation = 0.42
    var wiener = true
    var smoothing = 0.32
    var agc = true
    var target = -21.0
    var metal = false
    var bypass: Bool { !enabled || !(dc || hum || band || subtraction || wiener || agc) }
}

struct DSPMeasurement {
    let ms, cpuMS, gpuMS: Double
    let backend: String
}

struct DSPOutput {
    let samples: [Int16]
    let measurement: DSPMeasurement
}

enum SignalProcessor {
    static let n = 512, hop = 256, bins = 257
    static let window = (0..<512).map { sin(Double.pi * (Double($0) + 0.5) / 512) }
    static let cosines = (0..<256).map { cos(Double.pi * Double($0) / 256) }
    static let sines = (0..<256).map { sin(Double.pi * Double($0) / 256) }
    static let reverse = (0..<512).map { index -> Int in
        var j = 0
        for bit in 0..<9 { j = (j << 1) | ((index >> bit) & 1) }
        return j
    }
    static func fft(_ r: inout [Double], _ i: inout [Double], inverse: Bool = false) {
        fft512(re: &r, im: &i, reversed: reverse, cosines: cosines, sines: sines, inverse: inverse)
    }

    // Half-overlap sine windows square to a partition of unity. One hop
    // of padding on both ends keeps boundary samples at full weight.
    static func analyze(_ input: [Double], _ start: Int, _ r: inout [Double], _ im: inout [Double]) {
        for i in 0..<n {
            let j = start + i
            r[i] = (j >= 0 && j < input.count) ? input[j] * window[i] : 0
            im[i] = 0
        }
        fft(&r, &im)
    }

    static func process(_ samples: [Int16], _ options: DSPOptions) -> DSPOutput {
        guard !samples.isEmpty, !options.bypass else {
            return DSPOutput(
                samples: samples, measurement: DSPMeasurement(ms: 0, cpuMS: 0, gpuMS: 0, backend: "Bypass"))
        }
        let tick = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        var stream = Stream(options)
        let output = stream.push(samples, final: true)
        let cpuMS = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpu) / 1e6
        let ms = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - tick) / 1e6
        return DSPOutput(
            samples: output,
            measurement: DSPMeasurement(ms: ms, cpuMS: cpuMS, gpuMS: stream.gpuMS, backend: stream.backend))
    }

    // A recognition window runs this once with final=true. The live graph
    // keeps the same recurrence, overlap and 200 ms gain blocks across packets.
    struct Stream {
        let options: DSPOptions
        private var memory = [Double](repeating: 0, count: 14)
        private var first = true
        private var pending = [Double](repeating: 0, count: hop)
        private var overlap = [Double](repeating: 0, count: hop)
        private var frame = 0
        private var estimate = [Double](repeating: 0, count: bins)
        private var ceiling = [Double](repeating: 0, count: bins)
        private var history = [[Double]]()
        private var smooth = [Double](repeating: 1, count: bins)
        private var levelBuffer = [Double]()
        private var last = -1.0
        private(set) var gpuMS = 0.0
        private(set) var backend = "CPU"

        init(_ options: DSPOptions) { self.options = options }

        mutating func push(_ samples: [Int16], final: Bool = false) -> [Int16] {
            if options.bypass { return samples }
            var values = samples.map { Double($0) / 32768 }
            if options.dc { reject_dc(samples: &values, memory: &memory, first: first) }
            first = first && values.isEmpty
            if options.hum {
                for i in 1...3 {
                    notch(samples: &values, hz: Double(options.mains * i), memory: &memory, slot: 2 + 4 * (i - 1))
                }
            }
            if options.band || options.subtraction || options.wiener {
                pending.append(contentsOf: values)
                values = spectral(final: final)
            }
            if options.agc {
                levelBuffer.append(contentsOf: values)
                let count = final ? levelBuffer.count : levelBuffer.count / 3200 * 3200
                values = Array(levelBuffer.prefix(count))
                levelBuffer.removeFirst(count)
                let target = pow(10, options.target / 20)
                for start in stride(from: 0, to: values.count, by: 3200) {
                    let end = min(values.count, start + 3200)
                    var p = 0.0
                    var peak = 0.0
                    for i in start..<end {
                        p += values[i] * values[i]
                        peak = max(peak, abs(values[i]))
                    }
                    let rms = sqrt(p / Double(end - start))
                    let next = level_gain(rms: rms, peak: peak, target: target, previous: last)
                    let from = last < 0 ? next : last
                    let ceiling = 0.95 / max(peak, 1e-10)
                    for i in start..<end {
                        let amount = Double(i + 1 - start) / Double(end - start)
                        values[i] *= min(ceiling, from + (next - from) * amount)
                    }
                    last = next
                }
            }
            return values.map { Int16(clamping: Int(($0 * 32768).rounded())) }
        }

        private mutating func spectral(final: Bool) -> [Double] {
            let frames = final ? (pending.count + hop - 1) / hop : pending.count / hop - 1
            guard frames > 0 else { return [] }
            var reals = [[Double]]()
            var imags = [[Double]]()
            var power = [Double]()
            power.reserveCapacity(frames * bins)
            var floor = [Double]()
            floor.reserveCapacity(frames * bins)
            var energy = estimate
            for index in 0..<frames {
                let f = frame + index
                var r = [Double](repeating: 0, count: n)
                var im = r
                analyze(pending, index * hop, &r, &im)
                reals.append(r)
                imags.append(im)
                for k in 0..<bins { energy[k] = r[k] * r[k] + im[k] * im[k] }
                power.append(contentsOf: energy)
                // A low percentile from the preceding ~0.8s controls adaptation.
                history.append(energy)
                if history.count > 50 { history.removeFirst() }
                if f == 0 {
                    for k in 0..<bins {
                        estimate[k] = energy[k] * 0.3
                        ceiling[k] = energy[k] * 2
                    }
                } else if f % 8 == 1 {
                    for k in 0..<bins {
                        let sorted = history.map { $0[k] }.sorted()
                        ceiling[k] = max(1e-15, sorted[sorted.count / 5] * 3.0)
                    }
                }
                track_floor(estimate: &estimate, power: energy, ceiling: ceiling)
                floor.append(contentsOf: estimate)
            }
            var weights = [Double](repeating: 1, count: power.count)
            let sub = options.subtraction ? options.attenuation : 0
            let w = options.wiener ? options.smoothing : 0
            if sub > 0 || w > 0 {
                if options.metal, let gpu = SpectralMetal.shared, let result = try? gpu.gains(power, floor, sub, w)
                {
                    weights = result.0
                    gpuMS = result.1 * 1000
                    backend = "CPU + Metal"
                } else {
                    if options.metal { backend = "CPU fallback" }
                    gains(power: power, noise: floor, output: &weights, subtract: sub, wiener: w)
                }
            }
            let pass = (0..<bins).map {
                options.band ? passband(hz: Double($0) * 31.25, low: options.low, high: options.high) : 1.0
            }
            var reconstructed = [Double]()
            reconstructed.reserveCapacity(frames * hop)
            for f in 0..<frames {
                var r = reals[f]
                var im = imags[f]
                for k in 0..<bins {
                    let i = f * bins + k
                    let mean =
                        (weights[max(f * bins, i - 1)] + 2 * weights[i] + weights[min(i + 1, (f + 1) * bins - 1)])
                        * 0.25
                    smooth[k] = frame + f == 0 ? mean : 0.38 * smooth[k] + 0.62 * mean
                    let gain = pass[k] * smooth[k]
                    r[k] *= gain
                    im[k] *= gain
                    if k > 0 && k < 256 {
                        r[n - k] = r[k]
                        im[n - k] = -im[k]
                    }
                }
                fft(&r, &im, inverse: true)
                if frame + f > 0 {
                    let length = min(hop, pending.count - f * hop)
                    for j in 0..<length { reconstructed.append(overlap[j] + window[j] * r[j]) }
                }
                for j in 0..<hop { overlap[j] = window[hop + j] * r[hop + j] }
            }
            pending.removeFirst(min(pending.count, frames * hop))
            frame += frames
            return reconstructed
        }
    }
}
