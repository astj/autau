import Foundation
import Testing
@testable import AutauCore

struct CurveTests {
    private static let notes = [Note(position: 480, duration: 960, tone: 57, lyric: "あ"), Note(position: 1440, duration: 960, tone: 59, lyric: "い")]
    private static let engines: [Renderer.Engine] = [.worldlineR, .classic(wavtool: .convergence), .classic(wavtool: .simple)]

    private func render(_ score: Score, _ engine: Renderer.Engine = .worldlineR) throws -> [Float] {
        let renderer = Renderer(voicebank: TestData.voicebank, engine: engine)
        return try renderer.render(#require(renderer.phrases(of: score).phrases.first)).samples
    }

    private func level(_ samples: [Float], _ range: Range<Double>) -> Double {
        let part = samples[Int(range.lowerBound * 44100)..<Int(range.upperBound * 44100)]
        return (part.reduce(0) { $0 + Double($1 * $1) } / Double(part.count)).squareRoot()
    }

    @Test(arguments: engines) func dynamics(_ engine: Renderer.Engine) throws {
        var score = Score(notes: Self.notes)
        let plain = try render(score, engine)
        // The first note at -20 dB, silence from the second one on.
        score[.dynamics] = DrawnCurve([.init(tick: 0, value: -200), .init(tick: 1440, value: -200), .init(tick: 1500, value: -240), .init(tick: 3000, value: -240)])
        let quiet = try render(score, engine)
        #expect(quiet.count == plain.count)
        #expect(abs(level(quiet, 0.2..<0.8) / level(plain, 0.2..<0.8) - 0.1) < 0.001)
        #expect(level(plain, 1.2..<1.8) > 0.01 && level(quiet, 1.2..<1.8) == 0)
        score[.dynamics] = DrawnCurve([.init(tick: 9000, value: -200), .init(tick: 9100, value: -200)])
        #expect(try render(score, engine) == plain, "drawn elsewhere")
    }

    @Test(arguments: engines) func curvesOfTheSound(_ engine: Renderer.Engine) throws {
        var score = Score(notes: Self.notes)
        let plain = try render(score, engine)
        for (expression, value) in [(CurveExpression.gender, 60), (.tension, 80), (.breathiness, 80), (.voicing, -100)] {
            score = Score(notes: Self.notes)
            // From the middle of the second note on.
            score[expression] = DrawnCurve([.init(tick: 1920, value: value), .init(tick: 4000, value: value)])
            let drawn = try render(score, engine)
            func difference(_ range: Range<Double>) -> Double { level(zip(drawn, plain).map { $0 - $1 }, range) / level(plain, range) }
            #expect(drawn.count == plain.count)
            // Classic levels each note by its peak.
            if engine == .worldlineR { #expect(difference(0.1..<1.3) < 0.01, "\(expression)") }
            #expect(difference(0.1..<0.9) < 0.01, "\(expression)")
            #expect(difference(1.6..<1.9) > 0.02, "\(expression) \(difference(1.6..<1.9))")
        }
    }

    /// All the way along, a curve is the same as the flag of a note.
    @Test func curvesAddToFlags() throws {
        var score = Score(notes: Self.notes, defaultExpressions: [.gender: 30, .tension: 40, .breathiness: -20, .voicing: 70])
        let flags = try render(score, .classic(wavtool: .simple))
        score.defaultExpressions = [.gender: 10]
        for (expression, value) in [(CurveExpression.gender, 20), (.tension, 40), (.breathiness, -20), (.voicing, -30)] {
            score[expression] = DrawnCurve([.init(tick: 0, value: value), .init(tick: 4000, value: value)])
        }
        let curves = try render(score, .classic(wavtool: .simple))
        #expect(flags.count == curves.count && zip(flags, curves).allSatisfy { abs($0 - $1) < 0.001 })
    }

    @Test(arguments: [Renderer.Engine.worldlineR, .worldlineR11(HarmonicSeparator(network: EvenMask(real: 0.8))), .classic(wavtool: .simple)])
    func growlIsNotForThem(_ engine: Renderer.Engine) throws {
        var score = Score(notes: Self.notes)
        let renderer = Renderer(voicebank: TestData.voicebank, engine: engine)
        let plain = try #require(renderer.phrases(of: score).phrases.first)
        score[.growl] = DrawnCurve([.init(tick: 0, value: 80), .init(tick: 4000, value: 80)])
        let growled = try #require(renderer.phrases(of: score).phrases.first)
        #expect(growled.sound == plain.sound && growled.curves == nil)
        #expect(growled.segments.map(\.classic) == plain.segments.map(\.classic))
    }

    @Test func volumeFollowsVibrato() throws {
        var score = Score(notes: [Note(position: 480, duration: 960, tone: 57, lyric: "あ", vibrato: Vibrato(length: 50, period: 200, depth: 5))])
        let plain = try render(score)
        score.notes[0].vibrato = Vibrato(length: 50, period: 200, depth: 5, volumeLink: 100)
        let linked = try render(score)
        let ratios = stride(from: 0.05, to: 0.95, by: 0.01).map { level(linked, $0..<$0 + 0.01) / level(plain, $0..<$0 + 0.01) }
        #expect(ratios.prefix(40).allSatisfy { abs($0 - 1) < 0.001 })
        #expect(ratios.min()! < 0.3 && ratios.max()! > 1.1)
    }

    /// The recording goes in as it is, whatever the pitch of the note.
    @Test(arguments: engines) func direct(_ engine: Renderer.Engine) throws {
        func audio(_ tone: Int, _ expressions: [NoteExpression: Float]) throws -> [Float] {
            var notes = Self.notes
            notes[0].tone = tone
            notes[0].expressions = expressions
            return try render(Score(notes: notes), engine)
        }
        let sung = try audio(57, [:]), low = try audio(57, [.direct: 1]), high = try audio(59, [.direct: 1])
        #expect(abs(low.count - sung.count) < 1000)
        let range = 5000..<20_000
        #expect(zip(low[range], high[range]).allSatisfy { abs($0 - $1) < 1e-4 } && level(low, 0.2..<0.4) > 0.01)
        #expect(level(zip(low, sung).map { $0 - $1 }, 0.2..<0.4) > 0.01)
        let sample = try SourceSample(contentsOf: #require(TestData.voicebank.oto(alias: "あ")).file)
        let start = low[range].indices.first!
        let part = Array(low[start..<start + 2000])
        // It is somewhere in the file, at the level that it has there.
        let best = (0..<sample.samples.count - 2000).lazy.map { at in
            (0..<20).map { abs(sample.samples[at + $0 * 100] - part[$0 * 100]) }.max()!
        }.min()!
        #expect(best < 1e-3)
        #expect(try level(audio(57, [.direct: 1, .volume: 50]), 0.2..<0.4) / level(low, 0.2..<0.4) < 0.51)
    }

    /// With little or much time for the consonant, the recording starts at the same place in all engines.
    @Test(arguments: [Float(-40), 0, 40]) func directStartsInTime(_ preutter: Float) throws {
        var score = Score(notes: [Note(position: 960, duration: 960, tone: 57, lyric: "か", expressions: [.direct: 1, .normalize: 0])])
        score.changePhoneme(0, ofNoteAt: 0) { $0.preutter = preutter }
        let phrase = try render(score), classic = try render(score, .classic(wavtool: .simple))
        let count = min(phrase.count, classic.count)
        #expect(level(phrase, 0.1..<0.3) > 0.01)
        #expect(zip(phrase[2000..<count - 4000], classic[2000..<count - 4000]).allSatisfy { abs($0 - $1) < 0.02 })
    }

    /// A fade-in that is longer than the sound, as after making the note shorter.
    @Test(arguments: engines) func directCanBeShort(_ engine: Renderer.Engine) throws {
        var score = Score(notes: [Note(position: 960, duration: 30, tone: 57, lyric: "あ", expressions: [.direct: 1]),
                                  Note(position: 990, duration: 960, tone: 57, lyric: "あ")])
        score.changePhoneme(0, ofNoteAt: 0) { $0.attackTime = 300 }
        #expect(try level(render(score, engine), 0.2..<0.6) > 0.01)
    }

    @Test func drawnSilenceIsSilent() {
        var curve = DrawnCurve()
        curve.replace(from: 0, with: [-239, -240, -240, -240, -239, -120, -121, -119], tolerance: 0.49)
        #expect(curve.values(from: 0, count: 8) == [-239, -240, -240, -240, -239, -120, -121, -119])
    }

    @Test func movedPhrasesSoundTheSame() throws {
        let renderer = Renderer(voicebank: TestData.voicebank)
        let sounds = try [0, 1920, 19200].map { ticks in
            var score = Score(notes: Self.notes)
            score.moveNotes(at: [0, 1], ticks: ticks)
            score[.dynamics] = DrawnCurve([.init(tick: ticks + 500, value: -100), .init(tick: ticks + 900, value: 50)])
            score[.gender] = DrawnCurve([.init(tick: ticks + 500, value: -100), .init(tick: ticks + 900, value: 50)])
            return try #require(renderer.phrases(of: score).phrases.first).sound
        }
        #expect(Set(sounds).count == 1)
    }
}

struct PhonemeChangeTests {
    private func phonemes(_ change: (inout Score) -> Void = { _ in }) -> [PhonemePlace] {
        var score = Score(notes: [Note(position: 480, duration: 480, tone: 57, lyric: "か"), Note(position: 960, duration: 480, tone: 57, lyric: "さ")])
        change(&score)
        return Phrase.build(score: score, voicebank: TestData.voicebanks[.cvvc]!, phonemizer: JapanesePhonemizer()).phonemes
    }

    @Test func movesAndReplaces() throws {
        let usual = phonemes()
        #expect(usual.map(\.alias) == ["か", "a s", "さ"] && usual.map(\.index) == [0, 1, 0] && usual.map(\.noteIndex) == [0, 0, 1])
        let moved = phonemes { $0.changePhoneme(1, ofNoteAt: 0) { $0.offset = -40 } }
        #expect(moved.map(\.position) == [usual[0].position, usual[1].position - 40, usual[2].position])
        #expect(moved[1].duration == usual[1].duration + 40 && moved[0].duration == usual[0].duration - 40)
        #expect(phonemes { $0.changePhoneme(0, ofNoteAt: 1) { $0.alias = "な" } }.map(\.alias) == ["か", "a s", "な"])
        // Past the sound behind it.
        let far = phonemes { $0.changePhoneme(1, ofNoteAt: 0) { $0.offset = 9999 } }
        #expect(far.map(\.position) == [480, 950, 960])
    }

    @Test func changesTheEnvelope() throws {
        let usual = phonemes()
        let changed = phonemes { $0.changePhoneme(0, ofNoteAt: 1) { ($0.preutter, $0.overlap, $0.attackTime, $0.releaseTime) = (20, 10, 5, 30) } }
        #expect(abs(changed[2].preutter - usual[2].preutter - 20) < 1e-6 && abs(changed[2].overlap - usual[2].overlap - 10) < 1e-6)
        #expect(changed[2].envelope[0].x == Float(-changed[2].preutter))
        #expect(abs(changed[2].envelope[1].x - changed[2].envelope[0].x - Float(changed[2].overlap) - 5) < 0.001)
        #expect(abs(usual[2].envelope[3].x - changed[2].envelope[3].x - 30) < 0.001)
        #expect(phonemes { $0.changePhoneme(0, ofNoteAt: 1) { $0.preutter = -9999 } }[2].preutter == 0)
    }

    @Test func goesWithTheLyric() {
        var note = Note(position: 0, duration: 480, tone: 60, lyric: "か", phonemeChanges: [.init(index: 0, alias: "が"), .init(index: 1, alias: "a g", offset: 5)])
        note.setLyric("か")
        #expect(note.phonemeChanges.count == 2)
        note.setLyric("さ")
        #expect(note.phonemeChanges == [.init(index: 1, offset: 5)])
    }
}
