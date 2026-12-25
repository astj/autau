import Foundation

/// Audio of one phrase, to be added to the song at `start`.
public struct RenderedPhrase: Sendable {
    /// In samples of 44.1 kHz from the start of the song; negative when the first consonant comes before it.
    public var start: Int
    public var samples: [Float]
}

/// Renders phrases with one voicebank. Safe to use from several threads.
public final class Renderer: Sendable {
    public enum Wavtool: Sendable {
        case simple
        case convergence
    }

    /// How a phrase is made from the samples.
    public enum Engine: Sendable {
        case worldlineR
        case worldlineR11(HarmonicSeparator)
        /// OpenUtau Classic with the built-in worldline resampler.
        case classic(wavtool: Wavtool)

        public static var classic: Self { .classic(wavtool: .simple) }

        /// The frames it works on.
        var worldline: Worldline {
            if case .worldlineR11 = self { .r11 } else { .r }
        }

        var separator: HarmonicSeparator? {
            if case let .worldlineR11(separator) = self { separator } else { nil }
        }
    }

    public static let sampleRate = Worldline.sampleRate

    public let voicebank: Voicebank
    public let phonemizer: any Phonemizer
    public let engine: Engine
    /// Decoded samples with their pitch and harmonic part, which take longer to find than the rest of a segment.
    private let sources = LimitedCache<URL, SourceSample>(limit: CacheLimit.bytes)
    private let analyses = AnalysisCache(limit: CacheLimit.bytes)
    /// What the resampler made of the notes. About three minutes of audio.
    private let resamples = LimitedCache<ClassicItem.ResampleKey, [Float]>(limit: 32 << 20)

    public init(voicebank: Voicebank, phonemizer: any Phonemizer = LyricPhonemizer(), engine: Engine) {
        self.voicebank = voicebank
        self.phonemizer = phonemizer
        self.engine = engine
    }

    /// - Parameter separator: makes it WORLDLINE-R1.1 instead of WORLDLINE-R.
    public convenience init(voicebank: Voicebank, phonemizer: any Phonemizer = LyricPhonemizer(), separator: HarmonicSeparator? = nil) {
        self.init(voicebank: voicebank, phonemizer: phonemizer, engine: separator.map { .worldlineR11($0) } ?? .worldlineR)
    }

    public func phrases(of score: Score) -> (phrases: [Phrase], problems: [RenderProblem]) {
        Phrase.build(score: score, voicebank: voicebank, phonemizer: phonemizer, engine: engine)
    }

    /// Takes a phrase that was built for the same engine. Fails when a sample cannot be read or its oto entry leaves
    /// nothing of it.
    public func render(_ phrase: Phrase) throws -> RenderedPhrase {
        try render(phrase, seed: phrase.seed)
    }

    /// - Parameter seed: of the noise that WORLDLINE-R1.1 makes.
    func render(_ phrase: Phrase, seed: UInt64) throws -> RenderedPhrase {
        let samples: [Float]
        switch engine {
        case .worldlineR, .worldlineR11:
            let segments = try phrase.segments.map { segment in
                try withSource(of: segment) { try AnalyzedSegment(segment, source: $0, cache: analyses) }
            }
            let (features, voice) = engine.worldline.blend(segments, f0: phrase.f0)
            samples = engine.worldline.synthesize(features, voice: voice, seed: seed)
        case let .classic(wavtool):
            var output: [Float] = []
            var alignment = PhaseAlignment()
            for segment in phrase.segments {
                guard let item = segment.classic, item.wavtool == wavtool else { throw Failure.incompatiblePhrase }
                let key = item.resampleKey(for: segment)
                let audio = try resamples.value(for: key, bytes: { key.pitchBytes + $0.count * MemoryLayout<Float>.size }) {
                    try withSource(of: segment) { try item.resample(segment, source: $0, cache: analyses) }
                }
                item.mix(audio, alignment: &alignment, into: &output)
            }
            samples = output
        }
        return RenderedPhrase(start: Int(phrase.startMs * Double(Self.sampleRate) / 1000), samples: samples)
    }

    private enum Failure: Error { case incompatiblePhrase }

    private func withSource<T>(of segment: Phrase.Segment, _ body: (SourceSample) throws -> T) throws -> T {
        do {
            return try body(sources.value(for: segment.file, bytes: \.bytes) {
                try SourceSample(contentsOf: segment.file, separator: engine.separator)
            })
        } catch {
            throw RenderError(alias: segment.alias, file: segment.file, underlying: error)
        }
    }

    /// Renders a whole song, using all cores. Audio from before the start of the song is cut off.
    public func render(_ score: Score) throws -> (audio: [Float], problems: [RenderProblem]) {
        let (phrases, problems) = phrases(of: score)
        let results = ResultBox(count: phrases.count)
        DispatchQueue.concurrentPerform(iterations: phrases.count) { i in
            results[i] = Result { try self.render(phrases[i]) }
        }
        var audio: [Float] = []
        for i in phrases.indices {
            let rendered = try results[i]!.get()
            let end = rendered.start + rendered.samples.count
            if end > audio.count {
                audio.append(contentsOf: repeatElement(0, count: end - audio.count))
            }
            for (k, sample) in rendered.samples.enumerated() where rendered.start + k >= 0 {
                audio[rendered.start + k] += sample
            }
        }
        return (audio, problems)
    }
}

public struct RenderError: Error, CustomStringConvertible {
    public var alias: String
    public var file: URL
    public var underlying: any Error

    public var description: String { "\(alias) (\(file.lastPathComponent)): \(underlying)" }
}

private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Result<RenderedPhrase, any Error>?]

    init(count: Int) { results = .init(repeating: nil, count: count) }

    subscript(index: Int) -> Result<RenderedPhrase, any Error>? {
        get { lock.withLock { results[index] } }
        set { lock.withLock { results[index] = newValue } }
    }
}
