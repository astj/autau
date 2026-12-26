// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Render/Worldline.cs
import CWorldline
import Foundation

/// The WORLDLINE-R synthesizers. `PhraseSynthesizer` makes the phrases; here is what is known before that: their frames,
/// their limits and the pitch of samples.
struct Worldline {
    /// WORLDLINE-R.
    static let r = Worldline(hopSize: 441, usesHarmonics: false, longestPhraseMs: 10 * 60 * 1000, bytesPerSecond: 6 << 20)
    /// WORLDLINE-R1.1, which makes the voice from the harmonic part of the samples and the noise on its own.
    static let r11 = Worldline(hopSize: 220, usesHarmonics: true, longestPhraseMs: 2 * 60 * 1000, bytesPerSecond: 18 << 20)

    static let sampleRate = 44100
    /// Frames below this pitch are unvoiced.
    static let f0Floor = Double(config(hopSize: r.hopSize).f0_floor)

    /// Samples from one frame to the next.
    let hopSize: Int
    let frameMs: Double
    /// Whether samples come with their harmonic part.
    let usesHarmonics: Bool
    let longestPhraseMs: Double
    /// Memory for a phrase grows with its length: this is what a second takes.
    let bytesPerSecond: Int

    fileprivate init(hopSize: Int, usesHarmonics: Bool, longestPhraseMs: Double, bytesPerSecond: Int) {
        self.hopSize = hopSize
        self.usesHarmonics = usesHarmonics
        self.longestPhraseMs = longestPhraseMs
        self.bytesPerSecond = bytesPerSecond
        frameMs = Self.config(hopSize: hopSize).frame_ms
    }

    private static func config(hopSize: Int) -> AnalysisConfig {
        var config = AnalysisConfig()
        InitAnalysisConfig(&config, Int32(sampleRate), Int32(hopSize), 2048)
        return config
    }

    // MARK: Engine calls

    /// pYIN pitch, 0 where unvoiced.
    func estimateF0(_ samples: [Float]) -> [Double] {
        // The engine cannot take less than a frame.
        guard samples.count > hopSize else { return silentF0(sampleCount: samples.count) }
        var f0 = [Double](repeating: 0, count: Int(F0FrameCount(Int32(samples.count), Int32(Self.sampleRate), frameMs, 2)))
        let count = F0(samples, Int32(samples.count), Int32(Self.sampleRate), frameMs, 2, &f0)
        f0.removeLast(f0.count - Int(count))
        return f0
    }

    func silentF0(sampleCount: Int) -> [Double] {
        [Double](repeating: 0, count: Int(F0FrameCount(Int32(sampleCount), Int32(Self.sampleRate), frameMs, -1)))
    }
}

/// A sample file decoded, with its pitch on the frames of an engine.
struct SourceSample {
    let engine: Worldline
    var samples: [Float]
    /// The harmonic part of the samples, for the engine that uses it.
    var harmonics: [Float]?
    var f0: [Double]
    /// Of the voiced frames.
    let averageF0: Double
    var peak: Float

    /// What an oto entry leaves of the recording, for sounds that are used as they are.
    func part(of segment: Phrase.Segment) -> [Float] {
        func position(_ ms: Double) -> Int { Int((ms / 1000 * Double(Worldline.sampleRate)).clamped(to: -1e12...1e12)) }
        let start = position(segment.offset).clamped(to: 0...samples.count), cutoff = position(segment.cutoff)
        let end = segment.cutoff < 0 ? start - cutoff : samples.count - cutoff
        return Array(samples[start..<end.clamped(to: start...samples.count)])
    }

    var bytes: Int {
        (samples.count + (harmonics?.count ?? 0)) * MemoryLayout<Float>.size + f0.count * MemoryLayout<Double>.size
    }

    static func decode(_ file: URL) throws -> [Float] {
        try WaveFile(contentsOf: file).resampled(to: Worldline.sampleRate).samples
    }

    /// WORLDLINE-R1.1 when there is a separator, and R without one.
    init(contentsOf file: URL, separator: HarmonicSeparator? = nil) throws {
        engine = separator == nil ? .r : .r11
        samples = try Self.decode(file)
        peak = samples.lazy.map(abs).max() ?? 0
        harmonics = try separator?.harmonic(of: samples)
        f0 = Self.f0(of: samples, in: file, engine: engine)
        let voiced = f0.filter { $0 > Worldline.f0Floor }
        averageF0 = voiced.isEmpty ? 0 : voiced.reduce(0, +) / Double(voiced.count)
    }

    /// The pitch on other frames, for resamplers.
    static func f0(of samples: [Float], in file: URL, hopSize: Int) -> [Double] {
        f0(of: samples, in: file, engine: Worldline(hopSize: hopSize, usesHarmonics: false, longestPhraseMs: 0, bytesPerSecond: 0))
    }

    private static func f0(of samples: [Float], in file: URL, engine: Worldline) -> [Double] {
        if let frequencies = FrequencyFile(forWav: file) {
            f0(from: frequencies, sampleCount: samples.count, engine: engine)
        } else {
            engine.estimateF0(samples)
        }
    }

    /// Above any voice; damaged files have such values, which the analysis cannot take.
    private static let maximumF0 = 5000.0

    /// Averages the voiced values that fall on each frame.
    private static func f0(from file: FrequencyFile, sampleCount: Int, engine: Worldline) -> [Double] {
        let ratio = Double(engine.hopSize) / Double(file.hopSize)
        return engine.silentF0(sampleCount: sampleCount).indices.map { i in
            let last = file.f0.count - 1
            let from = min(last, Int((Double(i) * ratio).rounded(.down)))
            let to = min(last, Int((Double(i + 1) * ratio).rounded(.up)))
            let voiced = file.f0[from...to].filter { $0 > Worldline.f0Floor && $0 < maximumF0 }
            return voiced.isEmpty ? 0 : voiced.reduce(0, +) / Double(voiced.count)
        }
    }
}
