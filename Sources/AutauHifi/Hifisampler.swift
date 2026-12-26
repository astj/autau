// Ported from OpenUtau's Classic/Hifisampler/HifiSampler.cs and HifiFeatures.cs, which are ported from hifisampler's
// backend/resampler.py (https://github.com/openhachimi/hifisampler), licensed under the Apache License 2.0; see LICENSE in
// this folder.
// Modified: translated from Python to C# for OpenUtau, and from C# to Swift for autau. Takes constant values instead of
// curves, analyzes only what a note needs, and splits long notes for the vocoder.
import AutauCore
import Foundation

/// The resampler Hifisampler: the mel spectrogram of the sample is stretched to the length of the note, and a neural
/// vocoder sings it at the note's pitch. Safe to use from several threads, which take turns at the vocoder: it uses
/// several cores itself, and a lot of memory.
public final class Hifisampler: Resampler {
    public enum Failure: Error {
        case cutoffBeforeOffset
        case offsetExceedsDuration
        case consonantExceedsCutoff
        case tooShortSample
        case tooLongNote
        /// `Mt`, `Mb` and `Mv` need the harmonics apart from the noise.
        case noSeparator
        /// The vocoder did not return what it should.
        case badWaveform
    }

    static let sampleRate = Double(Renderer.sampleRate)
    /// Of the vocoder.
    static let hopSize = 512
    /// Of the analysis.
    static let originHopSize = 128
    /// Mel frames beyond the note on each side, for the vocoder's context.
    static let fill = 6
    /// No phrase is longer than half of it, in milliseconds.
    private static let longestNote = 20.0 * 60 * 1000

    private let vocoder: Vocoder
    let separator: HarmonicSeparator?
    private let addsNoise: Bool

    /// - Parameters:
    ///   - separator: for notes with `Mt`, or `Mb` and `Mv` that do not match. They fail without one.
    ///   - availableMemory: how many bytes the process may still use; nil without a limit.
    public convenience init(vocoder: any VocoderNetwork, separator: HarmonicSeparator? = nil,
                            availableMemory: @escaping @Sendable () -> Int? = ProcessMemory.available) {
        self.init(vocoder: vocoder, separator: separator, addsNoise: true, availableMemory: availableMemory)
    }

    /// - Parameter addsNoise: false to compare with OpenUtau, which has other noise each time.
    init(vocoder: any VocoderNetwork, separator: HarmonicSeparator?, addsNoise: Bool, longestPiece: Int = Vocoder.longestPiece,
         availableMemory: @escaping @Sendable () -> Int? = { nil }) {
        self.vocoder = Vocoder(network: vocoder, longestPiece: longestPiece, availableMemory: availableMemory)
        self.separator = separator
        self.addsNoise = addsNoise
    }

    public func resample(_ item: ResamplerItem) throws -> [Float] {
        // Damaged oto entries can have anything.
        guard [item.offset, item.consonant, item.length].allSatisfy({ abs($0) <= Self.longestNote }), item.length >= 0 else { throw Failure.tooLongNote }
        let sourceFrames = MelSpectrogram.frameCount(sampleCount: item.samples.count, hopSize: Self.originHopSize)
        guard sourceFrames > 1 else { throw Failure.tooShortSample }
        let timing = try NoteTiming(sourceFrames: sourceFrames, velocity: item.velocity, offset: item.offset, consonant: item.consonant,
                                    cutoff: item.cutoff, length: item.length)
        let times = timing.sourceTimes
        guard let first = times.first, let last = times.last else { return [] }

        // Only the frames of the sample that the note uses.
        let used = NoteTiming.interval(at: first, of: sourceFrames).index...NoteTiming.interval(at: last, of: sourceFrames).index + 1
        var samples = try voice(of: item, timing: timing, times: times)
        let waveMax = samples.lazy.map(abs).max() ?? 0
        let scale: Float = waveMax >= 0.5 ? 0.5 / waveMax : 1
        if scale != 1 { for i in samples.indices { samples[i] *= scale } }
        let spectrogram = MelSpectrogram(keyShift: -0.12 * Double(item.gender.clamped(to: -100...100)))
        let source = spectrogram.logarithms(of: samples, frames: used)

        let bands = MelSpectrogram.bands
        var mel: [Float] = []
        mel.reserveCapacity(times.count * bands)
        for time in times {
            let (index, fraction) = NoteTiming.interval(at: time, of: sourceFrames)
            let row = (index - used.lowerBound) * bands
            for band in row..<row + bands {
                let (low, high) = (Double(source[band]), Double(source[band + bands]))
                mel.append(Float((high - low) * fraction + low))
            }
        }
        // Slow parts would sound like a machine otherwise.
        if addsNoise {
            var noise = NormalNoise()
            for j in 0..<times.count - 1 where times[j + 1] - times[j] <= 0.5 * NoteTiming.hop {
                for i in j * bands..<(j + 1) * bands { mel[i] += noise.next() * 0.1 }
            }
        }

        let pitch = NotePitch(item, start: timing.newStart).tones(at: times.indices.map { Double($0) * NoteTiming.hop })
        let f0 = pitch.map { Float(NotePitch.frequency(of: $0)) }
        let audio = try vocoder.waveform(mel: mel, f0: f0)
        let from = Int(timing.newStart * Self.sampleRate).clamped(to: 0...audio.count)
        let to = Int(timing.newEnd * Self.sampleRate).clamped(to: from...audio.count)
        return finish(audio[from..<to], scale: Double(scale), item: item, timing: timing, times: times)
    }

