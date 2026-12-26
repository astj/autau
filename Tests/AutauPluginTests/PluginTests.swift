import AutauCore
import AutauEditor
import AutauTestKit
import CAudioUnit
import CAudioUnitHost
import Foundation
import Testing
@testable import AutauPlugin

private final class Host {
    let pointer: OpaquePointer
    let sampleRate: Double

    init(sampleRate: Double = 44100, maxFrames: UInt32 = 512) {
        self.sampleRate = sampleRate
        pointer = auh_open({ autauFactory($0) }, sampleRate, maxFrames)
    }

    deinit { auh_close(pointer) }

    var instrument: Instrument {
        Unmanaged<Instrument>.fromOpaque(auh_get_pointer(pointer, UInt32(kAutauProperty_Core))!).takeUnretainedValue()
    }

    var state: Data {
        get {
            var size = 0
            let bytes = auh_copy_state(pointer, &size)!
            defer { free(bytes) }
            return Data(bytes: bytes, count: size)
        }
    }

    func restore(_ state: Data) -> Bool {
        state.withUnsafeBytes { auh_restore_state(pointer, $0.baseAddress, $0.count) }
    }

    func render(_ frames: Int) -> [Float]? {
        var output = [Float](repeating: 0, count: frames)
        return auh_render(pointer, &output, Int32(frames)) ? output : nil
    }
}

/// A voicebank and a song on disk, and what they sound like.
private enum Sample {
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("autau-plugin-\(ProcessInfo.processInfo.processIdentifier)")
    static let song = SampleSongs.all.first { $0.name == "kana-vcv" }!
    static let score = try! UST.parse(song.data)
    static let voicebank: URL = {
        let folder = directory.appendingPathComponent(song.voicebank.rawValue)
        try! song.voicebank.write(to: folder)
        return folder
    }()
    static let audio = try! Renderer(voicebank: Voicebank(directory: voicebank), phonemizer: JapanesePhonemizer()).render(score).audio
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func increase() { lock.withLock { value += 1 } }
}

struct PluginTests {
    @Test func answersHostsAsTheyExpect() {
        let report = auh_check { autauFactory($0) }!
        defer { free(report) }
        #expect(String(cString: report) == "")
    }

    @Test func bouncesASong() {
        let host = Host()
        host.instrument.setVoicebank(path: Sample.voicebank.path)
        host.instrument.setScore(Sample.score)
        host.instrument.setStartBeat(4)
        #expect(auh_change_count(host.pointer) == 3)
        // Without waiting: offline, the plugin does.
        #expect(auh_set_offline(host.pointer, true))
        auh_set_transport(host.pointer, true, 4, Sample.score.tempos[0].bpm)
        #expect(host.render(Sample.audio.count) == Sample.audio)
        // Stopped.
        auh_set_transport(host.pointer, false, 4, 120)
        #expect(host.render(1000)?.allSatisfy { $0 == 0 } == true)
    }

    @Test func projectsComeBack() {
        let first = Host()
        first.instrument.setVoicebank(path: Sample.voicebank.path)
        first.instrument.setScore(Sample.score)
        first.instrument.setUsesLyricsAsAliases(true)
        first.instrument.setUsesLyricsAsAliases(false)
        let state = first.state

        // In one block, so that following the host does not hide a wrong sample rate.
        let second = Host(sampleRate: 48000, maxFrames: 1 << 20)
        #expect(second.restore(state))
        #expect(second.instrument.document == first.instrument.document)
        #expect(auh_change_count(second.pointer) == 0, "nothing new to save")
        #expect(auh_set_offline(second.pointer, true))
        auh_set_transport(second.pointer, true, 0, Sample.score.tempos[0].bpm)
        let output = second.render(Sample.audio.count * 160 / 147) ?? []
        let peak = (Sample.audio.map(abs).max()!, output.map(abs).max() ?? 0)
        #expect(abs(peak.0 - peak.1) < 0.05 * peak.0)
        let end = (Double(Sample.audio.lastIndex { abs($0) > 0.01 }!) / 44100, Double(output.lastIndex { abs($0) > 0.01 } ?? 0) / 48000)
        #expect(abs(end.0 - end.1) < 0.005)
        #expect(second.state.count == state.count)
    }

