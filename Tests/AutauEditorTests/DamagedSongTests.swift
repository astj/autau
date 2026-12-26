import AutauCore
import Foundation
import Testing
@testable import AutauEditor

/// Saved songs are files that anyone may have changed.
struct DamagedSongTests {
    private static let song: Instrument.Document = {
        var document = Instrument.Document()
        document.score = Score(tempos: [.init(position: 0, bpm: 120), .init(position: 960, bpm: 90)], notes: [
            Note(position: 0, duration: 480, tone: 60, lyric: "あ", vibrato: .usual),
            Note(position: 480, duration: 480, tone: 62, lyric: "か", expressions: [.gender: 20, .toneShift: 3, .alternate: 2], voiceColor: "強"),
            Note(position: 1440, duration: 240, tone: 64, lyric: "+"),
        ], defaultExpressions: [.volume: 90], pitchDeviation: DrawnCurve([.init(tick: 100, value: 30), .init(tick: 200, value: 0)]))
        document.score.notes[1].phonemeChanges = [PhonemeChange(index: 0, offset: 5, preutter: 10, overlap: -3, attackTime: 4, releaseTime: 6)]
        document.score[.dynamics] = DrawnCurve([.init(tick: 50, value: -60), .init(tick: 700, value: 30)])
        document.score[.voicing] = DrawnCurve([.init(tick: 50, value: -60), .init(tick: 700, value: -30)])
        document.score[.growl] = DrawnCurve([.init(tick: 50, value: 60), .init(tick: 700, value: 30)])
        return document
    }()

    /// What the window does with a song.
    private func use(_ document: Instrument.Document) throws {
        let score = document.score
        let axis = TimeAxis(tempos: score.tempos)
        _ = axis.milliseconds(atTick: PianoRollLayout.end(of: score))
        _ = PitchLine.lines(of: score)
        var content = EditorContent(score: score, selection: IndexSet(score.notes.indices.prefix(2)))
        let layout = PianoRollLayout()
        _ = content.tapped(at: CGPoint(x: 100, y: 100), layout: layout, settings: EditorSettings(tool: .draw))
        let bend = score.pitchPointPlaces(timeAxis: axis).joined().first.map(layout.position) ?? .zero
        _ = content.tappedPitch(at: bend, layout: layout, timeAxis: axis)
        _ = PitchPointDrag(from: bend, content: content, layout: layout, timeAxis: axis)?.content(at: CGPoint(x: 300, y: 200))
        var stroke = PitchStroke(from: CGPoint(x: 10, y: 1000), content: content, layout: layout, settings: EditorSettings(tool: .drawPitch))
        _ = stroke.content(at: CGPoint(x: 90, y: 1100))
        content.paste(content.copied, at: 480)
        content.set(10, for: .breath, of: .selection)
        for index in content.score.notes.indices {
            let place = layout.vibratoHandles(of: content.score.notes[index]).first?.position ?? .zero
            content.selection = [index]
            _ = VibratoDrag(from: place, content: content, layout: layout)?.content(at: CGPoint(x: 300, y: 200))
        }
        content.selection = IndexSet(content.score.notes.indices)
        content.splitSelection(at: 600, step: .eighth)
        content.resizeSelection(by: 1, step: .eighth)
        content.moveSelection(by: -1, step: .eighth)
        _ = PianoRollLayout.barFrame(size: CGSize(width: 300, height: 44), selected: content.score.notes.map(layout.frame), notes: [],
                                     room: CGRect(x: 0, y: 0, width: 1000, height: 400))
        content.score.moveNotes(at: content.selection, ticks: 240, tones: 1)
        content.score.setTempo(100, at: 0)
        _ = try Instrument.savedState(of: document)
    }

    @Test func damaged() throws {
        let text = String(decoding: try Instrument.savedState(of: Self.song), as: UTF8.self)
        try use(try Instrument.document(fromSavedState: Data(text.utf8)))
        let ranges = text.ranges(of: /-?[0-9.]+/)
        for range in ranges {
            for number in ["0", "-1", "1e-30", "1e30", "-1e30", "1e308", "9223372036854775807", "-9223372036854775808", "2147483647", "100000", "0.5"] {
                guard let document = try? Instrument.document(fromSavedState: Data(text.replacingCharacters(in: range, with: number).utf8)) else { continue }
                try use(document)
            }
        }
    }

    @Test func outOfOrder() throws {
        var document = Self.song
        document.score.notes.reverse()
        document.score.tempos.reverse()
        let read = try Instrument.document(fromSavedState: Instrument.savedState(of: document))
        #expect(read.score.notes.map(\.position) == [0, 480, 1440])
        #expect(read.score.tempos.map(\.position) == [0, 960])
        document.score.tempos = []
        #expect(try Instrument.document(fromSavedState: Instrument.savedState(of: document)).score.tempos == [.init(position: 0, bpm: 120)])
    }
}
