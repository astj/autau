import AutauCore
import Foundation
import Testing
@testable import AutauEditor

struct SongLibraryTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("autau-\(UUID().uuidString)")

    @Test func songs() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try SongLibrary(folder: folder)
        #expect(library.listSongs().isEmpty)
        var document = Instrument.Document()
        document.score = Score(name: "うた/1", notes: [Note(position: 0, duration: 480, tone: 60, lyric: "あ")])
        document.usesLyricsAsAliases = true
        let first = try library.add(document)
        let second = try library.add(document)
        #expect([first, second].map(\.lastPathComponent) == ["うた_1.autau", "うた_1 2.autau"])
        #expect(try library.add(Instrument.Document()).lastPathComponent == "新しい曲.autau")
        document.score.name = "うた_1"
        #expect(try library.open(first) == document)

        let renamed = try library.rename(first, to: " 別の名前 ")
        #expect(try library.open(renamed).score.name == "別の名前")
        #expect(try library.rename(renamed, to: "") == renamed)
        #expect(try library.rename(renamed, to: "うた_1 2").lastPathComponent == "うた_1 2 2.autau")
        #expect(try library.duplicate(second).lastPathComponent == "うた_1 2 3.autau")
        #expect(library.listSongs().count == 4)

        try Data("{}".utf8).write(to: second)
        #expect(throws: (any Error).self) { try library.open(second) }
    }

    @Test func voicebanksMoveWithTheApp() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try SongLibrary(folder: folder)
        let versioned = library.voicebanks.appendingPathComponent("音源 Ver.2.00", isDirectory: true)
        try FileManager.default.createDirectory(at: versioned, withIntermediateDirectories: true)
        #expect(library.listVoicebanks().map(\.name) == ["音源 Ver.2.00"])
        try FileManager.default.removeItem(at: versioned)
        let voicebank = library.voicebanks.appendingPathComponent("音源", isDirectory: true)
        try FileManager.default.createDirectory(at: voicebank, withIntermediateDirectories: true)
        #expect(library.listVoicebanks().map(\.name) == ["音源"])
        #expect(library.resolved("/old/Voicebanks/音源") == voicebank.path)
        #expect(library.resolved("/old/Voicebanks/別") == "/old/Voicebanks/別")
        #expect(library.resolved("/old/音源") == "/old/音源")
        #expect(library.resolved(voicebank.path) == voicebank.path)
    }

    @Test func openingForgetsWhatToUndo() throws {
        let instrument = Instrument()
        instrument.setScore(Score(name: "a", notes: [Note(position: 0, duration: 480, tone: 60, lyric: "あ")]))
        instrument.rename("b")
        #expect(instrument.document.score.name == "b" && instrument.document.score.notes.count == 1)
        instrument.undo()
        #expect(instrument.document.score.notes.isEmpty && !instrument.canUndo)
        instrument.redo()
        #expect(instrument.document.score.name == "b" && instrument.document.score.notes.count == 1)
        var document = Instrument.Document()
        document.score.name = "c"
        instrument.open(document)
        #expect(instrument.document == document && !instrument.canUndo && !instrument.canRedo)
    }
}
