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
    private let sources = SourceCache()
    private let analyses = AnalysisCache(limit: 128 << 20)

    public init(voicebank: Voicebank, phonemizer: any Phonemizer = LyricPhonemizer()) {
        self.voicebank = voicebank
        self.phonemizer = phonemizer
    }

    public func phrases(of score: Score) -> (phrases: [Phrase], problems: [RenderProblem]) {
        Phrase.build(score: score, voicebank: voicebank, phonemizer: phonemizer)
    }

    /// Fails when a sample cannot be read or its oto entry leaves nothing of it.
    public func render(_ phrase: Phrase) throws -> RenderedPhrase {
        let segments = try phrase.segments.map { segment in
            do {
                return try AnalyzedSegment(segment, source: sources.sample(at: segment.file), cache: analyses)
            } catch {
                throw RenderError(alias: segment.alias, file: segment.file, underlying: error)
            }
        }
        let (features, voice) = Worldline.blend(segments, f0: phrase.f0)
        let samples = Worldline.synthesize(features, voice: voice)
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
