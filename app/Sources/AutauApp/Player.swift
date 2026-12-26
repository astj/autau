import AutauCore
import AutauEditor
import AVFAudio
import CPlayer
import CRenderKernel

/// Plays an instrument through the speaker. As long as the app.
@MainActor
final class Player: EditorPlayer {
    private let pointer: OpaquePointer?

    init(instrument: Instrument) {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        pointer = aap_create(instrument.session.kernel.pointer, Double(Renderer.sampleRate))
    }

    func play(_ instrument: Instrument, from seconds: Double, until end: Double?, loopStart: Double?) {
        guard let pointer else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        let document = instrument.document
        let tempos = TimeAxis(tempos: document.score.tempos).tempoStarts.map {
            ark_tempo(tick: Double($0.tick), seconds: $0.ms / 1000, seconds_per_tick: $0.msPerTick / 1000)
        }
        if !aap_play(pointer, seconds, end ?? .infinity, loopStart ?? -1, document.startBeat, tempos, Int32(tempos.count)) {
            print("cannot play")
        }
    }

    func stop() {
        if let pointer { aap_stop(pointer) }
    }

    func wake() {
        guard let pointer else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        if !aap_wake(pointer) { print("cannot wake") }
    }

    func setMetronome(_ isOn: Bool) {
        if let pointer { aap_set_metronome(pointer, isOn) }
    }
}
