// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Render/Worldline.cs
import CWorldline
import Foundation

/// The WORLDLINE-R synthesizers: samples are analyzed, stretched and blended as WORLD features, and a phrase is
/// synthesized from them in one go.
struct Worldline {
    /// WORLDLINE-R.
    static let r = Worldline(hopSize: 441, usesHarmonics: false, longestPhraseMs: 10 * 60 * 1000, bytesPerSecond: 6 << 20)
    /// WORLDLINE-R1.1, which makes the voice from the harmonic part of the samples and the noise on its own.
    static let r11 = Worldline(hopSize: 220, usesHarmonics: true, longestPhraseMs: 2 * 60 * 1000, bytesPerSecond: 18 << 20)

    static let sampleRate = 44100
    static let fftSize = 2048
    static let bins = fftSize / 2 + 1
    /// Frames below this pitch are unvoiced.
    static let f0Floor = Double(r.config.f0_floor)

    /// Samples from one frame to the next.
    let hopSize: Int
    let frameMs: Double
    /// Whether samples come with their harmonic part.
    let usesHarmonics: Bool
    let longestPhraseMs: Double
    /// Memory for a phrase grows with its length: this is what a second takes.
    let bytesPerSecond: Int
    private let config: AnalysisConfig

    fileprivate init(hopSize: Int, usesHarmonics: Bool, longestPhraseMs: Double, bytesPerSecond: Int) {
        var config = AnalysisConfig()
        InitAnalysisConfig(&config, Int32(Self.sampleRate), Int32(hopSize), Int32(Self.fftSize))
        self.config = config
        self.hopSize = hopSize
        self.usesHarmonics = usesHarmonics
        self.longestPhraseMs = longestPhraseMs
        self.bytesPerSecond = bytesPerSecond
        frameMs = config.frame_ms
    }

    /// Frames of WORLD parameters; the envelopes have `bins` values per frame.
    struct Features {
        var f0: [Double]
        var spectrum: [Double]
        var aperiodicity: [Double]
        /// The spectrum of the harmonic part; empty without one.
        var harmonicSpectrum: [Double]
        var count: Int { f0.count }

        /// The same on every frame. The harmonic spectrum is like the other one.
        init(f0: [Double], spectrum: Double = 0, aperiodicity: Double = 0, hasHarmonics: Bool) {
            self.f0 = f0
            self.spectrum = .init(repeating: spectrum, count: f0.count * bins)
            self.aperiodicity = .init(repeating: aperiodicity, count: f0.count * bins)
            harmonicSpectrum = hasHarmonics ? self.spectrum : []
        }
    }

    /// How the voice is changed on each frame.
    struct Voice {
        /// As the engine takes them: from 0 to 1, with 0.5 for no change.
        var gender: [Double]
        var breathiness: [Double]
        /// How much slower than the sample it goes.
        var stretch: [Double]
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

    /// - Parameter harmonics: the harmonic part of the samples, for the engine that uses it.
    func analyze(_ samples: [Float], harmonics: [Float]?, f0: [Double]) -> Features {
        precondition(usesHarmonics == (harmonics != nil) && (harmonics ?? samples).count == samples.count)
        var samples = samples
        var features = Features(f0: f0, hasHarmonics: usesHarmonics)
        var f0 = f0
        withUnsafePointer(to: config) { config in
            if let harmonics {
                HnAnalysisF0In(config, samples, harmonics, Int32(samples.count), &f0, Int32(f0.count),
                               &features.spectrum, &features.harmonicSpectrum, &features.aperiodicity)
            } else {
                WorldAnalysisF0In(config, &samples, Int32(samples.count), &f0, Int32(f0.count), &features.spectrum, &features.aperiodicity)
            }
        }
        return features
    }

