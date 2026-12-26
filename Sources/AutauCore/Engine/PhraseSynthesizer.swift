import CPhrase
import Foundation

/// One phrase in ou-render-kit, or one note of Classic: parts of samples are analyzed, stretched and cross-faded as
/// WORLD features, and synthesized in one go.
final class PhraseSynthesizer {
    enum Failure: Error { case emptyRange, cutoffExceedsDuration, failed }

    /// The library refuses values further out, which damaged oto entries have. Nothing that is heard changes by this.
    private static let largest = 1e9

    private let engine: Worldline
    private let phrase: OpaquePointer

    init(_ engine: Worldline) throws {
        guard let phrase = PhraseCreate(Int32(engine.hopSize), engine.usesHarmonics ? 1 : 0) else { throw Failure.failed }
        self.engine = engine
        self.phrase = phrase
    }

    deinit { PhraseFree(phrase) }

    /// Cross-fades the segment with what is there.
    func add(_ segment: Phrase.Segment, source: SourceSample, cache: AnalysisCache) throws {
        var part = Self.part(of: segment)
        try withAnalysis(&part, of: segment.file, source: source, cache: cache) {
            PhraseAdd(phrase, $0, $1, $2, $3)
        }
    }

    /// For Classic: puts the stretched sound of one note there, as it is. Volume, leveling and pitch are for the caller.
    /// - Parameter breathiness: as the engine takes it, in place of the segment's.
    func setNote(_ segment: Phrase.Segment, frames: Range<Int>, breathiness: Double, source: SourceSample, cache: AnalysisCache) throws {
        var part = Self.part(of: segment)
        part.breathiness = breathiness
        part.volume = 100
        part.normalize = 0
        part.modulation = 0
        try withAnalysis(&part, of: segment.file, source: source, cache: cache) {
            PhraseSetNote(phrase, $0, $1, $2, $3, Int32(frames.lowerBound), Int32(frames.count))
        }
    }

    /// Puts the pitch in Hz of each frame on the voiced ones. To call once, after all segments.
    func setPitch(_ curve: [Double]) throws {
        try Self.check(PhraseSetPitch(phrase, curve, Int32(clamping: curve.count)))
    }

    /// What to add to the sound of each frame. To call once, after all segments.
    func setCurves(_ curves: SoundCurves) throws {
        let count = [curves.gender, curves.breathiness, curves.tension, curves.voicing].map(\.count).max() ?? 0
        func pointer(_ values: UnsafeBufferPointer<Double>) -> UnsafePointer<Double>? { values.isEmpty ? nil : values.baseAddress }
        let result = curves.gender.withUnsafeBufferPointer { gender in
            curves.breathiness.withUnsafeBufferPointer { breathiness in
                curves.tension.withUnsafeBufferPointer { tension in
                    curves.voicing.withUnsafeBufferPointer { voicing in
                        // Those that are not empty have a value for each frame.
                        var input = PhraseCurves(gender: pointer(gender), breathiness: pointer(breathiness), tension: pointer(tension),
                                                 voicing: pointer(voicing))
                        return PhraseSetCurves(phrase, &input, Int32(clamping: count))
                    }
                }
            }
        }
        try Self.check(result)
    }

    /// Puts the recording of a segment there as it is.
    static func addDirect(_ segment: Phrase.Segment, envelope: [PhonemePlace.EnvelopePoint], source: SourceSample, to samples: inout [Float]) throws {
        var part = part(of: segment)
        // What there is no time for is left out; what there is too much time for starts later.
        let left = max(0, part.skip), late = max(0, -part.skip)
        part.offset += left
        if part.cutoff < 0 {
            part.cutoff += left
            guard part.cutoff < 0 else { return }
        }
        part.position += late
        let points = envelope.map { PhraseEnvelopePoint(x: Double($0.x) - late, y: Double($0.y)) }
        let result = PhraseApplyDirect(&samples, Int32(clamping: samples.count), source.samples, Int32(clamping: source.samples.count),
                                       part.offset, part.cutoff, part.position, points, Int32(points.count))
        if result != kPhraseEmpty { try check(result) }
    }

