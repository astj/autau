import AutauCore
import Foundation
import Testing
@testable import AutauEditor

struct SharedLibraryTests {
    @Test func followsTheOriginal() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("autau-shared-\(UUID().uuidString)"), files = FileManager.default
        defer { try? files.removeItem(at: folder) }
        let app = try SongLibrary(folder: folder.appendingPathComponent("app")), shared = SharedLibrary(folder: folder.appendingPathComponent("shared"))
        func update() -> [String] {
            shared.update(from: app)
            shared.waitUntilFinished()
            return (files.enumerator(atPath: folder.appendingPathComponent("shared").path)?.allObjects as? [String] ?? []).sorted()
        }
        #expect(update() == ["Songs", "Voicebanks"])
        let voice = app.voicebanks.appendingPathComponent("声"), text = voice.appendingPathComponent("a/oto.ini")
        try files.createDirectory(at: text.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: text)
        let song = try app.add(Instrument.Document())
        #expect(update() == ["Songs", "Songs/新しい曲.autau", "Voicebanks", "Voicebanks/声", "Voicebanks/声/a", "Voicebanks/声/a/oto.ini"])
        #expect(shared.library.listSongs().map(\.name) == ["新しい曲"] && shared.library.listVoicebanks().map(\.name) == ["声"])
        #expect(shared.library.resolved(voice.path) == shared.library.voicebanks.appendingPathComponent("声").path)
        #expect(shared.library.resolved("/x/Voicebanks/ない") == "/x/Voicebanks/ない" && shared.library.resolved("/x") == "/x")
        // What did not change stays as it is.
        let copy = shared.library.voicebanks.appendingPathComponent("声/a/oto.ini")
        func number() throws -> Int? { try files.attributesOfItem(atPath: copy.path)[.systemFileNumber] as? Int }
        let old = try number()
        _ = update()
        #expect(try number() == old)
        try Data("12".utf8).write(to: text)
        _ = update()
        #expect(try String(contentsOf: copy, encoding: .utf8) == "12")
        try files.removeItem(at: song)
        try files.removeItem(at: voice)
        try files.createDirectory(at: shared.library.voicebanks.appendingPathComponent(".left"), withIntermediateDirectories: true)
        #expect(update() == ["Songs", "Voicebanks"])
    }
}
