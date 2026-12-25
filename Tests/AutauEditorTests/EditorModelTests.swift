#if canImport(SwiftUI)
import AutauCore
import Foundation
import Testing
@testable import AutauEditor

@MainActor
struct EditorModelTests {
    private let notes = [60, 62, 64].enumerated().map { Note(position: $0.offset * 480, duration: 480, tone: $0.element, lyric: "あ") }

    @Test func undoingSelectsNothing() {
        let model = EditorModel(instrument: Instrument())
        model.openPart(Score(notes: notes))
        model.selectAll()
        model.change { $0.selection = [0] }
        model.change { $0.selection = $0.score.moveNotes(at: $0.selection, ticks: 1200) }
        #expect(model.selection == [2])
        model.undo()
        #expect(model.selection.isEmpty && model.document.score.notes == notes)
        model.selectAll()
        model.redo()
        #expect(model.selection.isEmpty)
    }

    @Test func partsAreOpenedInOrder() {
        let model = EditorModel(instrument: Instrument())
        model.openPart(Score(tempos: [], notes: notes.reversed()))
        #expect(model.document.score.notes == notes)
        #expect(model.document.score.tempos == [.init(position: 0, bpm: 120)])
    }

    /// As when the system takes the touch of a drag away.
    @Test func previewsLeaveNothing() {
        let model = EditorModel(instrument: Instrument())
        model.openPart(Score(notes: notes))
        let lines = model.pitchLines
        var content = model.content
        content.score.moveNotes(at: [0], tones: 5)
        model.show(content)
        #expect(model.pitchLines != lines)
        model.show(nil)
        #expect(model.content.score.notes == notes && model.pitchLines == lines)
    }
}
#endif