    /// - Parameters:
    ///   - tension, voicing: as the engine takes them: from 0 to 1, with 0.5 and 1 for no change.
    ///   - seed: of the noise, for the engine that makes its own.
    func synthesize(_ features: Features, voice: Voice, tension: Double = 0.5, voicing: Double = 1, seed: UInt64 = 0) -> [Float] {
        let count = features.count
        let (bins, fftSize, sampleRate) = (Int32(Self.bins), Int32(Self.fftSize), Int32(Self.sampleRate))
        var features = features
        var voice = voice
        var output = [Double](repeating: 0, count: Int(WorldSynthesisSampleCount(Int32(count), frameMs, sampleRate)))
        var tension = [Double](repeating: tension, count: count)
        var voicing = [Double](repeating: voicing, count: count)
        if usesHarmonics {
            _ = WorldSynthesisContinuousNoise(&features.f0, Int32(count), &features.spectrum, &features.harmonicSpectrum, &features.aperiodicity,
                                              &voice.stretch, fftSize, Int32(hopSize), sampleRate, seed, &output,
                                              &voice.gender, &tension, &voice.breathiness, &voicing)
        } else {
            _ = WorldSynthesis(&features.f0, Int32(count), &features.spectrum, false, bins, &features.aperiodicity, false, fftSize,
                               frameMs, sampleRate, &output, &voice.gender, &tension, &voice.breathiness, &voicing)
        }
        return output.map { Float($0) }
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

/// A segment's features, stretched to its length on the frames of the phrase.
struct AnalyzedSegment {
    enum Failure: Error { case emptyRange, cutoffExceedsDuration }

    let features: Worldline.Features
    /// What to multiply the pitch of each of those frames by.
    let modulation: [Double]
    /// How much slower than the sample each of them goes.
    let stretch: [Double]
    /// See `Worldline.Voice`.
    let gender: Double
    let breathiness: Double
    /// Frames of `features` before the segment starts; negative when the segment starts first.
    let skip: Int
    /// Phrase frames: start, end of the fade-in, start of the fade-out, end.
    let start: Int
    let fadeInEnd: Int
    let fadeOutStart: Int
    let end: Int

    init(_ segment: Phrase.Segment, source: SourceSample, cache: AnalysisCache) throws {
        let frameMs = source.engine.frameMs
        let skipped = Int((segment.skip / frameMs).roundedToEven)
        start = max(0, Int((segment.position / frameMs).roundedToEven))
        fadeInEnd = max(start + 1, Int(((segment.position + segment.fadeIn) / frameMs).roundedToEven))
        end = Int(((segment.position + segment.length) / frameMs).roundedToEven)
        fadeOutStart = min(end - 1, Int(((segment.position + segment.length - segment.fadeOut) / frameMs).roundedToEven))
        // Only the frames that will sound.
        let used = max(0, skipped)..<max(0, skipped, skipped + end - start)
        skip = min(0, skipped)
        (features, modulation, stretch) = try Self.stretch(segment, frames: used, source: source, cache: cache)
        gender = 0.5 + Double(segment.gender) * 0.005
        breathiness = Double(segment.breath) * 0.01
    }

    /// - Parameter classic: as the resampler has it, which gets all frames, and levels the result instead of the sample.
    static func stretch(_ segment: Phrase.Segment, frames: Range<Int>, source: SourceSample, cache: AnalysisCache,
                        classic: Bool = false) throws -> (Worldline.Features, modulation: [Double], stretch: [Double]) {
        let engine = source.engine
        let frameMs = engine.frameMs
        let hop = engine.hopSize
        let totalMs = Double(source.samples.count) / Double(Worldline.sampleRate) * 1000
        let endMs = segment.cutoff < 0 ? segment.offset - segment.cutoff : totalMs - segment.cutoff
        if classic && endMs > totalMs + 0.1 { throw Failure.cutoffExceedsDuration }
        let firstFrame = max(0, Int(segment.offset / frameMs))
        let endFrame = min(source.f0.count, Int(clamping: (endMs / frameMs).rounded(.up)))
        guard endFrame > firstFrame else { throw Failure.emptyRange }
        let offsetInFrame = max(0, segment.offset - Double(firstFrame) * frameMs)

        // Only the used range is analyzed, and two frames around it.
        let from = max(0, firstFrame - 2)
        let to = min(source.f0.count, endFrame + 2)
        let f0 = Array(source.f0[from..<to])
        let available = from * hop..<max(from * hop, min(source.samples.count, to * hop))
        func cut(_ whole: [Float]) -> [Float] {
            Array(whole[available]) + repeatElement(0, count: (to - from) * hop - available.count)
        }
        let samples = cut(source.samples)
        let gain = classic ? 1 : Float(segment.volume) * 0.01 * levelingGain(samples, f0: f0, filePeak: source.peak, amount: segment.normalize)
        let analyzed = cache.analysis(for: .init(file: segment.file, from: from, to: to, gain: gain)) {
            engine.analyze(samples.map { $0 * gain }, harmonics: source.harmonics.map { cut($0).map { $0 * gain } }, f0: f0)
        }

        // The consonant keeps its speed, set by the velocity. The rest is slowed down to fill the length, never sped up.
        let totalCount = Int((segment.stretchedLength / frameMs).rounded(.up))
        let consonantSpeed = pow(0.5, 1 - Double(segment.velocity) / 100)
        let sourceVowelMs = Double(endFrame - firstFrame) * frameMs - offsetInFrame - segment.consonant
        let consonantMs = segment.consonant / consonantSpeed
        let vowelMs = Double(totalCount) * frameMs - consonantMs
        let vowelSpeed = vowelMs > 0 ? (sourceVowelMs / vowelMs).clamped(to: 0.01...1) : 1

        let bins = Worldline.bins
        let frames = classic ? frames : frames.clamped(to: 0..<totalCount)
        let count = frames.count
        var result = Worldline.Features(f0: .init(repeating: 0, count: count), hasHarmonics: engine.usesHarmonics)
        let deviation = classic ? [] : f0.map { Self.modulation(of: $0, average: source.averageF0, amount: segment.modulation) }
        var modulation = [Double](repeating: 1, count: count)
        var stretch = modulation
        for i in 0..<count {
            // Classic repeats the two edge frames to let synthesis settle.
            let frame = (frames.lowerBound + i).clamped(to: 0...(totalCount - 1))
            let ms = Double(frame) * frameMs
            let sourceMs = ms < consonantMs ? ms * consonantSpeed : segment.consonant + (ms - consonantMs) * vowelSpeed
            stretch[i] = 1 / (ms < consonantMs ? consonantSpeed : vowelSpeed)
            let position = ((sourceMs + offsetInFrame) / frameMs + Double(firstFrame - from)).clamped(to: 0...Double(f0.count - 1))
            let index = Int(position)
            let next = min(index + 1, f0.count - 1)
            let t = index + 1 < f0.count ? position - Double(index) : 0
            result.f0[i] = f0[index] * (1 - t) + f0[next] * t
            if !classic { modulation[i] = deviation[index] * (1 - t) + deviation[next] * t }
            for k in 0..<bins {
                result.spectrum[i * bins + k] = Double(analyzed.spectrum[index * bins + k]) * (1 - t)
                    + Double(analyzed.spectrum[next * bins + k]) * t
                result.aperiodicity[i * bins + k] = Double(analyzed.aperiodicity[index * bins + k]) * (1 - t)
                    + Double(analyzed.aperiodicity[next * bins + k]) * t
            }
            if engine.usesHarmonics {
                for k in 0..<bins {
                    result.harmonicSpectrum[i * bins + k] = Double(analyzed.harmonicSpectrum[index * bins + k]) * (1 - t)
                        + Double(analyzed.harmonicSpectrum[next * bins + k]) * t
                }
            }
        }
        return (result, modulation, stretch)
    }

    /// How far the sample's own pitch is from its average there. Values far off are mistakes of the pitch detection.
    private static func modulation(of f0: Double, average: Double, amount: Int) -> Double {
        guard amount != 0, f0 > Worldline.f0Floor, average > 0, abs(log2(f0 / average)) < 0.5 else { return 1 }
        return pow(f0 / average, Double(amount) * 0.01)
    }

    /// Brings the peak towards 0.5. Mostly unvoiced ranges go by the peak of the whole file instead of their own,
    /// or consonants would be blown up.
    private static func levelingGain(_ samples: [Float], f0: [Double], filePeak: Float, amount: Int) -> Float {
        let peak = samples.lazy.map(abs).max() ?? 0
        let voiced = Double(f0.count { $0 > Worldline.f0Floor }) / Double(f0.count)
        let weight = Float(1 / (1 + exp(5 - 10 * voiced)))
        let level = peak * weight + filePeak * (1 - weight)
        return level < 1e-3 ? 1 : Float(pow(Double(0.5 / level), Double(amount) * 0.01))
    }
}

extension Worldline {
    /// Cross-fades the segments and puts the phrase's pitch on them.
    func blend(_ segments: [AnalyzedSegment], f0 curve: [Double]) -> (Features, voice: Voice) {
        let bins = Self.bins
        let count = (segments.map(\.end).max() ?? -1) + 1
        var result = Features(f0: .init(repeating: 0, count: count), spectrum: 1e-12, aperiodicity: 1, hasHarmonics: usesHarmonics)
        var voice = Voice(gender: .init(repeating: 0.5, count: count), breathiness: .init(repeating: 0.5, count: count),
                          stretch: .init(repeating: 1, count: count))
        var modulation = [Double](repeating: 1, count: count)
        var isUsed = [Bool](repeating: false, count: count)
        for segment in segments {
            let features = segment.features
            // A lengthened preutterance can start before the sample does; that part stays silent.
            let first = max(segment.start, segment.start - segment.skip)
            let end = min(segment.end, segment.start - segment.skip + features.count)
            guard first < end else { continue }
            for frame in first..<end {
                let weight = if frame < segment.fadeInEnd {
                    Double(frame - segment.start) / Double(segment.fadeInEnd - segment.start)
                } else if frame >= segment.fadeOutStart {
                    Double(segment.end - frame) / Double(segment.end - segment.fadeOutStart)
                } else {
                    1.0
                }
                let source = segment.skip + frame - segment.start
                if !isUsed[frame] || weight > 0.5 {
                    result.f0[frame] = features.f0[source]
                }
                let (old, new) = isUsed[frame] ? (1 - weight, weight) : (0, 1)
                voice.gender[frame] = voice.gender[frame] * old + segment.gender * new
                voice.breathiness[frame] = voice.breathiness[frame] * old + segment.breathiness * new
                voice.stretch[frame] = voice.stretch[frame] * old + segment.stretch[source] * new
                modulation[frame] = modulation[frame] * old + segment.modulation[source] * new
                for k in 0..<bins {
                    result.spectrum[frame * bins + k] += features.spectrum[source * bins + k] * weight
                    result.aperiodicity[frame * bins + k] = result.aperiodicity[frame * bins + k] * old + features.aperiodicity[source * bins + k] * new
                }
                if usesHarmonics {
                    for k in 0..<bins {
                        result.harmonicSpectrum[frame * bins + k] += features.harmonicSpectrum[source * bins + k] * weight
                    }
                }
                isUsed[frame] = true
            }
        }
        if count >= 2 {
            result.f0[count - 1] = result.f0[count - 2]
            voice.stretch[count - 1] = voice.stretch[count - 2]
            for k in 0..<bins {
                result.spectrum[(count - 1) * bins + k] = result.spectrum[(count - 2) * bins + k]
                result.aperiodicity[(count - 1) * bins + k] = result.aperiodicity[(count - 2) * bins + k]
                if usesHarmonics {
                    result.harmonicSpectrum[(count - 1) * bins + k] = result.harmonicSpectrum[(count - 2) * bins + k]
                }
            }
        }
        for frame in 0..<count where result.f0[frame] > Self.f0Floor {
            result.f0[frame] = (frame < curve.count ? curve[frame] : curve.last ?? 0) * modulation[frame]
        }
        return (result, voice)
    }
}
