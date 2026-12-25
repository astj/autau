import AutauCore
import AutauEditor
import AutauTestKit
import AVFAudio
import CPlayer
import CRenderKernel
import SwiftUI

/// Opens with a made-up voicebank and song. Another song with `-song <name>`, from `SampleSongs`; `-song none` for nothing.
@main
struct AutauApp: App {
    private let instrument = Instrument()
    private let model: EditorModel

    init() {
        model = EditorModel(instrument: instrument, player: Player(instrument: instrument))
        let name = UserDefaults.standard.string(forKey: "song") ?? "kana-cvvc"
        guard let song = (SampleSongs.all + SampleSongs.random).first(where: { $0.name == name }) else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("autau-sample")
        do {
            let voicebank = folder.appendingPathComponent(song.voicebank.rawValue)
            let file = folder.appendingPathComponent(song.name + ".ust")
            try song.voicebank.write(to: voicebank)
            try song.data.write(to: file)
            var score = try SongFile.load(contentsOf: file)[0]
            if score.name.isEmpty { score.name = song.name }
            instrument.setUsesLyricsAsAliases(!song.isJapanese)
            instrument.setVoicebank(path: voicebank.path)
            instrument.setScore(score)
        } catch {
            print("no sample song: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            EditorView(model: model)
        }
    }
}

/// As long as the app.
@MainActor
private final class Player: EditorPlayer {
    private let pointer: OpaquePointer?

    init(instrument: Instrument) {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        pointer = aap_create(instrument.session.kernel.pointer, Double(Renderer.sampleRate))
    }

    func play(_ instrument: Instrument, from seconds: Double) {
        guard let pointer else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        let document = instrument.document
        let tempos = TimeAxis(tempos: document.score.tempos).tempoStarts.map {
            ark_tempo(tick: Double($0.tick), seconds: $0.ms / 1000, seconds_per_tick: $0.msPerTick / 1000)
        }
        if !aap_play(pointer, seconds, document.startBeat, tempos, Int32(tempos.count)) {
            print("cannot play")
        }
    }

    func stop() {
        if let pointer { aap_stop(pointer) }
    }
}
