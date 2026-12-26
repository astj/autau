import AutauCore
import Foundation
import Testing
@testable import AutauEditor

struct NoteEditingTests {
    private let layout = PianoRollLayout(pointsPerQuarter: 48, rowHeight: 20)
    private var settings = EditorSettings(grid: .sixteenth)

    /// Three quarters, with a rest before the last.
    private let content = EditorContent(score: Score(notes: [
        Note(position: 0, duration: 480, tone: 60, lyric: "か"), Note(position: 480, duration: 480, tone: 62, lyric: "え"),
        Note(position: 1440, duration: 480, tone: 64, lyric: "る"),
    ]))

    private func point(_ tick: Double, _ tone: Int) -> CGPoint { CGPoint(x: layout.x(ofTick: tick), y: layout.y(ofTone: tone) + 10) }

    private func tapped(_ content: EditorContent, _ point: CGPoint, _ settings: EditorSettings) -> EditorContent? {
        guard case .content(let result) = content.tapped(at: point, layout: layout, settings: settings) else { return nil }
        return result
    }

    @Test func hits() {
        let notes = content.score.notes
        #expect(layout.hit(at: point(100, 60), in: notes) == NoteHit(index: 0, part: .body))
        #expect(layout.hit(at: point(470, 60), in: notes) == NoteHit(index: 0, part: .end))
        // Next to its end, but not where another note is.
        #expect(layout.hit(at: point(1980, 64), in: notes) == NoteHit(index: 2, part: .end))
        #expect(layout.hit(at: point(2040, 64), in: notes) == nil)
        #expect(layout.hit(at: point(100, 61), in: notes) == nil)
        let touching = [Note(position: 0, duration: 480, tone: 60, lyric: ""), Note(position: 480, duration: 480, tone: 60, lyric: "")]
        #expect(layout.hit(at: point(485, 60), in: touching) == NoteHit(index: 1, part: .body))
    }

    @Test func tapsSelect() {
        var settings = settings
        let selected = tapped(content, point(100, 60), settings)
        #expect(selected?.selection == [0])
        #expect(selected?.tapped(at: point(100, 60), layout: layout, settings: settings) == .editLyric(0))
        #expect(tapped(selected!, point(600, 62), settings)?.selection == [1])
        #expect(tapped(selected!, point(100, 70), settings)?.selection == [])
        settings.selectsSeveral = true
        let both = tapped(selected!, point(600, 62), settings)
        #expect(both?.selection == [0, 1])
        #expect(tapped(both!, point(100, 60), settings)?.selection == [1])
    }

    @Test func keysAddToTheSelection() {
        func tapped(_ content: EditorContent, _ point: CGPoint, _ change: SelectionChange, _ settings: EditorSettings? = nil) -> EditorContent? {
            guard case .content(let result) = content.tapped(at: point, layout: layout, settings: settings ?? self.settings, change: change) else { return nil }
            return result
        }
        var first = content
        first.selection = [0]
        #expect(tapped(first, point(1500, 64), .toggle)?.selection == [0, 2])
        // Also the only one, whose lyric is not meant then.
        #expect(tapped(first, point(100, 60), .toggle)?.selection == [])
        #expect(tapped(first, point(1500, 64), .extend)?.selection == [0, 1, 2])
        #expect(tapped(content, point(600, 62), .extend)?.selection == [1])
        var last = content
        last.selection = [2]
        #expect(tapped(last, point(600, 62), .extend)?.selection == [1, 2])
        // Next to the notes nothing is lost, and nothing is written.
        var pen = settings
        pen.tool = .draw
        #expect(tapped(first, point(1000, 70), .extend) == first && tapped(first, point(1000, 70), .toggle, pen) == first)

        func dragged(from start: CGPoint, to end: CGPoint, _ settings: EditorSettings) -> EditorContent {
            NoteDrag(from: start, content: first, layout: layout, settings: settings, change: .toggle).content(at: end)
        }
        #expect(dragged(from: point(1300, 66), to: point(1500, 63), settings).selection == [0, 2])
        let withPen = dragged(from: point(1300, 66), to: point(1500, 63), pen)
        #expect(withPen.selection == [0, 2] && withPen.score == content.score)
        // On a note, it moves with the others.
        #expect(dragged(from: point(600, 62), to: point(600, 63), settings).score.notes.map(\.tone) == [61, 63, 64])
        let all = NoteDrag(from: point(1500, 64), content: first, layout: layout, settings: settings, change: .extend)
        #expect(all.selection == [0, 1, 2])
    }

