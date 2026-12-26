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

    private func titles(_ items: [NoteMenuItem]) -> [String] { items.filter(\.isEnabled).map(\.title).filter { !$0.isEmpty } }

    private func choose(_ title: String, in items: [NoteMenuItem]) throws {
        let item = try #require(items.first { $0.title == title })
        if case .action(let action) = item.kind { action() } else { Issue.record("not an action") }
    }

    @Test func menuOfNotes() throws {
        let model = EditorModel(instrument: Instrument()), layout = PianoRollLayout()
        model.openPart(Score(notes: notes))
        func place(_ tick: Double, _ tone: Int) -> CGPoint { CGPoint(x: layout.x(ofTick: tick), y: layout.y(ofTone: tone) + 5) }
        model.change { $0.selection = [0, 1] }
        // One of those that are selected stands for all.
        try choose("コピー", in: model.menu(at: place(600, 62), layout: layout))
        #expect(model.selection == [0, 1] && model.clipboard.count == 2)
        #expect(model.menu(at: place(1000, 64), layout: layout).count > 5 && model.selection == [2])
        // Not even with the pen does anything get written.
        model.settings.tool = .draw
        let empty = model.menu(at: place(3000, 70), layout: layout)
        #expect(titles(empty) == ["再生位置に貼り付け", "すべて選択"] && model.selection.isEmpty && model.document.score.notes == notes)
        try choose("すべて選択", in: empty)
        try choose("削除", in: model.menu(at: place(600, 62), layout: layout))
        #expect(model.document.score.notes.isEmpty)
    }

    @Test func menuOfPitchPoints() throws {
        let model = EditorModel(instrument: Instrument()), layout = PianoRollLayout()
        model.openPart(Score(notes: notes))
        model.settings.tool = .pitchPoint
        let first = model.document.score.pitchPointPlaces(timeAxis: model.timeAxis)[1][0]
        let items = model.menu(at: layout.position(of: first), layout: layout)
        #expect(model.pitchPoint == PitchPointIndex(note: 1, point: 0))
        #expect(titles(items) == ["カーブ形状", "前の音符にスナップ", "ピッチベンドをリセット"])
        var shapes: [NoteMenuItem] = []
        if case .submenu(let items) = items[0].kind { shapes = items }
        #expect(shapes.filter(\.isOn).count == 1)
        try choose("直線", in: shapes)
        #expect(model.document.score.notes[1].pitchPoints[0].shape == .linear)
        model.settings.tool = .drawPitch
        #expect(model.menu(at: layout.position(of: first), layout: layout).isEmpty)
    }

    @Test func readsTheFileAgain() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("autau-\(UUID().uuidString).ust")
        defer { try? FileManager.default.removeItem(at: url) }
        func write(_ lyric: String) throws {
            try "[#SETTING]\nTempo=120\n[#0000]\nLength=480\nLyric=\(lyric)\nNoteNum=60\n[#TRACKEND]\n".write(to: url, atomically: true, encoding: .utf8)
        }
        let model = EditorModel(instrument: Instrument())
        #expect(model.file == nil)
        try write("a")
        model.openSong(url)
        #expect(model.file?.url == url && model.document.score.notes.map(\.lyric) == ["a"])
        let name = model.document.score.name, count = model.openedSongs
        try write("i")
        model.reloadFile()
        #expect(model.document.score.notes.map(\.lyric) == ["i"] && model.document.score.name == name && model.openedSongs == count)
        model.undo()
        #expect(model.document.score.notes.map(\.lyric) == ["a"])
        try FileManager.default.removeItem(at: url)
        model.reloadFile()
        #expect(model.document.score.notes.map(\.lyric) == ["a"] && !model.message.isEmpty)
        model.open(Instrument.Document())
        #expect(model.file == nil)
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
