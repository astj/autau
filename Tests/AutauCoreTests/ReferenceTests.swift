import AutauOnnx
import AutauTestKit
import Foundation
import Testing
@testable import AutauCore

/// What tools/reference writes: every step of OpenUtau's rendering.
struct ReferenceDump: Decodable {
    struct Tempo: Decodable { var position: Int, bpm: Double }
    struct Point: Decodable { var x: Float, y: Float, shape: String }
    struct ExpressionValue: Decodable { var abbr: String, value: Float }
    struct NoteDump: Decodable {
        var position: Int, clampedDuration: Int, tone: Int, lyric: String, tuning: Int
        var overlapError: Bool, extendsIndex: Int, extendedDuration: Int, snappedFirstPitchY: Float?
        var points: [Point], vibrato: [Float], expressions: [ExpressionValue]
    }
    struct PhonemeDump: Decodable {
        var noteIndex: Int, phoneme: String, position: Int, duration: Int, positionMs: Double, durationMs: Double
        var preutter: Double, overlap: Double, tailIntrude: Double, tailOverlap: Double, error: Bool
    }
    struct OtoDump: Decodable {
        var alias: String, phonetic: String, file: String
        var offset: Double, consonant: Double, cutoff: Double, preutter: Double, overlap: Double
    }
    struct SubbankDump: Decodable { var color: String, prefix: String, suffix: String, tones: [Int] }
    struct BankDump: Decodable { var name: String, author: String? }
    struct PhoneDump: Decodable {
        var phoneme: String, envelope: [[Float]], file: String
        var offset: Double, consonant: Double, cutoff: Double, skipOver: Double, durRequired: Double
    }
    struct PhraseDump: Decodable {
        var positionMs: Double, durationMs: Double, leadingMs: Double
        /// Only with WORLDLINE-R1.1 in use here.
        var seed: String?
        var pitches: [Float], levels: [Double], phones: [PhoneDump], samples: String, offset: Int
    }
    var tempos: [Tempo], notes: [NoteDump], phonemes: [PhonemeDump], otos: [OtoDump], subbanks: [SubbankDump], bank: BankDump
    var phrases: [PhraseDump]
}

/// A folder made by tools/reference/run.sh, for comparing audio sample by sample and with more songs.
private let referenceRoot = ProcessInfo.processInfo.environment["AUTAU_REFERENCE"].map { URL(fileURLWithPath: $0) }

/// What tools/fetch-hnsep.sh made, for comparing WORLDLINE-R1.1 too. The folder of run.sh then has to have it as well.
private let hnsepRoot = ProcessInfo.processInfo.environment["AUTAU_HNSEP"].map { URL(fileURLWithPath: $0) }

/// The synthetic voicebank and its songs.
enum TestData {
    static let directory: URL = {
        if let referenceRoot {
            return referenceRoot
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("autau-tests-\(ProcessInfo.processInfo.processIdentifier)")
        for voicebank in SampleSong.Voicebank.allCases {
            try! voicebank.write(to: directory.appendingPathComponent(voicebank.rawValue))
        }
        for song in SampleSongs.all {
            try! song.data.write(to: directory.appendingPathComponent(song.name + ".ust"))
        }
        return directory
    }()
    static let voicebank = voicebanks[.standard]!
    static let voicebanks = Dictionary(uniqueKeysWithValues: SampleSong.Voicebank.allCases.map {
        ($0, try! Voicebank(directory: directory.appendingPathComponent($0.rawValue)))
    })
}

/// Compares with OpenUtau itself.
struct ReferenceTests {
    static let songs = SampleSongs.all.map(\.name) + (referenceRoot == nil ? [] : SampleSongs.random.map(\.name))

    /// With WORLDLINE-R1.1. Songs share them, since separating the voicebank takes far longer than the rest.
    private static let r11Renderers = separator.map { separator in
        Dictionary(uniqueKeysWithValues: TestData.voicebanks.map { voicebank in
            (voicebank.key, [true, false].map { isJapanese in
                Renderer(voicebank: voicebank.value, phonemizer: isJapanese ? JapanesePhonemizer() : LyricPhonemizer(), engine: .worldlineR11(separator))
            })
        })
    }

