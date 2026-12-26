#if canImport(SwiftUI)
import AutauCore
import AutauTestKit
import Foundation
import Testing
@testable import AutauEditor

@MainActor
struct EditorModelTests {
    private let notes = [60, 62, 64].enumerated().map { Note(position: $0.offset * 480, duration: 480, tone: $0.element, lyric: "あ") }

    @Test func undoingSelectsWhatWasSelected() {
        let model = EditorModel(instrument: Instrument())
        model.openPart(Score(notes: notes))
        model.selectAll()
        model.change { $0.selection = [0] }
        model.change { $0.selection = $0.score.moveNotes(at: $0.selection, ticks: 1200) }
        #expect(model.selection == [2])
        model.undo()
        #expect(model.selection == [0] && model.document.score.notes == notes)
        model.redo()
        #expect(model.selection == [2])
        model.change { $0.deleteSelection() }
        #expect(model.selection.isEmpty)
        model.undo()
        #expect(model.selection == [2] && model.document.score.notes.count == 3)
    }

    /// Whatever was selected before the drag.
    @Test func undoingADragSelectsWhatItMoved() throws {
        let model = EditorModel(instrument: Instrument()), layout = PianoRollLayout()
        model.openPart(Score(notes: notes))
        let start = CGPoint(x: layout.x(ofTick: 600), y: layout.y(ofTone: 62) + 5)
        var drag = try #require(model.beginDrag(at: start, layout: layout))
        model.endDrag(drag.content(at: CGPoint(x: start.x, y: layout.y(ofTone: 66) + 5)))
        #expect(model.document.score.notes[1].tone == 66)
        model.undo()
        #expect(model.selection == [1] && model.document.score.notes == notes)
    }

    @Test func aliasesByHand() throws {
        let model = EditorModel(instrument: Instrument())
        model.openPart(Score(notes: notes))
        let place = PhonemePlace(noteIndex: 1, alias: "a あ", position: 480, duration: 480, positionMs: 500, endMs: 1000, preutter: 0, overlap: 0, envelope: [])
        model.beginAlias(of: place)
        model.endAlias("a あ")
        #expect(model.document.score.notes == notes)
        model.beginAlias(of: place)
        model.endAlias(" い ")
        #expect(model.document.score.notes[1].phonemeChanges == [PhonemeChange(index: 0, alias: "い")])
        model.beginAlias(of: place)
        model.endAlias("")
        #expect(model.document.score.notes == notes && model.aliasPlace == nil)
    }

    @Test func lyricsOfTheSelectedNotes() {
        let model = EditorModel(instrument: Instrument())
        model.openPart(Score(notes: notes))
        model.change { $0.selection = [0, 2] }
        model.setLyrics("かき")
        #expect(model.document.score.notes.map(\.lyric) == ["か", "あ", "き"])
        model.change { $0.selection = [] }
        model.setLyrics("さしすせそ")
        #expect(model.document.score.notes.map(\.lyric) == ["さ", "し", "す"])
    }

    @Test func lyricsInRomaji() throws {
        let instrument = Instrument(), model = EditorModel(instrument: instrument)
        model.openPart(Score(notes: notes))
        let isConverted = model.isRomajiConverted
        defer { model.isRomajiConverted = isConverted }
        model.isRomajiConverted = false
        #expect(model.lyrics(from: "ka") == "ka")
        model.isRomajiConverted = true
        model.beginLyric(at: 0)
        model.lyric = "kakko"
        model.submitLyric()
        #expect(model.document.score.notes.map(\.lyric) == ["か", "っ", "こ"])
        model.change { $0.selection = [] }
        model.setLyrics("sa- a か")
        #expect(model.document.score.notes.map(\.lyric) == ["さ", "+", "あ"])
        #expect(model.lyrics(from: "a ka") == "a ka" && model.lyrics(from: "R") == "R")
        instrument.setUsesLyricsAsAliases(true)
        model.refresh()
        #expect(model.lyrics(from: "ka") == "ka")
        // With a voicebank, what it has decides.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("autau-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try SyntheticVoicebank.write(to: folder)
        instrument.setVoicebank(path: folder.path)
        let deadline = Date(timeIntervalSinceNow: 30)
        while case .loading = instrument.voicebank, Date() < deadline { usleep(10_000) }
        #expect(model.lyrics(from: "ka") == "か" && model.lyrics(from: "kaeru") == "kaeru")
        instrument.setUsesLyricsAsAliases(false)
        model.refresh()
        #expect(model.lyrics(from: "kaeru") == "かえる")
    }

    @MainActor
    private final class RecordingPlayer: EditorPlayer {
        var played: [[Double?]] = []
        func play(_ instrument: Instrument, from seconds: Double, until end: Double?, loopStart: Double?) {
            played.append([seconds, end, loopStart].map { $0.map { ($0 * 1000).rounded() / 1000 } })
        }
        func stop() {}
        func wake() {}
        func setMetronome(_ isOn: Bool) {}
    }

    @Test func playsParts() {
        let player = RecordingPlayer(), model = EditorModel(instrument: Instrument(), player: player)
        model.openPart(Score(notes: notes))
        model.togglePlaying()
        model.change { $0.selection = [1] }
        model.playSelection()
        // Without a range, the whole song up to the end of its bar.
        model.setLooping(true)
        model.togglePlaying()
        model.setLoop(480..<960)
        model.togglePlaying()
        #expect(player.played == [[0, nil, nil], [0.5, 1, nil], [0, 2, 0], [0.5, 1, 0.5]])
        model.setLoop(nil)
        #expect(!model.isLooping && model.loop == nil)
    }

    @Test func undoingBringsBackHowASongWasSung() {
        let instrument = Instrument(), model = EditorModel(instrument: instrument)
        model.openPart(Score(notes: notes))
        instrument.setWavtool(.simple)
        let first = instrument.document
        model.openPart(Score(notes: [notes[0]]), singing: .init(renderer: "CLASSIC", wavtool: "coalesce", usesLyricsAsAliases: true))
        let second = instrument.document
        #expect(second.renderer == "CLASSIC" && second.wavtool == "coalesce" && second.usesLyricsAsAliases)
        model.change { $0.selection = [0]; $0.setVoiceColor("強", of: .selection) }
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
