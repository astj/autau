import AutauTestKit
import Foundation
import Testing
@testable import AutauCore

struct PresampTests {
    @Test func defaults() {
        let presamp = Presamp.standard
        #expect(presamp.replacing("kya") == "きゃ")
        #expect(presamp.replacing("か") == "か")
        #expect(presamp.sound(of: "きゃ") == .init(consonant: "ky", vowel: "a"))
        #expect(presamp.sound(of: "あ") == .init(consonant: nil, vowel: "a"))
        #expect(presamp.sound(of: "k") == .init(consonant: "k", vowel: nil, isPriority: true))
        #expect(presamp.sound(of: "しぁ")?.vowel == "a")
        #expect(presamp.sound(of: "息") == nil)
        #expect(presamp.sound(of: "") == nil)
    }

    @Test(arguments: [("か", "か"), ("a か", "か"), ("か2", "か"), ("きゃ強", "きゃ"), ("か_F4", "か"), ("あ・", "あ"), ("・", "・"), ("a ", ""), ("", "")])
    func bareLyric(_ lyric: String, _ bare: String) {
        #expect(Presamp.standard.bareLyric(lyric) == bare)
    }

    @Test func fileOverridesOnlyWhatItMentions() {
        let presamp = Presamp("[CONSONANT]\r\nkk=か,き=1\r\n[ALIAS]\r\nVCPAD=~\r\nvcvpad=\r\n[PRIORITY]\r\n[REPLACE]\r\nx=か\r\n[MUSTVC]\r\n1\r\n;[MUSTVC]\r\n")
        #expect(presamp.sound(of: "か") == .init(consonant: "kk", vowel: "a"))
        #expect(presamp.sound(of: "さ") == .init(consonant: nil, vowel: "a"))
        #expect(presamp.vcPad == "~")
        #expect(presamp.vcvPad == " ")
        #expect(presamp.priorities.isEmpty)
        #expect(presamp.replacing("x") == "か")
        #expect(presamp.replacing("ka") == "ka")
        #expect(presamp.needsVC)
        #expect(presamp.consonantFlags == "p0")
    }

    @Test func nonsenseDoesNotCrash() {
        let presamp = Presamp("a=b\n[VOWEL]\n=\n==\n=,=,\na\n[CONSONANT]\n=,\n[REPLACE]\nx\n[]\n[")
        #expect(presamp.sound(of: "か") == nil)
    }
}

struct JapanesePhonemizerTests {
    /// Aliases for quarter notes at A3, given as lyrics; nil is a rest.
    private func aliases(_ lyrics: [String?], _ voicebank: SampleSong.Voicebank, tone: Int = 57) -> [String] {
        let notes = lyrics.enumerated().compactMap { i, lyric in
            lyric.map { Note(position: 480 * (i + 1), duration: 480, tone: tone, lyric: $0) }
        }
        let score = Score(notes: notes)
        let axis = TimeAxis(tempos: score.tempos)
        return Phoneme.build(score: score, layout: NoteLayout.build(notes, timeAxis: axis), timeAxis: axis,
                             voicebank: TestData.voicebanks[voicebank]!, phonemizer: JapanesePhonemizer()).map(\.alias)
    }

    @Test func joinsKana() {
        #expect(aliases(["か", "さ", "+", "い", nil, "ta"], .standard) == ["- か", "a さ", "a い", "- た"])
    }

    @Test func leadsIntoConsonants() {
        #expect(aliases(["か", "さ", "い", nil, "し", "ま"], .cvvc) == ["か", "a s", "さ", "a い", "- sh", "し", "i m", "ま"])
    }

    @Test func aliasesStayAsTheyAre() {
        #expect(aliases(["- か", "a さ", "a い"], .standard) == ["- か", "a さ", "a い"])
        #expect(aliases(["か", "a s", "さ"], .cvvc) == ["か", "a s", "さ"])
        #expect(aliases(["か", "さ [さ]"], .standard) == ["- か", "さ"])
    }

    @Test func doubleConsonantIsHeld() {
        #expect(aliases(["あ", "っ", "た"], .cvvc) == ["- あ", "a t", "た"])
    }

    @Test func separatorComesFromTheVoicebank() {
        #expect(aliases(["か", "さ"], .presamp) == ["か", "a~s", "さ"])
    }

    @Test func pitchPicksTheSubbank() {
        #expect(aliases(["い"], .standard, tone: 65) == ["い_F4"])
        #expect(aliases(["い"], .standard) == ["い"])
    }

    /// The consonants around a note are as loud as the note, but keep their own speed.
    @Test func consonantsFollowTheNote() throws {
        let notes = [Note(position: 480, duration: 480, tone: 57, lyric: "さ", expressions: [.volume: 50, .velocity: 150]),
                     Note(position: 960, duration: 480, tone: 57, lyric: "な")]
        let phrase = try #require(Renderer(voicebank: TestData.voicebanks[.cvvc]!, phonemizer: JapanesePhonemizer())
            .phrases(of: Score(notes: notes)).phrases.first)
        #expect(phrase.segments.map(\.alias) == ["- s", "さ", "a n", "な"])
        #expect(phrase.segments.map(\.volume) == [50, 50, 50, 100])
        #expect(phrase.segments.map(\.velocity) == [100, 150, 100, 100])
        #expect(phrase.segments.map(\.normalize) == [0, 86, 86, 86])
    }
}
