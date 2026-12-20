import Foundation

enum Boundary: String {
    case pause = "Pause"
    case quiet = "Level check"
    case fallback = "Quietest gap"
    case limit = "Time limit"
    case event = "Event end"
    case file = "File end"
}

struct Phrase {
    var pcm: [Int16]
    var boundary: Boundary
    let trailingSamples: Int
    var lag: Double { Double(trailingSamples) / Double(Acoustics.rate) }
}

/// The raw and filtered branches share a single set of sample boundaries.
/// Incoming packets can split a 20 ms analysis frame anywhere.
struct PhraseBuffer {
    static let hop = Acoustics.rate / 50
    static let limit = 12 * 50
    private var buffer = [Int16]()
    private var levels = [Double]()

    mutating func accept(_ samples: [Int16]) -> [Phrase] {
        buffer.append(contentsOf: samples)
        var result = [Phrase]()
        while (levels.count + 1) * Self.hop <= buffer.count {
            let i = levels.count * Self.hop
            var power = 0.0
            for j in i..<(i + Self.hop) {
                let x = Double(buffer[j]) / 32768
                power += x * x
            }
            levels.append(10 * log10(max(1e-12, power / Double(Self.hop))))
            let proposed = phrase_cut(levels: levels)
            let cut: Int
            let boundary: Boundary
            if proposed > 0 {
                cut = proposed
                boundary = cut == levels.count ? .quiet : .pause
            } else if levels.count >= Self.limit {
                cut = quiet_cut(levels: levels)
                boundary = cut == levels.count ? .limit : .fallback
            } else {
                continue
            }
            let count = cut * Self.hop
            result.append(
                Phrase(pcm: Array(buffer.prefix(count)), boundary: boundary, trailingSamples: buffer.count - count)
            )
            buffer.removeFirst(count)
            levels.removeFirst(cut)
        }
        return result
    }

    mutating func finish(_ reason: Boundary = .event) -> Phrase? {
        let tail = buffer
        self = PhraseBuffer()
        return tail.isEmpty ? nil : Phrase(pcm: tail, boundary: reason, trailingSamples: 0)
    }

    static func splitFile(_ samples: [Int16]) -> [Phrase] {
        var parser = PhraseBuffer()
        var parts = [Phrase]()
        for start in stride(from: 0, to: samples.count, by: 8000) {
            parts += parser.accept(Array(samples[start..<min(start + 8000, samples.count)]))
        }
        if let tail = parser.finish(.file) {
            if tail.pcm.count < Acoustics.rate && !parts.isEmpty {
                parts[parts.count - 1].pcm += tail.pcm
                parts[parts.count - 1].boundary = .file
            } else {
                parts.append(tail)
            }
        }
        return parts
    }
}