    @Test func keepsTheSongWhenTheVoicebankIsGone() {
        let host = Host()
        host.instrument.setVoicebank(path: "/nowhere/音源")
        host.instrument.setScore(Sample.score)
        host.instrument.waitUntilFinished()
        guard case .failed = host.instrument.voicebank else {
            Issue.record("should have failed")
            return
        }
        #expect(host.render(1000) != nil)
        let other = Host()
        #expect(other.restore(host.state))
        #expect(other.instrument.document.voicebankPath == "/nowhere/音源")
        #expect(other.instrument.document.score == Sample.score)
        // It is back.
        other.instrument.setVoicebank(path: Sample.voicebank.path)
        other.instrument.waitUntilFinished()
        #expect(other.instrument.session.status.phraseCount > 0)
        other.instrument.setVoicebank(path: nil)
        other.instrument.waitUntilFinished()
        #expect(other.instrument.session.status.phraseCount == 0)
    }

    @Test func editsCanBeUndone() throws {
        let changes = Counter()
        let instrument = Instrument { changes.increase() }
        #expect(!instrument.canUndo && !instrument.canRedo)
        instrument.undo()
        #expect(changes.count == 0)
        instrument.setScore(Sample.score)
        instrument.editScore { $0.setLyrics("ら") }
        instrument.editScore { _ in }
        instrument.setStartBeat(3)
        let edited = instrument.document.score
        #expect(edited.notes[0].lyric == "ら")
        #expect(changes.count == 3)
        instrument.undo()
        #expect(instrument.document.score == Sample.score)
        #expect(instrument.document.startBeat == 3)
        instrument.undo()
        #expect(instrument.document.score == Score())
        #expect(!instrument.canUndo)
        instrument.redo()
        instrument.redo()
        #expect(instrument.document.score == edited)
        instrument.undo()
        instrument.editScore { $0.removeNotes(at: [0]) }
        #expect(!instrument.canRedo)
        try instrument.restore(instrument.savedState())
        #expect(!instrument.canUndo)
        for i in 0..<250 { instrument.editScore { $0.notes[0].tone = i } }
        for _ in 0..<250 { instrument.undo() }
        #expect(instrument.document.score.notes[0].tone == 49)
    }

    @Test func aWindowMayOutliveTheHost() {
        var host: Host? = Host()
        let instrument = host!.instrument
        host = nil
        instrument.setScore(Sample.score)
        #expect(instrument.document.score == Sample.score)
    }

    /// The host closes plugins while their windows tell of changes. Mostly for the sanitizers.
    @Test func closingDuringChanges() async {
        for _ in 0..<50 {
            var host: Host? = Host()
            let instrument = host!.instrument
            let changes = Task.detached {
                for beat in 1...20 { instrument.setStartBeat(Double(beat)) }
            }
            while instrument.document.startBeat == 0 { await Task.yield() }
            host = nil
            await changes.value
            #expect(instrument.document.startBeat == 20)
        }
    }

    @Test func damagedSongsCanBeSaved() throws {
        let instrument = Instrument()
        instrument.setScore(try UST.parse(Data("[#SETTING]\nTempo=1e39\n[#0000]\nLength=480\nLyric=a\nPBS=1e39\nPBW=1e39\nPBY=-1e39\n".utf8)))
        #expect(throws: Never.self) { try instrument.savedState() }
    }

    @Test func refusesWhatItCannotRead() throws {
        let instrument = Instrument()
        instrument.setScore(Sample.score)
        let state = try instrument.savedState()
        #expect(throws: (any Error).self) { try instrument.restore(Data("{}".utf8)) }
        #expect(throws: Instrument.RestoreError.self) { try instrument.restore(Data(#"{"version":4}"#.utf8)) }
        #expect(instrument.document.score == Sample.score)
        try instrument.restore(state)
    }