    /// OpenUtau separates whole files.
    private static let separator = hnsepRoot.map { folder in
        let library = ["libonnxruntime.so", "libonnxruntime.dylib"].map(folder.appendingPathComponent)
            .first { FileManager.default.fileExists(atPath: $0.path) }!
        return HarmonicSeparator(network: OnnxNetwork(runtime: .library(library), model: folder.appendingPathComponent("model.onnx")),
                                 longestPiece: .max)
    }

    /// With the voicebank and phonemizer the song is for.
    func renderer(for name: String, engine: Renderer.Engine = .worldlineR) -> Renderer {
        let song = (SampleSongs.all + SampleSongs.random).first { $0.name == name }!
        return Renderer(voicebank: TestData.voicebanks[song.voicebank]!,
                        phonemizer: song.isJapanese ? JapanesePhonemizer() : LyricPhonemizer(), engine: engine)
    }

    private func r11Renderer(for name: String) -> Renderer {
        let song = (SampleSongs.all + SampleSongs.random).first { $0.name == name }!
        return Self.r11Renderers![song.voicebank]![song.isJapanese ? 0 : 1]
    }

    func load(_ song: String, from folder: String = "ref") throws -> (Score, ReferenceDump) {
        let dump = try referenceRoot?.appendingPathComponent("\(folder)/\(song)/dump.json")
            ?? #require(Bundle.module.url(forResource: song, withExtension: "json", subdirectory: "Reference"))
        return (try UST.load(contentsOf: TestData.directory.appendingPathComponent(song + ".ust")),
                try JSONDecoder().decode(ReferenceDump.self, from: Data(contentsOf: dump)))
    }

