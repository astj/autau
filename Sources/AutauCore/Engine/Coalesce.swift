// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Classic/SharpWavtoolCoalesce.cs
import Foundation

/// Coalesce works on the tail of the mix and one new phoneme at a time, at 44.1 kHz.
/// Keep the envelope in place when shifting the source to match the preceding vowel.
struct Coalesce {
    private var previousActiveEnd = 0
    private var previousFadeEnd = 0

    mutating func mix(_ samples: [Float], item: ClassicItem, into output: inout [Float]) {
        let origin = item.offset
        let skip = item.skipSamples
        let start = max(0, origin, origin + skip)
        var end = origin + samples.count
        guard end > start else { return }

        let points = item.points
        let curve = Self.envelope(points, count: samples.count)
        let activeStart = curve.firstIndex { $0 > 1e-4 }.map { max(0, $0 - 1) }
            ?? Int(points[0].x.rounded(.toNearestOrEven)).clamped(to: 0...samples.count)
        let activeEnd = curve.lastIndex { $0 > 1e-4 }.map { min(samples.count, $0 + 2) }
            ?? Int(points[4].x.rounded(.toNearestOrEven)).clamped(to: activeStart...samples.count)
        let overlapStart = max(start, origin + activeStart)
        let overlapEnd = min(output.count, previousActiveEnd, origin + activeEnd, end)
        var shift = 0
        if overlapStart < overlapEnd {
            let lag = Self.phaseLag(output[overlapStart..<overlapEnd], samples, at: overlapStart - origin)
            if lag != 0 {
                shift = lag.clamped(to: -skip...(samples.count - skip - 1))
                end -= max(0, shift)
                guard end > start else { return }
            }
        }

        var note = Self.render(samples, curve: curve, range: (start - origin)..<(end - origin), shift: shift, points: points)
        let limit = min(overlapEnd, end)
        if limit > overlapStart {
            let left = (origin + Int(points[0].x.rounded(.toNearestOrEven))).clamped(to: overlapStart...limit)
            let right = (origin + Int(points[1].x.rounded(.toNearestOrEven))).clamped(to: left...limit)
            let fade = left..<right
            if points[0].y < 0.6 * max(points[1].y, 1e-6) {
                if left >= previousFadeEnd && fade.count >= 256 {
                    Self.morph(&output, &note, start: start, fade: fade)
                }
                if fade.count >= 16 {
                    Self.compensate(&output, &note, start: start, fade: fade)
                }
            }
            if !fade.isEmpty { previousFadeEnd = max(previousFadeEnd, right) }
        }
        if output.count < end {
            output.append(contentsOf: repeatElement(0, count: end - output.count))
        }
        for i in note.indices { output[start + i] += note[i] }
        previousActiveEnd = max(0, origin + activeEnd)
    }

    /// Fractional boundaries are shared. The next interval overwrites the boundary sample.
    private static func envelope(_ points: [ClassicItem.Point], count: Int) -> [Float] {
        var curve = [Float](repeating: 0, count: count)
        for (left, right) in zip(points, points.dropFirst()) {
            let lower = max(0, Int(floor(left.x)))
            let upper = min(count, Int(ceil(right.x)))
            guard lower < upper else { continue }
            let span = right.x - left.x
            for i in lower..<upper {
                let t = span > 1e-5 ? ((Float(i) - left.x) / span).clamped(to: 0...1) : 1
                curve[i] = left.y + (right.y - left.y) * t
            }
        }
        // The final envelope point has zero gain.
        let last = Int(floor(points[4].x)).clamped(to: 0...count)
        for i in last..<count { curve[i] = 0 }
        return curve
    }

    private static func render(_ samples: [Float], curve: [Float], range: Range<Int>, shift: Int,
                               points: [ClassicItem.Point]) -> [Float] {
        var note = [Float](repeating: 0, count: range.count)
        var first = note.count
        var end = 0
        for (i, index) in range.enumerated() {
            note[i] = samples[index + shift] * curve[index]
            if curve[index] > 1e-4 {
                first = min(first, i)
                end = i + 1
            }
        }
        // Half a millisecond of raised cosine at hard edges or a truncated release.
        let length = min(22, (end - first) / 2)
        guard length > 0 else { return note }
        let attack = points[1].x - points[0].x <= 1
        let release = points[4].x - points[3].x <= 1 || range.lowerBound + end + max(0, shift) >= samples.count
        for i in 0..<length {
            let weight = Float(0.5 * (1 - cos(.pi * (Double(i) + 0.5) / Double(length))))
            if attack { note[first + i] *= weight }
            if release { note[end - 1 - i] *= weight }
        }
        return note
    }

    /// Compensate a loss of power only when the incoming envelope is rising.
    private static func compensate(_ output: inout [Float], _ note: inout [Float], start: Int, fade: Range<Int>) {
        let length = fade.count
        let base = fade.lowerBound - start
        let middle = base + length / 2
        let early = energy(note[base..<middle])
        let late = energy(note[middle..<(base + length)])
        guard early <= 0.75 * late, early + late > 1e-10, energy(output[fade]) > 1e-10 else { return }

        // Measure coherence in roughly 8 ms blocks, interpolating between block centers.
        let count = (length / 352).clamped(to: 1...24)
        var blocks: [(center: Double, coherence: Double)] = []
        for block in 0..<count {
            let from = block * length / count
            let to = (block + 1) * length / count
            var aa = 0.0, bb = 0.0, ab = 0.0
            for i in from..<to {
                let a = Double(output[fade.lowerBound + i])
                let b = Double(note[base + i])
                aa += a * a
                bb += b * b
                ab += a * b
            }
            var coherence = 1.0
            if aa > 1e-12 && bb > 1e-12 {
                let balance = 2 * sqrt(aa * bb) / (aa + bb)
                let rho = (ab / sqrt(aa * bb)).clamped(to: -0.2...1)
                coherence -= (balance * (1 - rho)).clamped(to: 0...1.2)
            }
            blocks.append((0.5 * Double(from + to - 1), coherence))
        }
        var block = 0
        for i in 0..<length {
            let x = Double(i)
            while block + 1 < count && x > blocks[block + 1].center { block += 1 }
            let left = blocks[block], right = blocks[min(count - 1, block + 1)]
            let fraction = ((x - left.center) / max(1, right.center - left.center)).clamped(to: 0...1)
            let coherence = left.coherence + fraction * (right.coherence - left.coherence)
            let t = x / Double(length)
            let power = max(0.45, 1 - 2 * t * (1 - t) * (1 - coherence))
            output[fade.lowerBound + i] = (output[fade.lowerBound + i] + note[base + i]) * Float(1 / sqrt(power))
            note[base + i] = 0
        }
    }

    static func energy(_ samples: ArraySlice<Float>) -> Double {
        samples.reduce(0) { $0 + Double($1) * Double($1) }
    }

    static func softClip(_ samples: inout [Float]) {
        let threshold: Float = 0.95
        let knee = 32767.0 / 32768 - Double(threshold)
        for i in samples.indices {
            let sample = samples[i]
            if !sample.isFinite {
                samples[i] = 0
            } else if abs(sample) > threshold {
                let excess = Double(abs(sample) - threshold) / knee
                samples[i] = copysign(Float(Double(threshold) + knee * tanh(excess)), sample)
            }
        }
    }
}
