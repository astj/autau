import Foundation

/// Audio of one phrase, to be added to the song at `start`.
public struct RenderedPhrase: Sendable {
    /// In samples of 44.1 kHz from the start of the song; negative when the first consonant comes before it.
    public var start: Int
    public var samples: [Float]
}

/// Renders phrases with one voicebank. Safe to use from several threads.
public final class Renderer: Sendable {
    public static let sampleRate = Worldline.sampleRate

    public let voicebank: Voicebank
    public let phonemizer: any Phonemizer
    private let engine: Worldline
    private let sources: SourceCache
    private let analyses = AnalysisCache(limit: 128 << 20)

    /// - Parameter separator: makes it WORLDLINE-R1.1 instead of WORLDLINE-R.
    public init(voicebank: Voicebank, phonemizer: any Phonemizer = LyricPhonemizer(), separator: HarmonicSeparator? = nil) {
        self.voicebank = voicebank
        self.phonemizer = phonemizer
        engine = separator == nil ? .r : .r11
        sources = SourceCache(separator: separator)
    }

    public func phrases(of score: Score) -> (phrases: [Phrase], problems: [RenderProblem]) {
        Phrase.build(score: score, voicebank: voicebank, phonemizer: phonemizer, engine: engine)
    }

    /// Fails when a sample cannot be read or its oto entry leaves nothing of it.
    public func render(_ phrase: Phrase) throws -> RenderedPhrase {
        try render(phrase, seed: phrase.seed)
    }

    /// - Parameter seed: of the noise that WORLDLINE-R1.1 makes.
    func render(_ phrase: Phrase, seed: UInt64) throws -> RenderedPhrase {
        let segments = try phrase.segments.map { segment in
            do {
                return try AnalyzedSegment(segment, source: sources.sample(at: segment.file), cache: analyses)
            } catch {
                throw RenderError(alias: segment.alias, file: segment.file, underlying: error)
            }
        }
        let (features, voice) = engine.blend(segments, f0: phrase.f0)
        let samples = engine.synthesize(features, voice: voice, seed: seed)
        return RenderedPhrase(start: Int(phrase.startMs * Double(Self.sampleRate) / 1000), samples: samples)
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

/// Decoded samples with their pitch and harmonic part, which take longer to find than the rest of a segment.
private final class SourceCache: @unchecked Sendable {
    private let separator: HarmonicSeparator?
    private let condition = NSCondition()
    private var samples: [URL: SourceSample] = [:]
    private var loading: Set<URL> = []

    init(separator: HarmonicSeparator?) { self.separator = separator }

    /// Threads that want the same file wait for the first of them to load it.
    func sample(at file: URL) throws -> SourceSample {
        condition.lock()
        defer { condition.unlock() }
        while loading.contains(file) { condition.wait() }
        if let sample = samples[file] {
            return sample
        }
        loading.insert(file)
        condition.unlock()
        let result = Result { try SourceSample(contentsOf: file, separator: separator) }
        condition.lock()
        loading.remove(file)
        condition.broadcast()
        samples[file] = try? result.get()
        return try result.get()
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
