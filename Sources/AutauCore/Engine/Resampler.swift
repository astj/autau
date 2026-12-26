// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Classic/ResamplerItem.cs, Render/Worldline.cs (ResamplerAutoGain)
import Foundation

/// Turns part of a sample into one note, as the resamplers of UTAU do. Whoever has one brings it along; WORLDLINE is
/// built in. Two are the same only when they are one object.
public protocol Resampler: AnyObject, Sendable {
    /// Returns what the wavtool places, from the oto entry's offset on, at `Renderer.sampleRate`. Can be called from
    /// several threads.
    func resample(_ item: ResamplerItem) throws -> [Float]
}

/// The process would be stopped for what a resampler takes.
public struct ResamplerOutOfMemory: Error {
    public init() {}
}

/// Runs the network of a vocoder, pc-nsf-hifigan with 128 bands and 512 samples for a frame. Whoever has a way to run it
/// brings it along; there is none in here.
public protocol VocoderNetwork: Sendable {
    /// Returns 512 samples for each frame. Never called from two threads at a time.
    /// - Parameters:
    ///   - mel: natural logarithms of the magnitudes in 128 mel bands, one frame after the other.
    ///   - f0: Hz, per frame.
    func waveform(mel: [Float], f0: [Float]) throws -> [Float]
}

/// What a resampler gets for a note. Times are in milliseconds.
public struct ResamplerItem: Sendable {
    /// The whole file at `Renderer.sampleRate`.
    public var samples: [Float]
    /// The highest absolute value of the samples.
    public var peak: Float

    /// From the oto entry, with the offset moved for a long preutterance. The cutoff counts from the offset when it is
    /// negative, and from the end of the file otherwise.
    public var offset: Double
    public var consonant: Double
    public var cutoff: Double
    /// How much audio the wavtool needs at least.
    public var length: Double

    public var tone: Int
    /// How far the pitch is from the tone, in cents, every `bendInterval` from the start of the audio. Can be empty.
    public var bends: [Int]
    public var bendInterval: Double

    /// Percent.
    public var velocity: Int
    public var volume: Int
    /// The `P` flag, from 0 to 100.
    public var normalize: Int
    /// The `g` flag, and `Mt`, `Mb` and `Mv`: from -100 to 100, with 0 for no change, but from 0 to 100 for the last one,
    /// with 100 for no change.
    public var gender: Int
    public var tension: Int
    public var breathiness: Int
    public var voicing: Int

    /// What was drawn: a value every `bendInterval` from the start of the audio, like `bends`. Empty for those that change
    /// nothing. They add to the values above: from -100 to 100 with 0 for no change, but from 0 to 100 with 100 for no
    /// change for `voicing`, and from 0 to 100 for `growl`.
    public struct Curves: Sendable {
        public var gender, tension, breathiness, voicing, growl: [Float]

        public init(gender: [Float] = [], tension: [Float] = [], breathiness: [Float] = [], voicing: [Float] = [],
                    growl: [Float] = []) {
            (self.gender, self.tension, self.breathiness, self.voicing, self.growl) = (gender, tension, breathiness, voicing, growl)
        }
    }
    public var curves = Curves()

    var makeF0: @Sendable (Int) -> [Double]
    var makeHarmonic: @Sendable (HarmonicSeparator) throws -> [Float]

    /// The pitch of the samples, a value every `hopSize` of them; 0 where unvoiced.
    public func f0(hopSize: Int) -> [Double] { makeF0(hopSize) }

    /// The harmonic part of the samples.
    public func harmonic(by separator: HarmonicSeparator) throws -> [Float] { try makeHarmonic(separator) }

    /// What to multiply the audio by for the `P` flag.
    /// - Parameters:
    ///   - peak: the highest absolute value of the audio.
    ///   - voicedRatio: how much of it is voiced. The peak of the file counts for what is mostly not.
    public func levelingGain(peak: Double, voicedRatio: Double) -> Double {
        Self.levelingGain(peak: peak, filePeak: Double(self.peak), voicedRatio: voicedRatio, amount: normalize)
    }

    static func levelingGain(peak: Double, filePeak: Double, voicedRatio: Double, amount: Int) -> Double {
        let weight = 1 / (1 + exp(5 - 10 * voicedRatio))
        let peak = peak * weight + filePeak * (1 - weight)
        return peak == 0 ? 1 : pow(0.5 / peak, Double(amount) * 0.01)
    }
}
