import Foundation
import Testing
@testable import AutauCore

struct CoalesceTests {
    private func tone(delay: Int = 0, harmonic: Double = 0) -> [Float] {
        (0..<4096).map { i in
            let phase = 2 * Double.pi * Double(i - delay) / 200
            return Float(0.3 * sin(phase) + harmonic * sin(phase * 4))
        }
    }

    @Test func alignPeriodicOverlap() {
        let signal = tone()
        let overlap = signal[200..<3200]
        for delay in [-34, 0, 35] {
            #expect(Coalesce.phaseLag(overlap, tone(delay: delay), at: 200) == delay)
        }
        #expect(Coalesce.phaseLag(overlap.prefix(79), signal, at: 0) == 0)
    }

    @Test func morphOnlyVoicedOverlap() {
        let fade = 512..<3512
        let original = tone(harmonic: 0.04)
        var a = original
        var b = [Float](repeating: 0, count: a.count)
        Coalesce.morph(&a, &b, start: 312, fade: fade)
        #expect(a == original)
        #expect(b.allSatisfy { $0 == 0 })

        b = tone(harmonic: 0.25)
        let before = b
        Coalesce.morph(&a, &b, start: 312, fade: fade)
        for (input, output, range) in [(original, a, fade), (before, b, 200..<3200)] {
            #expect(input[..<range.lowerBound] == output[..<range.lowerBound])
            #expect(input[range.upperBound...] == output[range.upperBound...])
            let changes = zip(input[range], output[range]).map { abs($0 - $1) }
            #expect(changes.contains { $0 > 0.01 })
            let ratio = Coalesce.energy(output[range]) / Coalesce.energy(input[range])
            #expect((0.95...1.05).contains(ratio))
        }
    }

    @Test func limitPeaks() {
        var samples: [Float] = [.nan, .infinity, -2, -0.95, 0, 0.75, 0.95, 2]
        Coalesce.softClip(&samples)
        let limit: Float = 32767.0 / 32768
        #expect(samples == [0, 0, -limit, -0.95, 0, 0.75, 0.95, limit])
    }
}