    /// The sample with the breathiness, voicing and tension of the note.
    private func voice(of item: ResamplerItem, timing: NoteTiming, times: [Double]) throws -> [Float] {
        let breathiness = Double(item.breathiness.clamped(to: -100...100))
        let noiseGain = breathiness > 0 ? 1 + 0.02 * breathiness : 1 + 0.01 * breathiness
        let voicing = Double(item.voicing) / 100
        if item.tension == 0 && noiseGain == voicing {
            return noiseGain == 1 ? item.samples : item.samples.map { Float(Double($0) * noiseGain) }
        }
        guard let separator else { throw Failure.noSeparator }
        // Either of the networks takes a lot of memory.
        let harmonic = try vocoder.whileIdle { try item.harmonic(by: separator) }
        var voiced = harmonic.map { Float(Double($0) * voicing) }
        if item.tension != 0 {
            let pitch = timing.sourceTones(NotePitch.bent(item), tone: Double(item.tone), interval: item.bendInterval / 1000, times: times)
            voiced = RdTension.apply(to: voiced, f0: item.f0(hopSize: RdTension.hopSize), tension: Double(item.tension.clamped(to: -100...100))) { sample in
                NotePitch.frequency(of: NoteTiming.value(of: pitch, atSample: sample))
            }
        }
        return item.samples.indices.map { i in
            Float(noiseGain * Double(item.samples[i] - harmonic[i]) + Double(voiced[i]))
        }
    }

    private func finish(_ audio: ArraySlice<Float>, scale: Double, item: ResamplerItem, timing: NoteTiming, times: [Double]) -> [Float] {
        var audio = audio.map { Float(Double($0) / scale) }
        // What the wavtool keeps.
        let kept = min(audio.count, Int(timing.length * Self.sampleRate))
        func peak() -> Double { Double(audio[..<kept].lazy.map(abs).max() ?? 0) }
        if item.normalize != 0 {
            let hopSize = 441
            let voicedRatio = timing.voicedRatio(of: item.f0(hopSize: hopSize), interval: Double(hopSize) / Self.sampleRate, times: times)
            let gain = item.levelingGain(peak: peak(), voicedRatio: voicedRatio)
            for i in audio.indices { audio[i] = Float(Double(audio[i]) * gain) }
        }
        let loudest = peak()
        if loudest > 1 {
            for i in audio.indices { audio[i] = Float(Double(audio[i]) / loudest) }
        }
        let volume = Double(item.volume) / 100
        return audio.map { Float(Double($0) * volume) }
    }
}

/// Normally distributed values, the same ones each time, so that a note always sounds the same.
struct NormalNoise {
    private var state: UInt64 = 1
    private var spare: Double?

    /// SplitMix64.
    private mutating func uniform() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) * 0x1p-53
    }

    /// By the polar method of Marsaglia.
    mutating func next() -> Float {
        if let value = spare {
            spare = nil
            return Float(value)
        }
        while true {
            let u = uniform() * 2 - 1, v = uniform() * 2 - 1
            let s = u * u + v * v
            guard s < 1, s > 0 else { continue }
            let factor = sqrt(-2 * log(s) / s)
            spare = v * factor
            return Float(u * factor)
        }
    }
}
