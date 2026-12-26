import Foundation

/// Audio of one phrase, to be added to the song at `start`.
public struct RenderedPhrase: Sendable {
    /// In samples of 44.1 kHz from the start of the song; negative when the first consonant comes before it.
    public var start: Int
    public var samples: [Float]
}

/// Renders phrases with one voicebank. Safe to use from several threads.
public final class Renderer: Sendable {
    /// How phrases are made. OpenUtau has the same renderers.
    public enum Engine: Sendable, Equatable {
        case worldlineR
        /// WORLDLINE-R1.1, which takes the noise of a voice apart from the rest.
        case worldlineR11(HarmonicSeparator)
        /// OpenUtau Classic with the built-in worldline resampler.
        case classic(wavtool: Wavtool)

        public static var classic: Self { .classic(wavtool: .simple) }

        /// What analyzes the samples, and tells how long and how fine phrases may be.
        var worldline: Worldline {
            switch self {
            case .worldlineR, .classic: .r
            case .worldlineR11: .r11
            }
        }

        var separator: HarmonicSeparator? {
            switch self {
            case .worldlineR, .classic: nil
            case .worldlineR11(let separator): separator
            }
        }
    }

    /// What puts the phonemes of Classic together, by OpenUtau's names and in its order.
    public enum Wavtool: String, CaseIterable, Sendable {
        case convergence
        case coalesce
        case simple

        public static let usual = convergence
    }

    public static let sampleRate = Worldline.sampleRate
    /// What phrases are multiplied with in a song. OpenUtau does so for each side of a track that is in the middle.
    static let songGain = Float(0.5).squareRoot()

    public let voicebank: Voicebank
    public let phonemizer: any Phonemizer
    public let engine: Engine
    /// Decoded samples with their pitch and harmonic part, which take longer to find than the rest of a segment.
    private let sources = LimitedCache<URL, SourceSample>(limit: CacheLimit.bytes)
    private let analyses = AnalysisCache(limit: CacheLimit.bytes)

    /// What Classic made of each phoneme, up to about three minutes.
    private let resamples = LimitedCache<ClassicItem.ResampleKey, [Float]>(limit: 32 << 20)

    public init(voicebank: Voicebank, phonemizer: any Phonemizer = LyricPhonemizer(), engine: Engine = .worldlineR) {
        self.voicebank = voicebank
        self.phonemizer = phonemizer
        self.engine = engine
    }

    public func phrases(of score: Score) -> (phrases: [Phrase], problems: [RenderProblem]) {
        Phrase.build(score: score, voicebank: voicebank, phonemizer: phonemizer, engine: engine)
    }

    /// About how many bytes it takes to render a phrase.
    func memory(for phrase: Phrase) -> Int { Int(phrase.lengthMs / 1000 * Double(engine.worldline.bytesPerSecond)) }

    /// At the level the engine gives it. The phrase has to be from `phrases(of:)` of a renderer with the same engine.
    /// Fails when a sample cannot be read or its oto entry leaves nothing of it.
    public func render(_ phrase: Phrase) throws -> RenderedPhrase {
        try render(phrase, seed: phrase.seed)
    }

    /// - Parameter seed: of the noise that WORLDLINE-R1.1 makes.
    func render(_ phrase: Phrase, seed: UInt64) throws -> RenderedPhrase {
        let samples: [Float]
        switch engine {
        case .worldlineR, .worldlineR11:
            let segments = try phrase.segments.map { segment in
                try withSource(segment) { try AnalyzedSegment(segment, source: $0, cache: analyses) }
            }
            let (features, voice) = engine.worldline.blend(segments, f0: phrase.f0)
            samples = engine.worldline.synthesize(features, voice: voice, seed: seed)
        case .classic(let wavtool):
            var output: [Float] = []
            var alignment = PhaseAlignment()
            var coalesce = Coalesce()
            for segment in phrase.segments {
                guard let item = segment.classic, item.engine == engine else { throw Failure.incompatiblePhrase }
                let key = item.resampleKey(for: segment)
                let audio = try resamples.value(for: key, bytes: { key.pitchBytes + $0.count * MemoryLayout<Float>.stride }) {
                    try withSource(segment) { try item.resample(segment, source: $0, cache: analyses) }
                }
                if wavtool == .coalesce {
                    coalesce.mix(audio, item: item, into: &output)
                } else {
                    item.mix(audio, alignment: &alignment, into: &output)
                }
            }
            if wavtool == .coalesce { Coalesce.softClip(&output) }
            samples = output
        }
        return RenderedPhrase(start: Int(phrase.startMs * Double(Self.sampleRate) / 1000), samples: samples)
    }

    private enum Failure: Error { case incompatiblePhrase }

    /// Errors tell which sample they are about.
    private func withSource<T>(_ segment: Phrase.Segment, _ body: (SourceSample) throws -> T) throws -> T {
        do {
            return try body(sources.value(for: segment.file, bytes: \.bytes) {
                try SourceSample(contentsOf: segment.file, separator: engine.separator)
            })
        } catch {
            throw RenderError(alias: segment.alias, file: segment.file, underlying: error)
        }
    }

    /// Renders a whole song at the level of OpenUtau, using all cores. Audio from before the start of the song is cut off.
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
                audio[rendered.start + k] += sample * Self.songGain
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
