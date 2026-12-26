import Foundation
import Testing
@testable import AutauCore

struct ClassicTests {
    @Test func flagsFromUST() throws {
        let score = try UST.parse("""
            [#SETTING]
            Flags=Mt-25Mb10Mv90B12
            [#0000]
            Length=480
            Lyric=あ
            NoteNum=60
            Flags=Mt200Mb-120Mv-5
            [#0001]
            Length=480
            Lyric=い
            NoteNum=62
            Flags=Mt0Mb0Mv100
            [#TRACKEND]
            """)
        #expect(score.defaultExpressions == [.tension: -25, .breathiness: 10, .voicing: 90, .breath: 12])
        try #require(score.notes.count == 2)
        #expect(score.notes[0].expressions == [.tension: 100, .breathiness: -100, .voicing: 0])
        #expect(score.notes[1].expressions == [.tension: 0, .breathiness: 0, .voicing: 100])
        let data = try JSONEncoder().encode(score)
        #expect(try JSONDecoder().decode(Score.self, from: data) == score)
    }

    @Test func resamplingAfterEdits() throws {
        let renderer = Renderer(voicebank: TestData.voicebank, engine: .classic(wavtool: .convergence))
        let original = Score(notes: [
            Note(position: 0, duration: 480, tone: 60, lyric: "あ"),
            Note(position: 480, duration: 480, tone: 62, lyric: "い"),
        ])
        func keys(_ score: Score) throws -> [ClassicItem.ResampleKey] {
            let phrase = try #require(renderer.phrases(of: score).phrases.first)
            try #require(phrase.segments.count == 2)
            return try phrase.segments.map { segment in
                try #require(segment.classic).resampleKey(for: segment)
            }
        }
        let initial = try keys(original)
        let audio = try renderer.render(original).audio
        var edited = original
        edited.notes[0].expressions = [.voicing: .nan]
        #expect(try keys(edited) == initial)
        edited.notes[0].expressions = [.decay: 20]
        #expect(try keys(edited) == initial)
        let reshaped = try renderer.render(edited).audio
        #expect(reshaped != audio)
        for (flag, value): (NoteExpression, Float) in [(.tension, 70), (.breathiness, 40), (.voicing, 30)] {
            edited.notes[0].expressions = [flag: value]
            let changed = try keys(edited)
            #expect(changed[0] != initial[0])
            #expect(changed[1] == initial[1])
            let samples = try renderer.render(edited).audio
            #expect(samples != audio)
            #expect(samples.allSatisfy { $0.isFinite })
            let fresh = Renderer(voicebank: TestData.voicebank, engine: renderer.engine)
            #expect(try fresh.render(edited).audio == samples)
        }
        #expect(try renderer.render(original).audio == audio)
    }

    @Test func enginesAreTheSameWithTheSameParts() {
        final class Silence: Resampler {
            func resample(_ item: ResamplerItem) -> [Float] { [] }
        }
        let resampler = Silence()
        let engines: [Renderer.Engine] = [
            .worldlineR, .classic, .classic(wavtool: .coalesce), .classic(resampler: resampler), .classic(resampler: Silence()),
            .classic(resampler: resampler, wavtool: .coalesce),
        ]
        for i in engines.indices {
            for j in engines.indices { #expect((engines[i] == engines[j]) == (i == j)) }
        }
    }

    @Test func singsWhatIsDrawnOnThePitch() throws {
        let renderer = Renderer(voicebank: TestData.voicebank, engine: .classic(wavtool: .convergence))
        var score = Score(notes: [Note(position: 0, duration: 480, tone: 60, lyric: "あ"), Note(position: 480, duration: 480, tone: 62, lyric: "い")])
        func keys() throws -> [ClassicItem.ResampleKey] {
            let phrase = try #require(renderer.phrases(of: score).phrases.first)
            return try phrase.segments.map { try #require($0.classic).resampleKey(for: $0) }
        }
        let plain = try keys(), audio = try renderer.render(score).audio
        score.pitchDeviation = PitchDeviation([.init(tick: 100, cents: 0), .init(tick: 200, cents: 80), .init(tick: 300, cents: 0)])
        let drawn = try keys()
        // Only the note that it was drawn on is made again.
        #expect(drawn.count == 2 && drawn[0] != plain[0] && drawn[1] == plain[1])
        #expect(try renderer.render(score).audio != audio)
    }

    @Test func cacheEvictsByBytesAndRetriesFailures() throws {
        let cache = LimitedCache<Int, String>(limit: 3)
        func value(for key: Int, make: () throws -> String) rethrows -> String {
            try cache.value(for: key, bytes: \.utf8.count, make: make)
        }
        _ = value(for: 1) { "a" }
        _ = value(for: 2) { "bb" }
        #expect(value(for: 1) { "miss" } == "a")
        _ = value(for: 3) { "c" }
        #expect(value(for: 2) { "new" } == "new")
        _ = value(for: 4) { "oversize" }
        #expect(value(for: 2) { "miss" } == "new")
        enum Failure: Error { case failed }
        #expect(throws: Failure.self) { try value(for: 4) { throw Failure.failed } }
        #expect(value(for: 4) { "ok" } == "ok")
    }
}