    @Test func barsToGoTo() {
        func bar(_ tick: Int, _ isNext: Bool, isPlaying: Bool = false) -> Int {
            PianoRollLayout.bar(nextTo: tick, isNext: isNext, end: 4000, isPlaying: isPlaying)
        }
        #expect([0, 100, 1920, 2000].map { bar($0, false) } == [0, 0, 0, 1920])
        #expect([0, 100, 1920, 2000].map { bar($0, true) } == [1920, 1920, 3840, 3840])
        // Not beyond the bar that the song ends in, and never back.
        #expect([3840, 5000, 5760, 9000].map { bar($0, true) } == [5760, 5760, 5760, 9000])
        #expect(bar(2000, false, isPlaying: true) == 0 && bar(2500, false, isPlaying: true) == 1920)
    }

    @Test func tapsDraw() {
        var settings = settings
        settings.tool = .draw
        let drawn = tapped(content, point(1000, 67), settings)!
        #expect(drawn.selection == [2])
        // Up to the next note.
        #expect(drawn.score.notes[2] == Note(position: 960, duration: 480, tone: 67, lyric: "あ"))
        // The one before makes room.
        let inside = tapped(content, point(250, 67), settings)!
        #expect(inside.score.notes.map(\.position) == [0, 240, 480, 1440])
        #expect(inside.score.notes.map(\.duration) == [240, 240, 480, 480])
        #expect(tapped(content, point(5000, 67), settings)!.score.notes.last?.duration == 480)
    }

    @Test func dragsMove() {
        let drag = NoteDrag(from: point(100, 60), content: content, layout: layout, settings: settings)
        #expect(drag.content(at: point(100, 63)).score.notes[0].tone == 63)
        #expect(drag.content(at: point(150, 60)).score == content.score)
        let moved = drag.content(at: point(1100, 60))
        #expect(moved.selection == [1])
        #expect(moved.score.notes.map(\.lyric) == ["え", "か", "る"])
        #expect(moved.score.notes[1].position == 960)
        #expect(drag.content(at: point(-900, 60)).score.notes[0].position == 0)
        // Back where it came from, whatever was on the way.
        #expect(drag.content(at: point(100, 60)).score == content.score)

        var all = content
        all.selection = [0, 1, 2]
        let together = NoteDrag(from: point(600, 62), content: all, layout: layout, settings: settings).content(at: point(840, 61))
        #expect(together.score.notes.map(\.position) == [240, 720, 1680])
        #expect(together.score.notes.map(\.tone) == [59, 61, 63])
    }

    @Test func notesOffTheGridSnapOnceTheyMove() {
        var content = content
        content.score.notes[0].position = 7
        let drag = NoteDrag(from: point(100, 60), content: content, layout: layout, settings: settings)
        #expect(drag.content(at: point(130, 62)).score.notes[0].position == 7)
        #expect(drag.content(at: point(200, 62)).score.notes[0].position == 120)
        var settings = settings
        settings.isSnapOn = false
        #expect(NoteDrag(from: point(100, 60), content: content, layout: layout, settings: settings).content(at: point(110, 60)).score.notes[0].position == 17)
    }

    @Test func dragsAtTheEndResize() {
        let drag = NoteDrag(from: point(1910, 64), content: content, layout: layout, settings: settings)
        #expect(drag.content(at: point(2150, 64)).score.notes[2].duration == 720)
        #expect(drag.content(at: point(2150, 64)).selection == [2])
        #expect(drag.content(at: point(0, 64)).score.notes[2].duration == 120)
        var short = content
        short.score.notes[2].duration = 30
        #expect(NoteDrag(from: point(1465, 64), content: short, layout: layout, settings: settings).content(at: point(0, 64)).score.notes[2].duration == 30)
    }

    @Test func dragsElsewhereSelectOrDraw() {
        var settings = settings
        let drag = NoteDrag(from: point(300, 70), content: content, layout: layout, settings: settings)
        #expect(drag.content(at: point(600, 60)).selection == [0, 1])
        #expect(drag.range(to: point(0, 60)) == CGRect(x: 0, y: layout.y(ofTone: 70) + 10, width: 30, height: 200))
        settings.tool = .draw
        let drawn = NoteDrag(from: point(1000, 67), content: content, layout: layout, settings: settings).content(at: point(1190, 50))
        #expect(drawn.score.notes[2] == Note(position: 960, duration: 240, tone: 67, lyric: "あ"))
    }