    @Test func keepsWhatItCannotRead() throws {
        let state = try Instrument().savedState()
        for (unread, isTooNew) in [(Data(#"{"version":99,"document":"later"}"#.utf8), true), (state.prefix(state.count / 2), false), (Data(), false)] {
            let instrument = Instrument()
            instrument.setScore(Sample.score)
            instrument.restore(keepingUnread: unread)
            #expect(instrument.document == Instrument.Document() && instrument.unread?.data == unread && instrument.unread?.isTooNew == isTooNew)
            #expect(!instrument.canUndo)
            // Looking at it, or a change to the same, is not a change.
            instrument.setStartBeat(0)
            instrument.undo()
            #expect(try instrument.savedState() == unread)
            instrument.setScore(Sample.score)
            #expect(instrument.unread == nil)
            #expect(try Instrument.document(fromSavedState: instrument.savedState()).score == Sample.score)
            // A good state takes its place as well.
            instrument.restore(keepingUnread: unread)
            instrument.restore(keepingUnread: state)
            #expect(instrument.unread == nil)
            #expect(try Instrument.document(fromSavedState: instrument.savedState()) == Instrument.Document())
        }
    }

    /// Takes everything for the voice.
    private struct EvenNetwork: SeparationNetwork {
        func mask(for spectrum: [Float], frames: Int) throws -> [Float] { spectrum.indices.map { $0 < spectrum.count / 2 ? 1 : 0 } }
    }

    @Test func renderersCanBeChosen() throws {
        let instrument = Instrument(networks: .init(separator: HarmonicSeparator(network: EvenNetwork()))), plain = Instrument()
        #expect(instrument.renderers == [.worldlineR, .worldlineR11, .classic] && plain.renderers == [.worldlineR, .classic])
        for instrument in [instrument, plain] {
            instrument.setScore(Sample.score)
            instrument.setVoicebank(path: Sample.voicebank.path)
        }
        func audio(_ instrument: Instrument) -> [Float] {
            instrument.waitUntilFinished()
            return instrument.session.mixdown().audio.samples
        }
        #expect(instrument.renderer == .worldlineR && audio(instrument) == Sample.audio)
        instrument.setRenderer(.worldlineR11)
        let r11 = audio(instrument)
        #expect(instrument.renderer == .worldlineR11 && r11 != Sample.audio && r11.contains { $0 != 0 })

        // Where it does not work, the song still plays and stays as it is.
        let state = try instrument.savedState()
        try plain.restore(state)
        #expect(plain.renderer == .worldlineR && audio(plain) == Sample.audio)
        #expect(try Instrument.document(fromSavedState: plain.savedState()).renderer == "WORLDLINE-R1.1")
        instrument.setRenderer(.worldlineR)
        #expect(audio(instrument) == Sample.audio)
        try instrument.restore(state)
        #expect(audio(instrument) == r11)
    }

    @Test func readsSongsWithoutARenderer() throws {
        var document = Instrument.Document()
        document.score = Sample.score
        let state = try Instrument.savedState(of: document)
        #expect(!String(decoding: state, as: UTF8.self).contains("renderer"))
        #expect(try Instrument.document(fromSavedState: state) == document)
        // One that is not made yet.
        document.renderer = "ENUNU"
        let instrument = Instrument()
        try instrument.restore(Instrument.savedState(of: document))
        #expect(instrument.renderer == .worldlineR && instrument.document.renderer == "ENUNU")
    }

    @Test func wavtoolsCanBeChosen() throws {
        let instrument = Instrument()
        instrument.setScore(Sample.score)
        instrument.setVoicebank(path: Sample.voicebank.path)
        func audio() -> [Float] {
            instrument.waitUntilFinished()
            return instrument.session.mixdown().audio.samples
        }
        // Not in use yet.
        instrument.setWavtool(.simple)
        #expect(audio() == Sample.audio)
        instrument.setRenderer(.classic)
        let simple = audio()
        instrument.setWavtool(.coalesce)
        let coalesce = audio()
        let state = try instrument.savedState()
        instrument.setWavtool(.convergence)
        let convergence = audio()
        #expect(Set([Sample.audio, simple, coalesce, convergence]).count == 4)
        try instrument.restore(state)
        #expect(instrument.wavtool == .coalesce && audio() == coalesce)

        var document = instrument.document
        document.wavtool = "moresampler"
        instrument.open(document)
        #expect(instrument.wavtool == .convergence && instrument.document.wavtool == "moresampler" && audio() == convergence)
    }

    /// A tone for each note.
    private final class Tone: Resampler {
        func resample(_ item: ResamplerItem) -> [Float] {
            (0..<Int(item.length * 44.1)).map { 0.3 * sin(Float($0) * 0.05) }
        }
    }

    @Test func resamplersCanBeChosen() throws {
        let instrument = Instrument(networks: .init(hifisampler: Tone())), plain = Instrument()
        #expect(instrument.resamplers == [.worldline, .hifisampler] && plain.resamplers == [.worldline])
        for instrument in [instrument, plain] {
            instrument.setScore(Sample.score)
            instrument.setVoicebank(path: Sample.voicebank.path)
        }
        func audio(_ instrument: Instrument) -> [Float] {
            instrument.waitUntilFinished()
            return instrument.session.mixdown().audio.samples
        }
        // Not in use yet.
        instrument.setResampler(.hifisampler)
        #expect(audio(instrument) == Sample.audio)
        instrument.setRenderer(.classic)
        let tones = audio(instrument)
        let state = try instrument.savedState()
        instrument.setResampler(.worldline)
        let worldline = audio(instrument)
        #expect(Set([Sample.audio, tones, worldline]).count == 3)

        // Where there is none, the song still plays and stays as it is.
        try plain.restore(state)
        #expect(plain.renderer == .classic && plain.resampler == .worldline && audio(plain) == worldline)
        #expect(plain.document.resampler == "hifisampler")
        try instrument.restore(state)
        #expect(audio(instrument) == tones)
    }

    @Test func readsEarlierVersions() throws {
        var document = Instrument.Document()
        document.score = Sample.score
        document.score.defaultExpressions[.breath] = 20
        let state = String(decoding: try Instrument.savedState(of: document), as: UTF8.self)
        // The song's voice color came with version 3.
        let old = state.replacingOccurrences(of: #""version":3"#, with: #""version":1"#)
            .replacing(/"voiceColor":"",|,"voiceColor":""/, with: "")
        #expect(old.contains(#""version":1"#) && !old.contains("voiceColor"))
        #expect(try Instrument.document(fromSavedState: Data(old.utf8)) == document)
    }

    /// The window and the audio thread at the same time. Mostly for the thread sanitizer.
    @Test func changesWhilePlaying() async throws {
        let host = Host()
        let instrument = host.instrument
        nonisolated(unsafe) let pointer = host.pointer
        auh_set_transport(pointer, true, 0, 120)
        let audio = Task.detached {
            var output = [Float](repeating: 0, count: 512)
            var isFine = true
            while !Task.isCancelled {
                isFine = auh_render(pointer, &output, 512) && isFine
                try? await Task.sleep(for: .microseconds(300))
            }
            return isFine
        }
        for i in 0..<20 {
            if i % 4 == 0 { instrument.setVoicebank(path: Sample.voicebank.path) }
            instrument.setScore(i % 3 == 0 ? Score() : Sample.score)
            instrument.setUsesLyricsAsAliases(i % 5 == 0)
            #expect(host.restore(host.state))
            #expect(auh_reset_callbacks(pointer))
            try await Task.sleep(for: .milliseconds(5))
        }
        audio.cancel()
        #expect(await audio.value)
    }
}
