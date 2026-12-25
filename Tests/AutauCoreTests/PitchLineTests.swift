import Foundation
import Testing
@testable import AutauCore

struct PitchLineTests {
    private func tone(_ line: PitchLine, at tick: Int) -> Float { line.tones[(tick - line.start) / PitchLine.interval] }

    @Test func followsTheNotes() throws {
        let lines = PitchLine.lines(of: Score(notes: [
            Note(position: 480, duration: 480, tone: 60, lyric: "あ"), Note(position: 960, duration: 480, tone: 64, lyric: "い"),
            Note(position: 1920, duration: 480, tone: 62, lyric: "う", vibrato: Vibrato(length: 50, depth: 100)),
        ]))
        try #require(lines.count == 2)
        #expect(lines[0].start < 480)
        #expect(tone(lines[0], at: 480) == 60)
        #expect(tone(lines[0], at: 720) == 60)
        #expect((60.5...63.5).contains(tone(lines[0], at: 960)))
        #expect(tone(lines[0], at: 1200) == 64)
        #expect(tone(lines[1], at: 2100) == 62)
        let vibrato = (2200..<2380).map { tone(lines[1], at: $0) }
        #expect(vibrato.max()! > 62.8 && vibrato.max()! <= 63.01)
        #expect(vibrato.min()! < 61.2 && vibrato.min()! >= 60.99)
    }

    @Test func leavesOutNotesThatAreNotSung() throws {
        let lines = PitchLine.lines(of: Score(notes: [
            Note(position: 0, duration: 480, tone: 60, lyric: "あ"), Note(position: 240, duration: 480, tone: 70, lyric: "い"),
            Note(position: 720, duration: 480, tone: 62, lyric: "う"),
        ]))
        try #require(lines.count == 2)
        #expect(lines[0].tones.allSatisfy { $0 == 60 })
        #expect(lines[1].start == 720)
        #expect(tone(lines[1], at: 960) == 62)
    }

    @Test func survivesWhatFilesSay() {
        #expect(PitchLine.lines(of: Score()).isEmpty)
        var note = Note(position: .min, duration: .max, tone: .max, lyric: "あ", tuning: .min)
        note.pitchPoints = [PitchPoint(x: -.infinity, y: .infinity), PitchPoint(x: .nan, y: .nan)]
        #expect(PitchLine.lines(of: Score(tempos: [TempoChange(position: 0, bpm: .nan)], notes: [note, note])).allSatisfy { $0.tones.count <= PitchLine.maximumCount })
        let long = (0..<40).map { Note(position: $0 * 50_000_000, duration: 20_000_000, tone: 60, lyric: "あ") }
        let lines = PitchLine.lines(of: Score(tempos: [TempoChange(position: 0, bpm: 10_000)], notes: long))
        #expect(!lines.isEmpty && lines.reduce(0) { $0 + $1.tones.count } <= PitchLine.maximumCount)
        note.position = 100
        note.duration = 480
        #expect(PitchLine.lines(of: Score(notes: [note])).count == 1)
    }
}
