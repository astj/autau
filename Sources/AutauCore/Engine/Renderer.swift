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
        /// OpenUtau Classic. The built-in worldline resampler makes the notes when there is no other one.
        case classic(resampler: (any Resampler)? = nil, wavtool: Wavtool = .simple)

        public static var classic: Self { .classic() }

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

        public static func == (a: Engine, b: Engine) -> Bool {
            switch (a, b) {
            case (.worldlineR, .worldlineR): true
            case let (.worldlineR11(a), .worldlineR11(b)): a == b
            case let (.classic(a, wavtool), .classic(b, otherWavtool)): a === b && wavtool == otherWavtool
            default: false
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
    /// What resamplers have asked for.
    private let harmonics = LimitedCache<URL, [Float]>(limit: CacheLimit.bytes)
    private let pitches = LimitedCache<PitchKey, [Double]>(limit: 8 << 20)

    private struct PitchKey: Hashable {
        var file: URL
        var hopSize: Int
    }

    public init(voicebank: Voicebank, phonemizer: any Phonemizer = LyricPhonemizer(), engine: Engine = .worldlineR) {
        self.voicebank = voicebank
        self.phonemizer = phonemizer
        self.engine = engine
    }

    public func phrases(of score: Score) -> (phrases: [Phrase], problems: [RenderProblem]) {
        let plan = plan(of: score)
        return (plan.phrases, plan.problems)
    }

    func plan(of score: Score) -> Phrase.Plan {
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
        var samples: [Float]
        switch engine {
        case .worldlineR, .worldlineR11:
            let synthesizer = try PhraseSynthesizer(engine.worldline)
            for var segment in phrase.segments {
                if segment.direct != nil { segment.volume = 0 }
                try withSource(segment) { try synthesizer.add(segment, source: $0, cache: analyses) }
            }
            try synthesizer.setPitch(phrase.f0)
            if let curves = phrase.curves { try synthesizer.setCurves(curves) }
            samples = try synthesizer.synthesize(seed: seed)
            for segment in phrase.segments {
                guard let envelope = segment.direct else { continue }
                try withSource(segment) { try PhraseSynthesizer.addDirect(segment, envelope: envelope, source: $0, to: &samples) }
            }
        case let .classic(resampler, wavtool):
            let mixer = WavtoolMixer(wavtool)
            for segment in phrase.segments {
                guard let item = segment.classic, item.wavtool == wavtool, item.isForWorldline == (resampler == nil) else {
                    throw Failure.incompatiblePhrase
                }
                let key = item.resampleKey(for: segment)
                let audio = try segment.direct != nil ? withSource(segment) { $0.part(of: segment) } : resamples.value(for: key, bytes: { key.pitchBytes + $0.count * MemoryLayout<Float>.stride }) {
                    try withSource(segment) { try resample(item, of: segment, source: $0, with: resampler) }
                }
                guard mixer.add(audio, item: item) else { throw Failure.incompatiblePhrase }
            }
            samples = mixer.finish()
        }
        if let gains = phrase.gains { try PhraseSynthesizer.apply(gains, to: &samples) }
        return RenderedPhrase(start: Int(phrase.startMs * Double(Self.sampleRate) / 1000), samples: samples)
    }

    private enum Failure: Error { case incompatiblePhrase, tooLongNote }

    private func resample(_ item: ClassicItem, of segment: Phrase.Segment, source: SourceSample, with resampler: (any Resampler)?) throws -> [Float] {
        guard !item.isTooLong else { throw Failure.tooLongNote }
        let samples: [Float]?
        if let resampler {
            let (file, input) = (segment.file, source.samples)
            samples = try item.item(for: segment, source: source, f0: { [pitches] hopSize in
                pitches.value(for: PitchKey(file: file, hopSize: hopSize), bytes: { $0.count * MemoryLayout<Double>.size }) {
                    SourceSample.f0(of: input, in: file, hopSize: hopSize)
                }
            }, harmonic: { [harmonics] separator in
                try harmonics.value(for: file, bytes: { $0.count * MemoryLayout<Float>.size }) { try separator.harmonic(of: input) }
            }).map { try resampler.resample($0) }
        } else {
            samples = try item.resample(segment, source: source, cache: analyses)
        }
        guard let samples else { throw Failure.incompatiblePhrase }
        return ClassicItem.quantized(samples)
    }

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
