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

    @Test func undoingBringsBackHowASongWasSung() {
        let instrument = Instrument(), model = EditorModel(instrument: instrument)
        model.openPart(Score(notes: notes))
        instrument.setWavtool(.simple)
        let first = instrument.document
        model.openPart(Score(notes: [notes[0]]), singing: .init(renderer: "CLASSIC", wavtool: "coalesce", usesLyricsAsAliases: true))
        let second = instrument.document
        #expect(second.renderer == "CLASSIC" && second.wavtool == "coalesce" && second.usesLyricsAsAliases)
        model.change { $0.selection = [0]; $0.setVoiceColor("強") }
        instrument.setWavtool(.convergence)
        model.undo()
        // Only the song that came in between has a say in this.
        #expect(instrument.document.wavtool == "convergence" && instrument.document.score == second.score)
        model.undo()
        #expect(instrument.document == first)
        model.redo()
        #expect(instrument.document.renderer == "CLASSIC" && instrument.document.usesLyricsAsAliases && instrument.document.score == second.score)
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
