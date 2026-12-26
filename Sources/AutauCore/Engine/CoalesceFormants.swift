// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Classic/SharpWavtoolCoalesce.cs
import Foundation

extension Coalesce {
    static func morph(_ output: inout [Float], _ note: inout [Float], start: Int, fade: Range<Int>) {
        let base = fade.lowerBound - start
        guard period(output[fade].prefix(3528), threshold: 0.50) != nil,
              period(note[base..<(base + fade.count)].prefix(3528), threshold: 0.55) != nil else { return }

        let size = Spectrum.size
        var a = Spectrum(), b = Spectrum()
        var sum = [SIMD2<Float>](repeating: .zero, count: fade.count)
        var weights = [Float](repeating: 0, count: fade.count)
        for offset in stride(from: -size / 2, to: fade.count, by: size / 4) {
            let range = max(0, -offset)..<min(size, fade.count - offset)
            for n in 0..<size {
                let i = offset + n
                let w = Spectrum.window[n]
                a.frame[n] = range.contains(n) ? output[fade.lowerBound + i] * w : 0
                b.frame[n] = range.contains(n) ? note[base + i] * w : 0
            }
            // Leave quiet frames unchanged, including their contribution to overlap-add.
            if a.analyze() && b.analyze() {
                let t = min(1, Float(offset + size / 2) / Float(fade.count))
                let alpha = 0.5 * (1 - cos(Float.pi * t))
                var blend = a.mel
                for m in blend.indices {
                    let left = log(a.mel[m] + 1e-6)
                    let right = log(b.mel[m] + 1e-6)
                    blend[m] = exp((1 - alpha) * left + alpha * right)
                }
                let target = Spectrum.envelope(blend)
                a.apply(target)
                b.apply(target)
            }
            for n in range {
                let w = Spectrum.window[n]
                sum[offset + n] += SIMD2(a.frame[n], b.frame[n]) * w
                weights[offset + n] += w * w
            }
        }
        for i in sum.indices where weights[i] > 1e-6 {
            output[fade.lowerBound + i] = sum[i].x / weights[i]
            note[base + i] = sum[i].y / weights[i]
        }
    }
}

/// Keep each frame's phase and energy while moving its envelope toward a shared target.
private struct Spectrum {
    static let size = 512
    static let bins = size / 2 + 1
    static let bands = 36
    static let window = (0..<size).map { Float(0.5 * (1 - cos(2 * Double.pi * Double($0) / Double(size)))) }
    static let filters = MelFilters()

    struct MelFilters {
        var weights: [(band: Int, bin: Int, weight: Float)] = []
        var rows = [Float](repeating: 0, count: bands)
        var columns = [Float](repeating: 0, count: bins)

        init() {
            let low = 2595 * log10(1.0 + 60.0 / 700)
            let high = 2595 * log10(1.0 + 18000.0 / 700)
            let points = (0..<(bands + 2)).map { m -> Double in
                let mel = low + (high - low) * Double(m) / Double(bands + 1)
                return 700 * (pow(10, mel / 2595) - 1) * Double(size) / 44100
            }
            for m in 0..<bands {
                let left = points[m], center = points[m + 1], right = points[m + 2]
                for k in 0..<bins {
                    let x = Double(k)
                    let w = Float(min((x - left) / (center - left), (right - x) / (right - center)))
                    if w > 0 {
                        weights.append((m, k, w))
                        rows[m] += w
                        columns[k] += w
                    }
                }
            }
        }
    }

    var frame = [Float](repeating: 0, count: size)
    var mel = [Float](repeating: 0, count: bands)
    private var values = [SIMD2<Float>](repeating: .zero, count: size)
    private var magnitude = [Float](repeating: 0, count: bins)
    private var energy: Float = 0

    mutating func analyze() -> Bool {
        for i in frame.indices { values[i] = SIMD2(frame[i], 0) }
        transform(inverse: false)
        energy = 0
        for k in magnitude.indices {
            let power = (values[k] * values[k]).sum()
            energy += power
            magnitude[k] = sqrt(power)
        }
        for m in mel.indices { mel[m] = 0 }
        for (m, k, w) in Self.filters.weights { mel[m] += w * magnitude[k] }
        for m in mel.indices { mel[m] /= max(1e-6, Self.filters.rows[m]) }
        let mean = mel.reduce(0, +) / Float(Self.bands)
        guard mean >= 1e-4, energy > 1e-12 else { return false }
        for m in mel.indices { mel[m] /= mean }
        return true
    }

    static func envelope(_ mel: [Float]) -> [Float] {
        var result = [Float](repeating: 0, count: bins)
        for (m, k, w) in filters.weights { result[k] += w * mel[m] }
        for k in result.indices {
            let weight = filters.columns[k]
            result[k] = weight > 1e-6 ? result[k] / weight : mel[k < size / 4 ? 0 : bands - 1]
        }
        return result
    }

    mutating func apply(_ target: [Float]) {
        let current = Self.envelope(mel)
        var after: Float = 0
        for k in target.indices {
            let gain = (target[k] + 1e-6) / (current[k] + 1e-6)
            values[k] *= gain.clamped(to: 0.55...1.55)
            after += (values[k] * values[k]).sum()
        }
        let scale = after > 1e-12 ? sqrt(energy / after) : 1
        for k in target.indices { values[k] *= scale }
        values[0].y = 0
        values[Self.size / 2].y = 0
        for k in 1..<(Self.size / 2) { values[Self.size - k] = SIMD2(values[k].x, -values[k].y) }
        transform(inverse: true)
        for i in frame.indices { frame[i] = values[i].x / Float(Self.size) }
    }

    // Fixed-size radix-2 FFT. Only the permutation and twiddles are shared across renders.
    private static let reversed = (0..<size).map { i in
        var bits = i, result = 0
        for _ in 0..<size.trailingZeroBitCount {
            result = 2 * result + (bits & 1)
            bits >>= 1
        }
        return result
    }
    private static let roots = (0..<(size / 2)).map { k -> SIMD2<Float> in
        let angle = 2 * Double.pi * Double(k) / Double(size)
        return SIMD2(Float(cos(angle)), Float(sin(angle)))
    }

    private mutating func transform(inverse: Bool) {
        for (i, j) in Self.reversed.enumerated() where i < j { values.swapAt(i, j) }
        var half = 1
        while half < Self.size {
            let step = Self.size / (2 * half)
            for start in stride(from: 0, to: Self.size, by: 2 * half) {
                for j in 0..<half {
                    let root = Self.roots[j * step]
                    let imaginary = inverse ? root.y : -root.y
                    let i = start + j
                    let a = values[i], b = values[i + half]
                    let product = SIMD2(root.x * b.x - imaginary * b.y, root.x * b.y + imaginary * b.x)
                    values[i] = a + product
                    values[i + half] = a - product
                }
            }
            half *= 2
        }
    }
}
