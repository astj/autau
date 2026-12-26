// Ported from OpenUtau's Classic/Hifisampler/HifiRdTension.cs and HifiDsp.cs, which are in the place of what hifisampler
// (https://github.com/openhachimi/hifisampler) does, licensed under the Apache License 2.0; see LICENSE in this folder.
// Modified: translated from C# to Swift for autau, with one tension for the whole note.
import AutauCore
import Foundation

/// Tension of a voice: the harmonics get the levels that another shape of the glottal source gives them.
enum RdTension {
    private static let fftSize = 2048
    /// Also of the pitch it takes.
    static let hopSize = 256
    private static let binHz = Hifisampler.sampleRate / Double(fftSize)

    /// - Parameters:
    ///   - samples: the harmonic part.
    ///   - f0: of the samples.
    ///   - tension: from -100 to 100.
    ///   - target: the pitch that the note has at a sample.
    static func apply(to samples: [Float], f0: [Double], tension: Double, target: (Int) -> Double) -> [Float] {
        let (size, hop, half) = (fftSize, hopSize, fftSize / 2)
        // Silence fills up the last frame.
        let count = (samples.count + hop - 1) / hop * hop
        guard count > 0 else { return samples }
        let frames = 1 + count / hop
        let window = MelSpectrogram.hann(size)
        let transform = FourierTransform(count: size)

        /// The bins from 0 to half the size.
        func spectrum(_ frame: Int) -> (real: [Double], imaginary: [Double]) {
            var real = (0..<size).map { i -> Double in
                let index = MelSpectrogram.reflected(frame * hop - half + i, count: count)
                return index < samples.count ? Double(samples[index]) * window[i] : 0
            }
            var imaginary = [Double](repeating: 0, count: size)
            transform.forward(&real, &imaginary)
            return (Array(real[...half]), Array(imaginary[...half]))
        }

        let spectra = (0..<frames).map(spectrum)
        let measured = spectra.enumerated().map { frame, spectrum -> Double? in
            guard frame < f0.count, f0[frame] > 0 else { return nil }
            let peaks = harmonicPeaks(zip(spectrum.real, spectrum.imaginary).map { hypot($0, $1) }, f0: f0[frame])
            return peaks.count < 2 ? nil : GlottalSource.fit(peaks, f0: f0[frame])
        }
        // Over 20 milliseconds.
        let rd = GlottalSource.smooth(measured, window: Int((0.02 * Hifisampler.sampleRate / Double(hop)).rounded(.toNearestOrEven)))

        var sum = [Double](repeating: 0, count: count + size)
        var weight = sum
        for frame in 0..<frames {
            var (real, imaginary) = spectra[frame]
            if measured[frame] != nil {
                let pitch = target(frame * hop)
                let gains = GlottalSource.gains(rd: rd[frame], tension: tension, f0: pitch).map { log(max($0, 1e-9)) }
                for k in real.indices {
                    let gain = gain(at: Double(k) * binHz / pitch - 1, of: gains)
                    real[k] *= gain
                    imaginary[k] *= gain
                }
            }
            // The rest follows from the output being real.
            (imaginary[0], imaginary[half]) = (0, 0)
            real += (1..<half).reversed().map { real[$0] }
            imaginary += (1..<half).reversed().map { -imaginary[$0] }
            transform.inverse(&real, &imaginary)
            for i in 0..<size {
                sum[frame * hop + i] += real[i] * window[i]
                weight[frame * hop + i] += window[i] * window[i]
            }
        }
        return samples.indices.map { weight[half + $0] > 1e-11 ? Float(sum[half + $0] / weight[half + $0]) : 0 }
    }

    /// Between the harmonics, which count from 0 here. The first one stays as it is.
    /// - Parameter gains: their logarithms.
    private static func gain(at harmonic: Double, of gains: [Double]) -> Double {
        guard harmonic > 0, let last = gains.last else { return 1 }
        guard harmonic < Double(gains.count - 1) else { return exp(last) }
        let index = Int(harmonic)
        return exp(gains[index] + (gains[index + 1] - gains[index]) * (harmonic - Double(index)))
    }

    /// The magnitude of each harmonic of `f0`, between the bins.
    private static func harmonicPeaks(_ magnitudes: [Double], f0: Double) -> [Double] {
        let width = 0.3 * f0 / binHz
        var peaks: [Double] = []
        for harmonic in 0..<max(0, Int(clamping: GlottalSource.highestFit / f0)) {
            let center = Double(harmonic + 1) * f0 / binHz
            let low = Int(max(1, center - width)), high = Int(min(Double(magnitudes.count - 2), center + width))
            guard low <= high else { break }
            var best = low
            for k in low...high where magnitudes[k] > magnitudes[best] { best = k }
            let (a, b, c) = (log(magnitudes[best - 1] + 1e-12), log(magnitudes[best] + 1e-12), log(magnitudes[best + 1] + 1e-12))
            let curvature = a - 2 * b + c
            // The loudest bin can be at an edge, on a slope without a peak. Stay beside it.
            let offset = curvature < 0 ? (0.5 * (a - c) / curvature).clamped(to: -1...1) : 0
            peaks.append(exp(b - 0.25 * (a - c) * offset))
        }
        return peaks
    }
}
