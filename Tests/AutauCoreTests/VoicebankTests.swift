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

    /// Maps for voice colors as presamp has them, whose names go behind the aliases.
    @Test func listsWhatNotesCanChooseFrom() throws {
        let oto = "a.wav=あ,1\na.wav=あ2,2\na.wav=あ強_high,3\na.wav=あ3強_high,4\na.wav=い99,5\na.wav=う7,6\n"
        let bank = try voicebank(["prefix/強.map": sjis("C4\t\t\nC5\t\t_high\n"), "prefix.map": sjis("C4\t\t\n"), "oto.ini": sjis(oto), "a.wav": nil])
        #expect(bank.voiceColors == ["", "強"] && bank.hasPitches && bank.alternateCount == 3)
        #expect(bank.oto(lyric: "あ", tone: 72, color: "強")?.offset == 3)
        let plain = try voicebank(["oto.ini": sjis("a.wav=あ,1\n"), "a.wav": nil])
        #expect(plain.voiceColors == [""] && !plain.hasPitches && plain.alternateCount == 0)
    }

    /// か and さ in two colors, one of which has no consonants to put in between.
    @Test func notesChooseSounds() throws {
        let oto = ["か", "さ", "a s", "か強", "さ強", "か2", "a s2", "さ_F4"].map { "a.wav=\($0),0,10,-90,10,5\n" }.joined()
        let bank = try voicebank(["prefix/強.map": sjis("C4\t\t\n"), "prefix.map": sjis("C4\t\t\nF4\t\t_F4\n"), "oto.ini": sjis(oto), "a.wav": nil])
        func aliases(_ change: (inout Score) -> Void, _ phonemizer: any Phonemizer = JapanesePhonemizer()) -> [String] {
            var score = Score(notes: [Note(position: 480, duration: 480, tone: 60, lyric: "か"), Note(position: 960, duration: 480, tone: 60, lyric: "さ")])
            change(&score)
            let axis = TimeAxis(tempos: score.tempos)
            return Phoneme.build(score: score, layout: NoteLayout.build(score.notes, timeAxis: axis), timeAxis: axis,
                                 voicebank: bank, phonemizer: phonemizer).map(\.alias)
        }
        #expect(aliases { _ in } == ["か", "a s", "さ"])
        #expect(aliases { $0.notes[1].voiceColor = "強" } == ["か", "a s", "さ強"])
        #expect(aliases { $0.voiceColor = "強" } == ["か強", "さ強"])
        #expect(aliases { $0.voiceColor = "強"; $0.notes[0].voiceColor = "" } == ["か", "a s", "さ強"])
        #expect(aliases { $0.voiceColor = "なし" } == ["か", "a s", "さ"], "colors of another voicebank")
        #expect(aliases { $0.notes[1].expressions[.toneShift] = 5 } == ["か", "a s", "さ_F4"])
        #expect(aliases { $0.notes[0].expressions[.alternate] = 2 } == ["か2", "a s", "さ"])
        #expect(aliases { $0.defaultExpressions[.alternate] = 2 } == ["か2", "a s2", "さ"])
        #expect(aliases({ $0.voiceColor = "強"; $0.notes[1].expressions[.toneShift] = 5 }, LyricPhonemizer()) == ["か強", "さ_F4"])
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
