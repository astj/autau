// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Classic/SharpWavtoolCoalesce.cs
import Foundation

extension Coalesce {
    /// Use up to 80 ms of the overlap. Reject transients and unvoiced consonants
    /// before looking for a shift on the low-passed signals.
    static func phaseLag(_ overlap: ArraySlice<Float>, _ samples: [Float], at start: Int) -> Int {
        let length = min(overlap.count, samples.count - start, 3528)
        guard length >= 80 else { return 0 }
        let quarter = length / 4
        let energies = (1...3).map { i in
            let from = start + quarter * i
            return energy(samples[from..<(from + quarter)])
        }
        if let peak = energies.max(), peak > 1e-8, energies.contains(where: { $0 < 0.12 * peak }) { return 0 }
        guard period(overlap.prefix(max(80, length * 3 / 4)), threshold: 0.55) != nil,
              let next = period(samples[start..<(start + length)], threshold: 0.62) else { return 0 }

        // Search half a cycle either way. If the head is short, allow more positive lag.
        let bound = min(next / 2, 353)
        let lower = max(-bound, -start)
        let upper = min(2 * bound + lower, 441, samples.count - start - length)
        let width = (length * 5 / 7).clamped(to: 80...1544)
        let inset = length / 2 - width / 2
        var a = [Double](repeating: 0, count: width)
        var b = a
        let ea = pulse(overlap, from: overlap.startIndex + inset, into: &a)
        guard ea > 1e-12 else { return 0 }

        func correlation(_ lag: Int) -> Double {
            let eb = pulse(samples[...], from: start + inset + lag, into: &b)
            let norm = sqrt(ea * eb)
            guard norm > 1e-12 else { return 0 }
            var dot = 0.0
            for i in a.indices { dot += a[i] * b[i] }
            return dot / norm
        }
        func best(in range: ClosedRange<Int>, step: Int) -> (lag: Int, correlation: Double) {
            var result = (0, -1.0)
            var bestScore = -Double.infinity
            for lag in stride(from: range.lowerBound, through: range.upperBound, by: step) {
                let value = correlation(lag)
                let score = value - 0.012 * (Double(abs(lag)) / Double(next))
                if score > bestScore {
                    bestScore = score
                    result = (lag, value)
                }
            }
            return result
        }
        let coarse = best(in: lower...upper, step: 2).lag
        let fine = best(in: max(lower, coarse - 2)...min(upper, coarse + 2), step: 1)
        return fine.correlation > 0.4 && fine.correlation - correlation(0) > 0.015 ? fine.lag : 0
    }

    /// A forward and reverse one-pole filter at 600 Hz, followed by DC removal.
    private static func pulse(_ samples: ArraySlice<Float>, from start: Int, into buffer: inout [Double]) -> Double {
        let dt = 1.0 / 44100
        let alpha = dt / (1 / (2 * Double.pi * 600) + dt)
        var y = Double(samples[start])
        buffer[0] = y
        for i in 1..<buffer.count {
            y += alpha * (Double(samples[start + i]) - y)
            buffer[i] = y
        }
        for i in (0..<(buffer.count - 1)).reversed() {
            y += alpha * (buffer[i] - y)
            buffer[i] = y
        }
        let mean = buffer.reduce(0, +) / Double(buffer.count)
        var energy = 0.0
        for i in buffer.indices {
            buffer[i] -= mean
            energy += buffer[i] * buffer[i]
        }
        return energy
    }

    /// Normalized autocorrelation for 50–1100 Hz, refined around the first strong peak.
    static func period(_ samples: ArraySlice<Float>, threshold: Double) -> Int? {
        let length = samples.count
        guard length >= 80 else { return nil }
        let mean = samples.reduce(0.0) { $0 + Double($1) } / Double(length)
        let signal = samples.map { Double($0) - mean }
        var energy = 0.0
        var crossings = 0
        for i in signal.indices {
            energy += signal[i] * signal[i]
            if i > 0 && (signal[i - 1] >= 0) != (signal[i] >= 0) { crossings += 1 }
        }
        guard sqrt(energy / Double(length)) >= 1e-3, crossings * 4 <= length - 1 else { return nil }
        let maximum = min(length / 2, 882)
        let span = min(length - maximum, 1102)
        func correlation(_ lag: Int) -> Double {
            var dot = 0.0, ea = 0.0, eb = 0.0
            for i in 0..<span {
                let a = signal[i], b = signal[i + lag]
                dot += a * b
                ea += a * a
                eb += b * b
            }
            let norm = sqrt(ea * eb)
            return norm > 1e-12 ? dot / norm : 0
        }
        let coarse = stride(from: 40, through: maximum, by: 4).map(correlation)
        guard let peak = coarse.max(), peak >= threshold * 0.92 else { return nil }
        let cutoff = max(peak * 0.85, threshold * 0.92)
        var chosen = coarse.firstIndex(of: peak) ?? 0
        var passedDip = coarse[0] < cutoff
        for i in coarse.indices {
            let value = coarse[i]
            if value < 0.40 || (i > 0 && value > coarse[i - 1]) { passedDip = true }
            if passedDip && value >= cutoff && (i == 0 || value >= coarse[i - 1])
                && (i + 1 == coarse.count || value >= coarse[i + 1]) {
                chosen = i
                break
            }
        }
        let center = 40 + 4 * chosen
        var best = -1.0
        var period = center
        for lag in max(40, center - 4)...min(maximum, center + 4) {
            let value = correlation(lag)
            if value > best {
                best = value
                period = lag
            }
        }
        return best >= threshold ? period : nil
    }
}