    @Test func copying() {
        var content = content
        content.selection = [1, 2]
        let copied = content.copied
        #expect(copied.map(\.position) == [0, 960])
        content.paste(copied, at: 1440)
        #expect(content.score.notes.map(\.position) == [0, 480, 1440, 1440, 2400])
        #expect(content.selection == [3, 4])
        #expect(content.score.notes.map(\.lyric) == ["か", "え", "る", "え", "る"])
        content.deleteSelection()
        #expect(content == self.content)
        content.paste([], at: 0)
        #expect(content == self.content)
        content.selection = [9]
        #expect(content.copied.isEmpty)
    }

    @Test func aRangeMayBeginOnANote() {
        let drag = NoteDrag(rangeFrom: point(100, 60), content: content, layout: layout, settings: settings)
        #expect(drag.content(at: point(500, 62)).selection == [0, 1] && drag.content(at: point(500, 62)).score == content.score)
    }

    @Test func tonesOfDrags() {
        let move = NoteDrag(from: point(100, 60), content: content, layout: layout, settings: settings)
        #expect(move.tone(at: point(100, 63)) == 63 && move.selection == [0])
        #expect(NoteDrag(from: point(470, 60), content: content, layout: layout, settings: settings).tone(at: point(100, 63)) == nil)
    }

    @Test func splitting() {
        var content = content
        content.score.notes[0].vibrato = .usual
        content.selection = [0, 2]
        #expect(content.canSplitSelection(at: 0, step: .eighth))
        // One where the cursor is, and the other in the middle.
        content.splitSelection(at: 1560, step: .eighth)
        #expect(content.score.notes.map(\.position) == [0, 240, 480, 1440, 1560])
        #expect(content.score.notes.map(\.duration) == [240, 240, 480, 120, 360])
        #expect(content.score.notes.map(\.lyric) == ["か", "+", "え", "る", "+"])
        #expect(content.score.notes[0].vibrato.length == 0 && content.score.notes[1].vibrato == .usual)
        #expect(content.selection == [0, 1, 3, 4])
        content.score.notes[0].duration = 15
        content.selection = [0]
        let short = content
        content.splitSelection(at: 5, step: .eighth)
        #expect(content == short && !content.canSplitSelection(at: 5, step: .eighth))
    }

    @Test func keys() {
        var content = content
        content.selectNeighbour(isNext: false, extends: false)
        #expect(content.selection == [0])
        content.selectNeighbour(isNext: false, extends: false)
        #expect(content.selection == [0])
        content.selectNeighbour(isNext: true, extends: true)
        #expect(content.selection == [0, 1])
        content.transpose(by: 12)
        content.moveSelection(by: 1, step: .sixteenth)
        #expect(content.score.notes.map(\.tone) == [72, 74, 64] && content.score.notes.map(\.position) == [120, 600, 1440])
        content.resizeSelection(by: -9, step: .sixteenth)
        #expect(content.score.notes.map(\.duration) == [120, 120, 480])
        content.selection = [2]
        content.selectNeighbour(isNext: true, extends: false)
        #expect(content.selection == [2])
        var empty = EditorContent(score: Score())
        empty.selectNeighbour(isNext: true, extends: false)
        #expect(empty.selection.isEmpty)
    }

    @Test func lyrics() {
        var content = content
        #expect(content.setLyric("さく", ofNoteAt: 1, isAlias: false) == 2)
        #expect(content.score.notes.map(\.lyric) == ["か", "さ", "く"])
        #expect(content.setLyric("きゃあ", ofNoteAt: 2, isAlias: false) == 2)
        #expect(content.score.notes[2].lyric == "きゃ")
        #expect(content.setLyric(" a か ", ofNoteAt: 0, isAlias: false) == 0)
        #expect(content.score.notes[0].lyric == "a か")
        #expect(content.setLyric("かさ", ofNoteAt: 0, isAlias: true) == 0)
        #expect(content.score.notes[0].lyric == "かさ")
        #expect(content.setLyric(" ", ofNoteAt: 0, isAlias: false) == nil)
        #expect(content.setLyric("あ", ofNoteAt: 3, isAlias: false) == nil)
        #expect(content.setLyric("ー", ofNoteAt: 1, isAlias: false) == 1)
        #expect(content.score.notes[1].lyric == "+")
    }
}
