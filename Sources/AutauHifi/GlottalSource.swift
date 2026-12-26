// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Analysis/GlottalRd.cs
import AutauCore
import Foundation

/// The shape of the glottal source, described by the single parameter Rd: lower for a tense, bright voice.
enum GlottalSource {
    static let range = 0.02...3.0
    /// The highest harmonic that the fit looks at, in Hz.
    static let highestFit = 8000.0
    private static let mostHarmonics = 80

    private static let grid = (0..<64).map { range.lowerBound + (range.upperBound - range.lowerBound) * Double($0) / 63 }
    /// Power per harmonic for each of the grid. The shape over harmonics is the same for all pitches below 800 Hz.
    private static let power = grid.map { rd in shape(rd: rd, f0: 200, count: mostHarmonics).map { $0 * $0 } }

    /// Amplitudes of the harmonics in the glottal flow, relative to the first one.
    static func shape(rd: Double, f0: Double, count: Int) -> [Double] {
        let spectrum = LFModel(rd: rd, period: 1 / f0).spectrum(at: (0..<count).map { Double($0 + 1) * f0 })
        guard let first = spectrum.first, first > 0 else { return .init(repeating: 1, count: count) }
        return spectrum.enumerated().map { $1 / Double($0 + 1) / first }
    }

    /// What the lips do to a frequency.
    static func lipGain(_ hz: Double) -> Double {
        let resistance = 128 / (9 * Double.pi * .pi)
        let inductance = 8 * 0.015 / (3 * Double.pi * 340)
        let reactance = 2 * .pi * hz * inductance
        return reactance * resistance / (resistance * resistance + reactance * reactance).squareRoot()
    }

    /// The Rd that explains the amplitudes of the harmonics of `f0` best.
    static func fit(_ amplitudes: [Double], f0: Double) -> Double {
        let count = min(amplitudes.count, mostHarmonics)
        guard count > 1 else { return 1 }
        let measured = (0..<count).map { k -> Double in
            let amplitude = amplitudes[k] / lipGain(Double(k + 1) * f0)
            return amplitude * amplitude + 1e-20
        }
        // By Itakura and Saito.
        let distances = power.map { model -> Double in
            let gain = measured[0] / model[0]
            var sum = 0.0
            for k in 0..<count {
                let ratio = measured[k] / (model[k] * gain + 1e-30)
                sum += ratio - log(ratio) - 1
            }
            return sum / Double(count)
        }
        let best = distances.indices.min { distances[$0] < distances[$1] }!
        var index = Double(best)
        if best > 0 && best < distances.count - 1 {
            let (before, after) = (distances[best - 1], distances[best + 1])
            let curvature = before - 2 * distances[best] + after
            if curvature > 0 { index += (0.5 * (before - after) / curvature).clamped(to: -0.5...0.5) }
        }
        return range.lowerBound + (range.upperBound - range.lowerBound) * index / Double(grid.count - 1)
    }

    /// Fills the frames without a value from those around them, and takes averages of `window` frames.
    static func smooth(_ values: [Double?], window: Int) -> [Double] {
        let known = values.indices.filter { values[$0] != nil }
        guard let first = known.first, let last = known.last else { return .init(repeating: 1, count: values.count) }
        var filled = values.indices.map { values[$0 <= first ? first : last]! }
        for (a, b) in zip(known, known.dropFirst()) {
            for i in a..<b { filled[i] = values[a]! + (values[b]! - values[a]!) * Double(i - a) / Double(b - a) }
        }
        let half = window / 2
        return filled.indices.map { i in
            (i - half..<i - half + window).reduce(0) { $0 + filled[$1.clamped(to: 0...filled.count - 1)] } / Double(window)
        }
    }

    /// How much louder each harmonic of a pitch gets when the tension of a source changes. 100 halves its Rd.
    static func gains(rd: Double, tension: Double, f0: Double) -> [Double] {
        let count = Int(Hifisampler.sampleRate / 2 / f0)
        let tense = (rd * pow(2, -tension / 100)).clamped(to: range)
        return zip(shape(rd: rd, f0: f0, count: count), shape(rd: tense, f0: f0, count: count)).map { $0 > 0 ? $1 / $0 : 1 }
    }
}