    static func apply(_ gains: PhraseGains, to samples: inout [Float]) throws {
        try check(PhraseApplyGains(&samples, Int32(clamping: samples.count), gains.values, gains.ends, Int32(clamping: gains.values.count)))
    }

    /// Of each frame; 0 where unvoiced.
    var f0: [Double] { Array(UnsafeBufferPointer(start: PhraseF0(phrase), count: Int(PhraseFrameCount(phrase)))) }

    /// - Parameters:
    ///   - tension, voicing: from 0 to 1, the same all the way; 0.5 and 1 change nothing.
    ///   - seed: of the noise, for the engine that makes its own.
    func synthesize(tension: Double = 0.5, voicing: Double = 1, seed: UInt64 = 0) throws -> [Float] {
        var output = [Float](repeating: 0, count: Int(PhraseSampleCount(phrase)))
        try Self.check(PhraseSynthesize(phrase, tension, voicing, seed, &output))
        return output
    }

    private static func part(of segment: Phrase.Segment) -> PhraseSegment {
        func bounded(_ value: Double) -> Double { value.clamped(to: -largest...largest) }
        return PhraseSegment(
            offset: bounded(segment.offset), consonant: bounded(segment.consonant), cutoff: bounded(segment.cutoff),
            skip: bounded(segment.skip), stretched_length: bounded(segment.stretchedLength),
            position: segment.position, length: segment.length, fade_in: segment.fadeIn, fade_out: segment.fadeOut,
            gender: 0.5 + Double(segment.gender) * 0.005, breathiness: Double(segment.breath) * 0.01,
            velocity: Int32(clamping: segment.velocity), volume: Int32(clamping: segment.volume),
            normalize: Int32(clamping: segment.normalize), modulation: Int32(clamping: segment.modulation))
    }

    /// Finds the range of the sample that the segment uses, and analyzes it unless that was done before.
    private func withAnalysis(_ segment: inout PhraseSegment, of file: URL, source: SourceSample, cache: AnalysisCache,
                              _ body: (UnsafePointer<PhraseSource>, UnsafePointer<PhraseSegment>, UnsafePointer<PhraseRange>,
                                       [Float]) -> PhraseResult) throws {
        // Without a pointer, an empty harmonic part would count as none.
        let harmonics = source.harmonics.map { $0.isEmpty ? [0] : $0 }
        try source.samples.withUnsafeBufferPointer { samples in
            try (harmonics ?? []).withUnsafeBufferPointer { harmonicSamples in
                try source.f0.withUnsafeBufferPointer { f0 in
                    var input = PhraseSource(
                        samples: samples.baseAddress, harmonics: harmonics == nil ? nil : harmonicSamples.baseAddress,
                        f0: f0.baseAddress, average_f0: source.averageF0, hop_size: Int32(source.engine.hopSize), first_frame: 0,
                        sample_count: Int32(clamping: samples.count), frame_count: Int32(clamping: f0.count),
                        total_samples: Int32(clamping: samples.count), total_frames: Int32(clamping: f0.count), peak: source.peak)
                    var range = PhraseRange()
                    try Self.check(PhraseFindRange(&input, &segment, &range))
                    let key = AnalysisCache.Key(file: file, from: Int(range.from), to: Int(range.to), gain: range.gain)
                    let analysis = try cache.analysis(for: key) {
                        var analysis = [Float](repeating: 0, count: Int(PhraseAnalysisSize(&input, &range)))
                        try Self.check(PhraseAnalyze(&input, &range, &analysis))
                        return analysis
                    }
                    try Self.check(body(&input, &segment, &range, analysis))
                }
            }
        }
    }

    private static func check(_ result: PhraseResult) throws {
        if result == kPhraseEmpty { throw Failure.emptyRange }
        guard result == kPhraseOk else { throw Failure.failed }
    }
}
