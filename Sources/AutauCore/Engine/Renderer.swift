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
        case coalesce
    }

    public enum Engine: Sendable, Equatable {
        case worldlineR
        /// OpenUtau Classic with the built-in worldline resampler.
        case classic(wavtool: Wavtool)

        public static var classic: Self { .classic(wavtool: .simple) }
    }

    public let engine: Engine
    public static let sampleRate = Worldline.sampleRate

    public let voicebank: Voicebank
    public let phonemizer: any Phonemizer
    private let sources = SourceCache()
    private let analyses = AnalysisCache(limit: 128 << 20)

    // About three minutes of mono audio. Each renderer owns a single voicebank.
    private let resamples = RenderCache<ClassicItem.ResampleKey, [Float]>(limit: 32 << 20) { key, samples in
        key.pitchBytes + samples.count * MemoryLayout<Float>.stride
    }

    public convenience init(voicebank: Voicebank, phonemizer: any Phonemizer = LyricPhonemizer()) {
        self.init(voicebank: voicebank, phonemizer: phonemizer, engine: .worldlineR)
    }

    public init(voicebank: Voicebank, phonemizer: any Phonemizer = LyricPhonemizer(), engine: Engine) {
        self.engine = engine
        self.voicebank = voicebank
        self.phonemizer = phonemizer
    }

    public func phrases(of score: Score) -> (phrases: [Phrase], problems: [RenderProblem]) {
        Phrase.build(score: score, voicebank: voicebank, phonemizer: phonemizer, engine: engine)
    }

    /// Use a phrase built by this engine. Errors identify the sample that could not be rendered.
    public func render(_ phrase: Phrase) throws -> RenderedPhrase {
        let samples: [Float]
        switch engine {
        case .worldlineR:
            let segments = try phrase.segments.map { segment in
                try withSource(segment) { try AnalyzedSegment(segment, source: $0, cache: analyses) }
            }
            let (features, voice) = Worldline.blend(segments, f0: phrase.f0)
            samples = Worldline.synthesize(features, voice: voice)
        case .classic(let wavtool):
            var output: [Float] = []
            var alignment = PhaseAlignment()
            var coalesce = Coalesce()
            for segment in phrase.segments {
                guard let item = segment.classic, item.engine == engine else { throw Failure.incompatiblePhrase }
                let audio = try resamples.value(for: item.resampleKey(for: segment)) {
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

    private func withSource<T>(_ segment: Phrase.Segment, _ body: (SourceSample) throws -> T) throws -> T {
        do {
            return try body(sources.sample(at: segment.file))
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

/// Decoded samples and their pitch, which takes longer to find than the rest of a segment.
private final class SourceCache: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [URL: SourceSample] = [:]

    func sample(at file: URL) throws -> SourceSample {
        if let sample = lock.withLock({ samples[file] }) {
            return sample
        }
        // Two threads may both load a file the first time; the results are the same.
        let sample = try SourceSample(contentsOf: file)
        lock.withLock { samples[file] = sample }
        return sample
    }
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
