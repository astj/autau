import AutauOnnx
import AutauTestKit
import Foundation
import Testing
@testable import AutauCore
@testable import AutauHifi

private func folder(_ variable: String) -> URL? {
    ProcessInfo.processInfo.environment[variable].map { URL(fileURLWithPath: $0) }
}

/// Made by tools/reference/run.sh.
private let reference = folder("AUTAU_REFERENCE")
/// Made by tools/fetch-hifisampler.sh.
private let networks = folder("AUTAU_HIFISAMPLER")

/// Compares the notes with those of OpenUtau, without the noise that differs each time.
@Suite(.enabled(if: reference != nil && networks != nil), .serialized)
struct ReferenceTests {
    private static let library = networks!.appendingPathComponent(
        FileManager.default.fileExists(atPath: networks!.appendingPathComponent("libonnxruntime.so").path) ? "libonnxruntime.so" : "libonnxruntime.dylib")
    private static let resampler = Hifisampler(
        vocoder: OnnxVocoder(runtime: .library(library), model: networks!.appendingPathComponent("vocoder.onnx")),
        // OpenUtau separates whole files.
        separator: HarmonicSeparator(network: OnnxNetwork(runtime: .library(library), model: networks!.appendingPathComponent("model.onnx")),
                                     longestPiece: .max),
        addsNoise: false)

    /// What tools/reference/Program.cs sets on the notes in turn.
    private static let voices: [[NoteExpression: Float]] = [
        [.gender: 0, .tension: 0, .breathiness: 0, .voicing: 100], [.gender: 30, .tension: 0, .breathiness: 0, .voicing: 100],
        [.gender: 0, .tension: 0, .breathiness: 50, .voicing: 60], [.gender: 0, .tension: 60, .breathiness: 0, .voicing: 100],
        [.gender: -20, .tension: -40, .breathiness: -50, .voicing: 90],
    ]

    @Test(arguments: SampleSongs.all + SampleSongs.random) func matches(_ song: SampleSong) throws {
        let folder = reference!.appendingPathComponent("refhifi/\(song.name)")
        let counts = try JSONDecoder().decode([[Int]].self, from: Data(contentsOf: folder.appendingPathComponent("counts.json")))
        let expected = try Data(contentsOf: folder.appendingPathComponent("resampled.f32")).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        var score = try UST.parse(song.data)
        for i in score.notes.indices { score.notes[i].expressions.merge(Self.voices[i % Self.voices.count]) { $1 } }
        let renderer = Renderer(voicebank: try Voicebank(directory: reference!.appendingPathComponent(song.voicebank.rawValue)),
                                phonemizer: song.isJapanese ? JapanesePhonemizer() : LyricPhonemizer(), engine: .classic(resampler: Self.resampler))
        let phrases = renderer.phrases(of: score).phrases
        try #require(phrases.map(\.segments.count) == counts.map(\.count))
        var start = 0
        for (segment, count) in zip(phrases.flatMap(\.segments), counts.joined()) {
            let item = try Self.item(for: segment)
            let samples = try Self.resampler.resample(item)
            try #require(samples.count == count, "\(segment.alias)")
            let error = zip(samples, expected[start..<start + count]).lazy.map { abs($0 - $1) }.max() ?? 0
            // In steps of 16 bits. The last digits of the input already move some notes by this much.
            withKnownIssue("Harmonic peaks and long notes are handled in another way here", isIntermittent: true) {
                #expect(error < 16.0 / 32768, "\(segment.alias), \(error * 32768)")
            } when: {
                item.tension != 0 || count > Vocoder.longestPiece * Hifisampler.hopSize
            }
            start += count
        }
        #expect(start == expected.count)
    }

    /// Songs share them, since separating the samples takes longer than the rest.
    private static let sources = LimitedCache<URL, (source: SourceSample, harmonic: [Float])>(limit: .max)

    private static func item(for segment: Phrase.Segment) throws -> ResamplerItem {
        let (source, harmonic) = try sources.value(for: segment.file, bytes: { _ in 0 }) {
            let source = try SourceSample(contentsOf: segment.file)
            return (source, try resampler.separator!.harmonic(of: source.samples))
        }
        return segment.classic!.item(for: segment, source: source, f0: { SourceSample.f0(of: source.samples, in: segment.file, hopSize: $0) },
                                     harmonic: { _ in harmonic })!
    }
}
