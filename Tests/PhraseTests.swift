import XCTest

@testable import Ether

final class PhraseTests: XCTestCase {
    private func block(_ count: Int, quiet: Bool = false) -> [Int16] {
        var samples = [Int16]()
        for i in 0..<count {
            let amplitude: Int16 = quiet ? 30 : (i % 5 == 1 ? 600 : 350)
            samples += [Int16](repeating: amplitude, count: 320)
        }
        return samples
    }
    func testWordCrossingFiveSecondsAndPause() {
        let voice = block(275)
        let pause = block(20, quiet: true)
        let finish = block(129)
        let input = voice + pause + finish
        var reference = [Int]()
        for width in [257, 800, 4096, 16000] {
            var parser = PhraseBuffer()
            var parts = [Phrase]()
            for pos in stride(from: 0, to: input.count, by: width) {
                parts += parser.accept(Array(input[pos..<min(pos + width, input.count)]))
            }
            if let tail = parser.finish() { parts.append(tail) }
            XCTAssertEqual(parts.map(\.boundary), [.pause, .event])
            XCTAssertEqual(parts.first?.pcm.count, 285 * 320)
            XCTAssertTrue(parts.flatMap(\.pcm) == input)
            if !reference.isEmpty { XCTAssertEqual(reference, parts.map { $0.pcm.count }) }
            reference = parts.map { $0.pcm.count }
        }
    }
    func testBreathAndEventEnd() {
        var p = PhraseBuffer()
        let first = block(100) + block(6, quiet: true) + block(20)
        XCTAssertTrue(p.accept(first).isEmpty)
        XCTAssertTrue(p.finish()?.pcm == first)
        let next = block(21, quiet: true)
        XCTAssertTrue(p.accept(next).isEmpty)
        XCTAssertTrue(p.finish()?.pcm == next)
        XCTAssertNil(p.finish())
    }
    func testBacktrackWithinContinuousSpeech() {
        let input = block(538) + block(5, quiet: true) + block(57)
        var p = PhraseBuffer()
        let parts = p.accept(input)
        XCTAssertEqual(parts.map(\.boundary), [.fallback])
        XCTAssertEqual(parts.first?.pcm.count, 540 * 320)
        XCTAssertEqual(parts.first?.lag, 1.2)
        XCTAssertTrue(parts.flatMap(\.pcm) + (p.finish()?.pcm ?? []) == input)
    }
    func testQuietStillReports() {
        var p = PhraseBuffer()
        let result = p.accept([Int16](repeating: 0, count: 16000 * 15))
        XCTAssertEqual(result.map(\.boundary), [.quiet, .quiet, .quiet])
        XCTAssertNil(p.finish())
    }
    func testFilteredPreferenceAndSilenceProtection() {
        let lab = AudioWorkbench()
        XCTAssertTrue(lab.preferFiltered)
        XCTAssertEqual(phrase_cut(levels: [-90.0]), 0)
    }
}
