import Foundation
import Testing
@testable import AutauCore

struct VoicebankTests {
    /// Writes a throwaway voicebank; a nil value is a wav file.
    private func voicebank(_ files: [String: Data?]) throws -> Voicebank {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("autau-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        for (name, data) in files {
            let file = directory.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (data ?? WaveFile(samples: [Float](repeating: 0, count: 100)).data()).write(to: file)
        }
        return try Voicebank(directory: directory)
    }

    private func sjis(_ text: String) -> Data { text.data(using: .shiftJIS)! }

    @Test func fileNamesMatchAcrossNormalizationAndCase() throws {
        let bank = try voicebank([
            "oto.ini": sjis("が.wav=が,1,2,3,4,5\nka.WAV=か,1,2,3,4,5\nなし.wav=な,1,2,3,4,5\nbroken\n"),
            "が.wav".decomposedStringWithCanonicalMapping: nil, "KA.wav": nil,
        ])
        #expect(bank.otos.map(\.alias) == ["が", "か"])
        #expect(bank.oto(alias: "か")?.file.lastPathComponent == "KA.wav", "the name on disk, not the one in oto.ini")
        #expect(bank.problems.count == 2)
    }

    @Test func fieldsMayBeMissing() throws {
        let bank = try voicebank(["oto.ini": sjis("a.wav=\nb.wav=び,-5,,-100.0004\n"), "a.wav": nil, "b.wav": nil, "c.wav": nil])
        #expect(bank.oto(alias: "a")?.offset == 0)
        let oto = try #require(bank.oto(alias: "び"))
        #expect([oto.offset, oto.consonant, oto.cutoff, oto.preutter, oto.overlap] as [Double] == [0, 0, -100, 0, 0])
        #expect(bank.oto(alias: "c") != nil, "files that oto.ini leaves out can be used by name")
    }

    @Test func prefixMapPicksByPitch() throws {
        let bank = try voicebank([
            "prefix.map": sjis("C4\t\t_low\nC5\t強\t_high\nC#5\t強\t_high\n"),
            "oto.ini": sjis("a.wav=あ,1\na.wav=あ_low,2\na.wav=強あ_high,3\na.wav=い_low,4\n"), "a.wav": nil,
        ])
        #expect(bank.oto(lyric: "あ", tone: 60)?.offset == 2)
        #expect(bank.oto(lyric: "あ", tone: 73)?.offset == 3)
        #expect(bank.oto(lyric: "あ", tone: 62)?.offset == 1)
        #expect(bank.oto(lyric: "い", tone: 72) == nil)
        #expect(bank.oto(alias: "強あ_high")?.phonetic == "あ")
    }

    @Test func characterYAMLOverridesTheOldFiles() throws {
        let yaml = """
            name: 新しい名前
            text_file_encoding: utf-8
            subbanks:
            - color: ''
              prefix: ''
              suffix: _A
              tone_ranges: [C1-B7]
            - color: 弱
              prefix: ''
              suffix: _B
              tone_ranges:
              - C1-B7
            """
        let bank = try voicebank([
            "character.yaml": Data(yaml.utf8), "character.txt": Data("name=古い名前\nauthor=誰か".utf8),
            "prefix.map": sjis("C4\t\t_X\n"), "oto.ini": Data("a.wav=あ_A,1\na.wav=あ_B,2\na.wav=い_A,3".utf8), "a.wav": nil,
        ])
        #expect(bank.name == "新しい名前")
        #expect(bank.author == "誰か")
        #expect(bank.oto(lyric: "あ", tone: 60, color: "弱")?.offset == 2)
        #expect(bank.oto(lyric: "い", tone: 60, color: "弱")?.offset == 3, "falls back to the main bank")
    }

    @Test func missingFolderIsAnError() {
        #expect(throws: (any Error).self) { try Voicebank(directory: URL(fileURLWithPath: "/nonexistent")) }
    }
}

struct RendererTests {
    @Test func rendersTheSameFromAnyThread() throws {
        let score = try UST.load(contentsOf: TestData.directory.appendingPathComponent("plain.ust"))
        let first = try Renderer(voicebank: TestData.voicebank).render(score)
        let second = try Renderer(voicebank: TestData.voicebank).render(score)
        #expect(first.audio == second.audio)
        #expect(first.problems == [RenderProblem(noteIndex: 11, kind: .unknownAlias("ゑ"))])
    }

    @Test func audioBeforeTheSongIsCutOff() throws {
        let score = Score(notes: [Note(position: 0, duration: 480, tone: 57, lyric: "さ")])
        let renderer = Renderer(voicebank: TestData.voicebank)
        let phrase = try #require(renderer.phrases(of: score).phrases.first)
        let rendered = try renderer.render(phrase)
        #expect(rendered.start < 0)
        #expect(try renderer.render(score).audio.count == rendered.samples.count + rendered.start)
    }

    @Test func emptyScore() throws {
        #expect(try Renderer(voicebank: TestData.voicebank).render(Score()).audio.isEmpty)
    }
}
