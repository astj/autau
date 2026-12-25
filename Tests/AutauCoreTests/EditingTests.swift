import Foundation
import Testing
@testable import AutauCore

struct ScoreEditingTests {
    private func score(_ notes: [(position: Int, tone: Int, lyric: String)]) -> Score {
        Score(notes: notes.map { Note(position: $0.position, duration: 100, tone: $0.tone, lyric: $0.lyric) })
    }

    private let three = [(0, 60, "あ"), (100, 62, "い"), (200, 64, "う")]

    @Test func insertingKeepsTheOrder() {
        var score = score(three)
        #expect(score.insert(Note(position: 150, duration: 10, tone: 60, lyric: "え")) == 2)
        #expect(score.insert(Note(position: 100, duration: 10, tone: 60, lyric: "お")) == 2)
        #expect(score.insert(Note(position: 0, duration: 10, tone: 60, lyric: "か")) == 1)
        #expect(score.insert(Note(position: 900, duration: 10, tone: 60, lyric: "き")) == 6)
        #expect(score.notes.map(\.lyric) == ["あ", "か", "い", "お", "え", "う", "き"])
    }

    @Test func removing() {
        var score = score(three)
        score.removeNotes(at: [0, 2, 7])
        #expect(score.notes.map(\.lyric) == ["い"])
    }

    @Test func movingFollowsTheNotes() {
        var score = score(three)
        #expect(score.moveNotes(at: [0], ticks: 150, tones: 1) == [1])
        #expect(score.notes.map(\.lyric) == ["い", "あ", "う"])
        #expect(score.notes[1].position == 150 && score.notes[1].tone == 61)
        // Together, so what is between them stays the same.
        #expect(score.moveNotes(at: [1, 2], ticks: -1000, tones: 1000) == [0, 1])
        #expect(score.notes.map(\.position) == [0, 50, 100])
        #expect(score.notes.map(\.lyric) == ["あ", "う", "い"])
        #expect(score.notes.first { $0.lyric == "う" }?.tone == 127)
        #expect(score.notes.first { $0.lyric == "あ" }?.tone == 124)
        #expect(score.moveNotes(at: [], ticks: 10).isEmpty)
        #expect(score.moveNotes(at: [9], ticks: 10).isEmpty)
    }

    @Test func movingBackIntoRangeIsPossible() {
        var score = score([(-50, 130, "あ")])
        score.moveNotes(at: [0], ticks: -10, tones: 1)
        #expect(score.notes[0].position == -50 && score.notes[0].tone == 130)
        score.moveNotes(at: [0], ticks: 60, tones: -5)
        #expect(score.notes[0].position == 10 && score.notes[0].tone == 125)
    }

    @Test func durations() {
        var score = score(three)
        score.setDuration(240, ofNoteAt: 1)
        score.setDuration(-5, ofNoteAt: 2)
        #expect(score.notes.map(\.duration) == [100, 240, 10])
    }

    @Test func tempos() {
        var score = Score()
        score.setTempo(90, at: 960)
        score.setTempo(100, at: 480)
        score.setTempo(1e9, at: 960)
        score.setTempo(.nan, at: 0)
        #expect(score.tempos == [.init(position: 0, bpm: 120), .init(position: 480, bpm: 100), .init(position: 960, bpm: 1000)])
        score.removeTempo(at: 480)
        score.removeTempo(at: 0)
        #expect(score.tempos.map(\.position) == [0, 960])
        score.setTempo(140, at: 0)
        #expect(score.tempos[0].bpm == 140)
    }

    @Test func syllables() {
        #expect(Score.syllables(of: "きゃべつっティーか\u{3099}") == ["きゃ", "べ", "つ", "っ", "ティ", "+", "が"])
        #expect(Score.syllables(of: "かえるの、うた！ 「きゃ」・\nよ～") == ["か", "え", "る", "の", "う", "た", "きゃ", "・", "よ", "+"])
        #expect(Score.syllables(of: " ka e+ ー らlaら") == ["ka", "e+", "+", "ら", "la", "ら"])
        #expect(Score.syllables(of: "ゃあ") == ["ゃ", "あ"])
        #expect(Score.syllables(of: "らゔぃう\u{3099}") == ["ら", "ヴぃ", "ヴ"])
        #expect(Score.syllables(of: " \n。") == [])
    }

    @Test func lyricsCanBeCorrected() {
        var score = score(three)
        #expect(score.setLyrics("ーかーえる") == 3)
        #expect(score.notes.map(\.lyric) == ["+", "か", "+"])
        #expect(score.setLyrics("かえる") == 3)
        #expect(score.notes.map(\.lyric) == ["か", "え", "る"])
        #expect(score.setLyrics("まみむ", from: 2) == 1)
        #expect(score.notes.map(\.lyric) == ["か", "え", "ま"])
        #expect(score.setLyrics("ん", from: 3) == 0)
        #expect(score.setLyrics("ん", from: 4) == 0)
        #expect(score.setLyrics("") == 0)
    }
}