    @Test func voicebankMatches() throws {
        let (_, dump) = try load("plain")
        let voicebank = TestData.voicebank
        #expect(voicebank.name == dump.bank.name)
        #expect(voicebank.author == dump.bank.author)
        #expect(voicebank.otos.count == dump.otos.count)
        let expected = Dictionary(grouping: dump.otos, by: \.alias)
        for oto in voicebank.otos {
            let other = try #require(expected[oto.alias]?.first)
            #expect(oto.phonetic == other.phonetic)
            #expect(oto.file.path.hasSuffix("/" + other.file))
            #expect(equal([oto.offset, oto.consonant, oto.cutoff, oto.preutter, oto.overlap],
                          [other.offset, other.consonant, other.cutoff, other.preutter, other.overlap]))
        }
        #expect(voicebank.subbanks == dump.subbanks.map { Subbank(color: $0.color, prefix: $0.prefix, suffix: $0.suffix, tones: Set($0.tones)) })
    }

    @Test(arguments: songs) func scoreMatches(_ song: String) throws {
        let (score, dump) = try load(song)
        #expect(score.tempos.map(\.position) == dump.tempos.map(\.position))
        #expect(score.tempos.map(\.bpm) == dump.tempos.map(\.bpm))
        let layout = NoteLayout.build(score.notes, timeAxis: TimeAxis(tempos: score.tempos))
        #expect(layout.count == dump.notes.count)
        let shapes: [String: PitchPoint.Shape] = ["io": .sineInOut, "l": .linear, "i": .sineIn, "o": .sineOut]
        let expressions: [String: NoteExpression] = ["vel": .velocity, "vol": .volume, "mod": .modulation, "gen": .gender, "bre": .breath,
                                                 "lpf": .lowpass, "norm": .normalize]
        for (item, other) in zip(layout, dump.notes) {
            #expect(equal([item.position, item.duration, item.note.tone, item.note.tuning, item.extends ?? -1, item.extendedDuration],
                          [other.position, other.clampedDuration, other.tone, other.tuning, other.extendsIndex, other.extendedDuration]))
            #expect(item.note.lyric == other.lyric)
            #expect(item.overlapsPrevious == other.overlapError)
            var points = other.points.map { PitchPoint(x: $0.x, y: $0.y, shape: shapes[$0.shape]!) }
            points[0].y = other.snappedFirstPitchY ?? points[0].y
            #expect(item.pitchPoints == points)
            let vibrato = item.note.vibrato
            #expect([vibrato.length, vibrato.period, vibrato.depth, vibrato.fadeIn, vibrato.fadeOut, vibrato.shift, vibrato.drift] == other.vibrato)
            // The usual breath is another one there, so ours can be left out where theirs is not.
            let expected = Dictionary(uniqueKeysWithValues: other.expressions.map { (expressions[$0.abbr]!, $0.value) })
            #expect(item.note.expressions == expected.filter { $0.key != .breath || $0.value != NoteExpression.breath.defaultValue })
        }
    }

    @Test(arguments: songs) func phonemesMatch(_ song: String) throws {
        let (score, dump) = try load(song)
        let axis = TimeAxis(tempos: score.tempos)
        let phonemes = Phoneme.build(score: score, layout: NoteLayout.build(score.notes, timeAxis: axis), timeAxis: axis,
                                     voicebank: renderer(for: song).voicebank, phonemizer: renderer(for: song).phonemizer)
        #expect(phonemes.map(\.alias) == dump.phonemes.map(\.phoneme))
        for (phoneme, other) in zip(phonemes, dump.phonemes) {
            #expect(phoneme.alias == other.phoneme)
            #expect(equal([phoneme.noteIndex, phoneme.position, phoneme.duration, phoneme.problem == nil ? 0 : 1],
                          [other.noteIndex, other.position, other.duration, other.error ? 1 : 0]))
            let values = [phoneme.positionMs, phoneme.durationMs, phoneme.preutter, phoneme.overlap, phoneme.tailIntrude, phoneme.tailOverlap]
            let others = [other.positionMs, other.durationMs, other.preutter, other.overlap, other.tailIntrude, other.tailOverlap]
            #expect(worst(values, others) < 1e-6, "\(phoneme.alias): \(values) \(others)")
        }
    }

    @Test(arguments: songs) func phrasesMatch(_ song: String) throws {
        let (score, dump) = try load(song)
        let phrases = renderer(for: song).phrases(of: score).phrases
        #expect(phrases.count == dump.phrases.count)
        for (phrase, other) in zip(phrases, dump.phrases) {
            #expect(abs(phrase.startMs - (other.positionMs - other.leadingMs)) < 1e-6)
            #expect(abs(phrase.lengthMs - (other.durationMs + other.leadingMs)) < 1e-6)
            #expect(phrase.segments.map(\.alias) == other.phones.map(\.phoneme))
            for (segment, phone) in zip(phrase.segments, other.phones) {
                #expect(segment.file.path.hasSuffix("/" + phone.file))
                let values = [segment.offset, segment.consonant, segment.cutoff, segment.skip, segment.stretchedLength, segment.length]
                let others = [phone.offset, phone.consonant, phone.cutoff, phone.skipOver, phone.durRequired,
                              Double(phone.envelope[4][0] - phone.envelope[0][0])]
                #expect(worst(values, others) < 1e-6, "\(segment.alias): \(values) \(others)")
            }
            // Pitches are on 5-tick steps there and on frames here; both only differ in rounding.
            let range = (other.pitches.min()!, other.pitches.max()!)
            for f0 in phrase.f0 {
                let cents = Float(6900 + 1200 * log2(f0 / 440))
                #expect(cents >= range.0 - 0.01 && cents <= range.1 + 0.01)
            }
        }
    }

    @Test(arguments: songs) func audioMatches(_ song: String) throws {
        try compareAudio(song, renderer: renderer(for: song), folder: "ref")
    }

    @Test(.enabled(if: referenceRoot != nil && hnsepRoot != nil), arguments: songs) func audioMatchesWithR11(_ song: String) throws {
        try compareAudio(song, renderer: r11Renderer(for: song), folder: "ref11")
    }

    private func compareAudio(_ song: String, renderer: Renderer, folder: String) throws {
        var (score, dump) = try load(song, from: folder)
        // OpenUtau's WORLDLINE-R leaves these out.
        for expression in [NoteExpression.gender, .breath, .modulation] {
            score.defaultExpressions[expression] = nil
            for i in score.notes.indices { score.notes[i].expressions[expression] = nil }
        }
        for (phrase, other) in zip(renderer.phrases(of: score).phrases, dump.phrases) {
            let rendered = try renderer.render(phrase, seed: other.seed.flatMap { UInt64($0) } ?? 0)
            #expect(rendered.start == other.offset)
            try compare(rendered.samples, levels: other.levels, path: "\(folder)/\(song)/\(other.samples)")
        }
    }

    @Test(arguments: songs, [Renderer.Wavtool.simple, .convergence, .coalesce])
    func classicMatches(_ song: String, _ wavtool: Renderer.Wavtool) throws {
        let method = switch wavtool {
        case .simple: "classic"
        case .convergence: "convergence"
        case .coalesce: "coalesce"
        }
        let (score, dump) = try load(song)
        let renderer = renderer(for: song, engine: .classic(wavtool: wavtool))
        let phrases = renderer.phrases(of: score).phrases
        try #require(phrases.count == dump.phrases.count)
        var levels: [[Double]]?
        if referenceRoot == nil {
            let url = try #require(Bundle.module.url(forResource: "classic", withExtension: "json", subdirectory: "Reference"))
            let bundled = try JSONDecoder().decode([String: [String: [[Double]]]].self, from: Data(contentsOf: url))
            levels = bundled[method]?[song]
            try #require(levels?.count == phrases.count)
        }
        for (i, phrase) in phrases.enumerated() {
            let rendered = try renderer.render(phrase)
            #expect(rendered.start == dump.phrases[i].offset)
            let file = method + String(format: "%03d.f32", i)
            try compare(rendered.samples, levels: levels?[i], path: "ref/\(song)/\(file)")
        }
    }

    private func compare(_ samples: [Float], levels: [Double]?, path: String) throws {
        if let levels {
            let actual = stride(from: 0, to: samples.count, by: 441).map { start in
                let chunk = samples[start..<min(start + 441, samples.count)]
                return (chunk.reduce(0) { $0 + Double($1) * Double($1) } / Double(chunk.count)).squareRoot()
            }
            #expect(actual.count == levels.count)
            #expect(worst(actual, levels) < 1e-3)
        }
        guard let referenceRoot else { return }
        let file = referenceRoot.appendingPathComponent(path)
        let expected = try Data(contentsOf: file).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        #expect(samples.count == expected.count)
        // In steps of 16 bits. Unvoiced sounds move by up to 5 when the input changes by no more than rounding.
        #expect(zip(samples, expected).allSatisfy { abs($0 - $1) < 8.0 / 32768 }, "\(path)")
    }

    @Test func switchingRendererReplacesCachedAudio() throws {
        let (score, _) = try load("expressive")
        let session = RenderSession(renderer: renderer(for: "expressive"))
        session.setScore(score)
        try #require(session.waitUntilFinished(timeout: 60))
        let original = session.mixdown().audio.samples
        let classic = renderer(for: "expressive", engine: .classic)
        session.setRenderer(classic)
        try #require(session.waitUntilFinished(timeout: 60))
        let mix = session.mixdown()
        #expect(mix.errors.isEmpty)
        #expect(!equal(original, mix.audio.samples))
        let expected = try classic.render(score).audio
        #expect(equal(mix.audio.samples, expected))
    }

    private func equal<T: Equatable>(_ a: [T], _ b: [T]) -> Bool { a == b }
    private func worst(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { abs($0 - $1) }.max() ?? .infinity }
}
