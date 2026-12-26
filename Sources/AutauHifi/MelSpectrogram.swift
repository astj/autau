// Ported from OpenUtau's Classic/Hifisampler/HifiMelSpectrogram.cs and HifiDsp.cs, which are ported from hifisampler's
// util/wav2mel.py (https://github.com/openhachimi/hifisampler), licensed under the Apache License 2.0; see LICENSE in this
// folder. That one is from SingingVocoders (https://github.com/openvpi/SingingVocoders, MIT), and its mel bands follow
// librosa (https://github.com/librosa/librosa, ISC); see THIRD_PARTY_NOTICES.md.
// Modified: translated from Python to C# for OpenUtau, and from C# to Swift for autau.
import AutauCore
import Foundation

/// Mel spectrograms as the vocoder was trained on. The window is scaled to move the formants.
struct MelSpectrogram {
    static let bands = 128
    private static let fftSize = 2048
    private static let hopSize = Hifisampler.originHopSize

    private let size: Int
    private let window: [Double]
    private let transform: RealTransform

    /// - Parameter keyShift: how far to move the formants, in semitones.
    init(keyShift: Double) {
        size = Int((Double(Self.fftSize) * pow(2, keyShift / 12)).rounded(.toNearestOrEven))
        window = Self.hann(size)
        transform = RealTransform(count: size)
    }

    static func hann(_ count: Int) -> [Double] { (0..<count).map { 0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(count)) } }

    static func frameCount(sampleCount: Int, hopSize: Int) -> Int { sampleCount / hopSize }

    /// Mirrors what is beyond the ends, without repeating these.
    static func reflected(_ index: Int, count: Int) -> Int {
        if 0..<count ~= index { return index }
        guard count > 1 else { return 0 }
        let period = 2 * (count - 1)
        let index = (index % period + period) % period
        return index < count ? index : period - index
    }

    /// The natural logarithms of the magnitudes, `bands` for each of the frames.
    func logarithms(of samples: [Float], frames: ClosedRange<Int>) -> [Float] {
        var result: [Float] = []
        result.reserveCapacity(frames.count * Self.bands)
        // Magnitudes stay the same with a window of another size.
        let scale = Double(Self.fftSize) / Double(size)
        var real = [Double](repeating: 0, count: size)
        var magnitudes = [Double](repeating: 0, count: size / 2 + 1)
        for frame in frames {
            let start = frame * Self.hopSize - (size - Self.hopSize) / 2
            for i in 0..<size { real[i] = Double(samples[Self.reflected(start + i, count: samples.count)]) * window[i] }
            transform.magnitudes(of: real, into: &magnitudes)
            for band in Self.basis {
                var sum = 0.0
                for (k, weight) in zip(band.start..., band.weights) where k < magnitudes.count { sum += weight * magnitudes[k] * scale }
                result.append(log(max(Float(sum), 1e-9)))
            }
        }
        return result
    }

    /// The weights of the bins that count for a band.
    private struct Band {
        var start: Int
        var weights: [Double]
    }

    /// As librosa.filters.mel has them, with the scale and norm of Slaney.
    private static let basis: [Band] = {
        let lowest = 40.0, highest = 16_000.0
        let edge = 1000.0, linear = 200.0 / 3
        let step = log(6.4) / 27
        func mel(_ hz: Double) -> Double { hz >= edge ? edge / linear + log(hz / edge) / step : hz / linear }
        func hz(_ mel: Double) -> Double { mel >= edge / linear ? edge * exp(step * (mel - edge / linear)) : linear * mel }
        let edges = (0..<bands + 2).map { hz(mel(lowest) + (mel(highest) - mel(lowest)) * Double($0) / Double(bands + 1)) }
        let binHz = Hifisampler.sampleRate / Double(fftSize)
        return (0..<bands).map { band in
            let (low, middle, high) = (edges[band], edges[band + 1], edges[band + 2])
            let weights = (0...fftSize / 2).map { k -> Double in
                let frequency = Double(k) * binHz
                let weight = Float(max(0, min((frequency - low) / (middle - low), (high - frequency) / (high - middle))))
                return Double(Float(Double(weight) * (2 / (high - low))))
            }
            let start = weights.firstIndex { $0 > 0 } ?? 0
            let end = weights.lastIndex { $0 > 0 }.map { $0 + 1 } ?? start
            return Band(start: start, weights: Array(weights[start..<end]))
        }
    }()
}

/// The discrete Fourier transform of real values, of any number of them.
struct RealTransform {
    private let count: Int
    private let transform: FourierTransform
    /// For what is not a power of two, by the method of Bluestein.
    private let chirp: (cosines: [Double], sines: [Double])?
    private let kernel: (real: [Double], imaginary: [Double])

    init(count: Int) {
        precondition(count > 1)
        self.count = count
        if count & (count - 1) == 0 {
            transform = FourierTransform(count: count)
            chirp = nil
            kernel = ([], [])
            return
        }
        var size = 1
        while size < 2 * count - 1 { size *= 2 }
        transform = FourierTransform(count: size)
        // The square modulo 2n keeps the angle exact.
        let angles = (0..<count).map { Double.pi * Double($0 * $0 % (2 * count)) / Double(count) }
        let (cosines, sines) = (angles.map { cos($0) }, angles.map { sin($0) })
        var real = [Double](repeating: 0, count: size), imaginary = real
        for i in 0..<count {
            for k in i == 0 ? [0] : [i, size - i] { (real[k], imaginary[k]) = (cosines[i], sines[i]) }
        }
        transform.forward(&real, &imaginary)
        chirp = (cosines, sines)
        kernel = (real, imaginary)
    }

    /// The bins from 0 to half the number of values.
    func magnitudes(of values: [Double], into result: inout [Double]) {
        precondition(values.count == count && result.count == count / 2 + 1)
        var real = values
        guard let chirp else {
            var imaginary = [Double](repeating: 0, count: count)
            transform.forward(&real, &imaginary)
            for k in result.indices { result[k] = Self.magnitude(real[k], imaginary[k]) }
            return
        }
        real = [Double](repeating: 0, count: transform.count)
        var imaginary = real
        for i in 0..<count {
            real[i] = values[i] * chirp.cosines[i]
            imaginary[i] = -values[i] * chirp.sines[i]
        }
        transform.forward(&real, &imaginary)
        for i in real.indices {
            (real[i], imaginary[i]) = (real[i] * kernel.real[i] - imaginary[i] * kernel.imaginary[i],
                                       real[i] * kernel.imaginary[i] + imaginary[i] * kernel.real[i])
        }
        transform.inverse(&real, &imaginary)
        // The chirp that is left to multiply with has a magnitude of 1.
        for k in result.indices { result[k] = Self.magnitude(real[k], imaginary[k]) }
    }

    /// Rounded, as torch has it.
    private static func magnitude(_ real: Double, _ imaginary: Double) -> Double { Double(Float((real * real + imaginary * imaginary).squareRoot())) }
}