struct MIDITests {
    private static func chunk(_ id: String, _ body: [UInt8]) -> [UInt8] {
        Array(id.utf8) + withUnsafeBytes(of: UInt32(body.count).bigEndian, Array.init) + body
    }

    /// 960 ticks per quarter note: a track of tempos, and one of notes with lyrics.
    static let song: Data = {
        let conductor: [UInt8] = [0, 0xFF, 0x51, 3, 0x07, 0xA1, 0x20, 0x87, 0x40, 0xFF, 0x51, 3, 0x0F, 0x42, 0x40, 0, 0xFF, 0x2F, 0]
        let melody: [UInt8] = [0, 0xFF, 0x03, 6] + Array("主旋".utf8) + [0, 0xC0, 5]
            + [0, 0xFF, 0x05, 3] + Array("か".utf8) + [0, 0x90, 60, 100, 0x87, 0x40, 60, 0]           // a quarter, running status
            + [0, 0xFF, 0x05, 2, 0x82, 0xA6, 0, 62, 100, 0x83, 0x60, 0xFF, 0x05, 1, 0x2D, 0, 64, 100] // "え" in Shift-JIS, then "-"
            + [0x83, 0x60, 0x80, 62, 0, 0, 64, 0]                                                     // which overlaps it
            + [0, 0x90, 55, 100, 4, 67, 100, 0x87, 0x40, 55, 0, 0, 67, 0, 0, 0xFF, 0x2F, 0]          // a chord
        return Data(chunk("MThd", [0, 1, 0, 3, 0x03, 0xC0]) + chunk("MTrk", conductor) + chunk("junk", [1, 2, 3]) + chunk("MTrk", melody))
    }()

    @Test func readsMelodies() throws {
        let scores = try MIDIFile.parse(Self.song)
        #expect(scores.count == 1)
        let score = try #require(scores.first)
        #expect(score.name == "主旋")
        #expect(score.tempos == [.init(position: 0, bpm: 120), .init(position: 480, bpm: 60)])
        #expect(score.notes.map(\.lyric) == ["か", "え", "+", "あ"])
        #expect(score.notes.map(\.tone) == [60, 62, 64, 67])
        #expect(score.notes.map(\.position) == [0, 480, 720, 960])
        #expect(score.notes.map(\.duration) == [480, 240, 240, 482])
    }

    @Test func oneTrackIsSplitByChannel() throws {
        let track: [UInt8] = [0, 0x90, 60, 1, 0, 0x91, 40, 1, 0x60, 0x80, 60, 0, 0, 0x81, 40, 0]
        let scores = try MIDIFile.parse(Data(Self.chunk("MThd", [0, 0, 0, 1, 0, 0x60]) + Self.chunk("MTrk", track)))
        #expect(scores.map { $0.notes.map(\.tone) } == [[60], [40]])
        #expect(scores[0].notes[0].duration == 480)
        #expect(scores[0].tempos == [.init(position: 0, bpm: 120)])
    }

    private func melody(_ track: [UInt8]) throws -> [Note] {
        try MIDIFile.parse(Data(Self.chunk("MThd", [0, 0, 0, 1, 0x01, 0xE0]) + Self.chunk("MTrk", track)))[0].notes
    }

    @Test func syllablesGoOnAcrossGaps() throws {
        let notes = try melody([0, 0xFF, 0x05, 1, 0x2D, 0, 0x90, 60, 1, 100, 60, 0, 20, 0xFF, 0x05, 1, 0x2D, 0, 0x90, 62, 1, 100, 62, 0])
        #expect(notes.map(\.lyric) == ["あ", "+"], "the first one has nothing to continue")
        #expect(notes.map(\.duration) == [120, 100])
    }

    @Test func chordsKeepTheirLyric() throws {
        let notes = try melody([0, 0x90, 40, 1, 4, 0xFF, 0x05, 1, 0x61, 0, 0x90, 60, 1, 100, 60, 0, 0, 40, 0])
        #expect(notes.map(\.lyric) == ["a"])
        #expect(notes.map(\.tone) == [60])
    }

    @Test func notesEndWithTheTrack() throws {
        #expect(try melody([0, 0x90, 60, 1, 100, 0xFF, 0x2F, 0]).map(\.duration) == [100])
        #expect(try melody([0, 0x90, 60, 1]).map(\.duration) == [10])
    }

    @Test func refusesOtherFiles() {
        #expect(throws: MIDIFileError.notMIDI) { try MIDIFile.parse(Data("RIFF".utf8)) }
        #expect(throws: MIDIFileError.notMIDI) { try MIDIFile.parse(Data()) }
        #expect(throws: MIDIFileError.noBeats) { try MIDIFile.parse(Data(Self.chunk("MThd", [0, 1, 0, 1, 0xE7, 0x28]))) }
        #expect(throws: MIDIFileError.truncated) { try MIDIFile.parse(Data(Self.chunk("MThd", [0, 1, 0, 1]))) }
    }
}
