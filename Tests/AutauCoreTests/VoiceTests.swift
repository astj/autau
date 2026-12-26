import AutauTestKit
import Foundation
import Testing
@testable import AutauCore

/// What the voice parameters do to the sound.
struct VoiceTests {
    private let renderer = Renderer(voicebank: TestData.voicebank)

    private func render(_ expressions: [NoteExpression: Float] = [:]) throws -> [Float] {
        try renderer.render(Score(notes: [Note(position: 0, duration: 960, tone: 57, lyric: "あ", expressions: expressions)])).audio
    }

    /// How much of the power is above `frequency`, in the middle of the note.
    private func brightness(_ samples: [Float], above frequency: Double) -> Double {
        let size = 4096
        let middle = samples[(samples.count / 2)...].prefix(size).enumerated().map { i, sample in
            Double(sample) * (0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(size)))
        }
        var low = 0.0, high = 0.0
        for bin in stride(from: 1, to: size / 4, by: 1) {
            var re = 0.0, im = 0.0
            for (i, sample) in middle.enumerated() {
                let angle = 2 * .pi * Double(bin * i % size) / Double(size)
                re += sample * cos(angle)
                im += sample * sin(angle)
            }
            if Double(bin) * 44100 / Double(size) < frequency { low += re * re + im * im } else { high += re * re + im * im }
        }
        return high / (low + high)
    }

    @Test func usualValuesChangeNothing() throws {
        #expect(try render([.gender: 0, .breath: 50, .modulation: 0]) == render())
    }

    @Test func genderMovesTheFormants() throws {
        let usual = try brightness(render(), above: 1000)
        #expect(try brightness(render([.gender: 60]), above: 1000) < usual)
        #expect(try brightness(render([.gender: -60]), above: 1000) > usual)
    }

    @Test func breathIsTheNoise() throws {
        let usual = try render()
        func change(_ breath: Float) throws -> Double {
            try zip(render([.breath: breath]), usual).reduce(0) { $0 + pow(Double($1.0 - $1.1), 2) }
        }
        #expect(try change(0) > 0)
        // Three times the noise is twice as far from the usual as none.
        #expect(try abs(change(100) / change(0) - 4) < 0.1)
    }

    @Test func modulationKeepsThePitchOfTheSample() throws {
        let file = try #require(TestData.voicebank.otos.first { $0.alias == "あ" }?.file)
        let source = try SourceSample(contentsOf: file)
        #expect(source.averageF0 > 100)
        // Segments of a sample whose pitch goes up by a tenth.
        var wavy = source
        for i in wavy.f0.indices where wavy.f0[i] > 0 { wavy.f0[i] = source.averageF0 * (i % 2 == 0 ? 1.1 : 1) }
        wavy.f0[wavy.f0.count / 2] = source.averageF0 * 3
        for amount in [0, 50, 100] {
            let score = Score(notes: [Note(position: 0, duration: 960, tone: 57, lyric: "あ", expressions: [.modulation: Float(amount)])])
            let phrase = try #require(renderer.phrases(of: score).phrases.first)
            let synthesizer = try PhraseSynthesizer(.r)
            try synthesizer.add(phrase.segments[0], source: wavy, cache: AnalysisCache(limit: 1 << 24))
            // What the pitch of each voiced frame gets multiplied by.
            try synthesizer.setPitch([100])
            let highest = try #require(synthesizer.f0.max()) / 100
            #expect(abs(highest - pow(1.1, Double(amount) / 100)) < 1e-9)
        }
    }

    @Test func extremesAreSafe() throws {
        for expressions: [NoteExpression: Float] in [[.gender: -100, .breath: 0, .modulation: 100], [.gender: 100, .breath: 100, .modulation: 100]] {
            let audio = try render(expressions)
            #expect(audio.allSatisfy { $0.isFinite && abs($0) < 2 } && audio.contains { abs($0) > 0.05 })
        }
    }

    @Test func eachIsAnotherPhrase() {
        func phrases(_ expressions: [NoteExpression: Float]) -> [Phrase] {
            renderer.phrases(of: Score(notes: [Note(position: 0, duration: 960, tone: 57, lyric: "あ", expressions: expressions)])).phrases
        }
        for expression in [NoteExpression.gender, .breath, .modulation] {
            #expect(phrases([expression: 30]) != phrases([:]))
        }
    }
}
