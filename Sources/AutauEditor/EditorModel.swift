#if canImport(SwiftUI)
import AutauCore
import CRenderKernel
import SwiftUI

/// Plays the song where no host does.
@MainActor
public protocol EditorPlayer: AnyObject {
    /// From a position in seconds from the start of the song.
    func play(_ instrument: Instrument, from seconds: Double)
    func stop()
}

/// What the window shows of an `Instrument`, which hosts and background threads change too.
@MainActor
final class EditorModel: ObservableObject {
    struct Status: Equatable {
        var voicebank = "なし"
        var isVoicebankMissing = false
        var phraseCount = 0
        var finishedCount = 0
        /// By index of the note.
        var problems: [Int: RenderProblem.Kind] = [:]
        var error: String?
        var isPlaying = false
        var isTempoWrong = false
        var canUndo = false
        var canRedo = false
    }

    let instrument: Instrument
    let player: (any EditorPlayer)?
    @Published private(set) var document: Instrument.Document
    @Published private(set) var status = Status()
    @Published var message = ""
    /// Where playing starts, in seconds from the start of the song. Hosts have their own.
    @Published var cursor = 0.0
    private(set) var timeAxis: TimeAxis
    private(set) var pitchLines: [PitchLine]
    /// Goes up with each song that is opened here.
    @Published private(set) var openedSongs = 0

    init(instrument: Instrument, player: (any EditorPlayer)?) {
        self.instrument = instrument
        self.player = player
        let document = instrument.document
        timeAxis = TimeAxis(tempos: document.score.tempos)
        pitchLines = PitchLine.lines(of: document.score)
        self.document = document
        refresh()
    }

    /// In seconds from the start of the song.
    var playhead: Double {
        let kernel = instrument.session.kernel.status
        return player == nil || kernel.is_playing ? kernel.seconds : cursor
    }

    /// Looks for changes; call it a few times a second.
    func refresh() {
        let document = instrument.document
        if document != self.document {
            let changesTempo = document.score.tempos != self.document.score.tempos
            if changesTempo {
                timeAxis = TimeAxis(tempos: document.score.tempos)
            }
            if document.score != self.document.score {
                pitchLines = PitchLine.lines(of: document.score)
            }
            self.document = document
            // The player goes by the tempos it was started with.
            if changesTempo, status.isPlaying { player?.play(instrument, from: playhead) }
        }
        let session = instrument.session.status
        let kernel = instrument.session.kernel.status
        var status = Status()
        switch instrument.voicebank {
        case .none: status.isVoicebankMissing = true
        case .loading: status.voicebank = "読み込み中…"
        case .loaded(let voicebank): status.voicebank = voicebank.name
        case .failed(let error):
            status.voicebank = "読めません"
            status.isVoicebankMissing = true
            status.error = "音源 \(document.voicebankPath ?? "") を読めません: \(error)"
        }
        status.phraseCount = session.phraseCount
        status.finishedCount = session.finishedCount
        status.problems = Dictionary(session.problems.map { ($0.noteIndex, $0.kind) }) { first, _ in first }
        if let error = session.errors.first {
            status.error = "\(session.errors.count) フレーズの合成に失敗しました: \(error)"
        }
        status.isPlaying = kernel.is_playing
        status.isTempoWrong = kernel.is_tempo_wrong
        status.canUndo = instrument.canUndo
        status.canRedo = instrument.canRedo
        if status != self.status { self.status = status }
        if status.isPlaying, player != nil, kernel.seconds > songEnd + 0.5 { player?.stop() }
    }

    private var songEnd: Double { timeAxis.milliseconds(atTick: PianoRollLayout.end(of: document.score)) / 1000 }

    func togglePlaying() {
        if status.isPlaying {
            stop()
        } else {
            player?.play(instrument, from: cursor)
        }
    }

    /// The kernel takes a moment to notice; until then nothing here may start the player again.
    private func stop() {
        player?.stop()
        status.isPlaying = false
    }

    /// Goes on from there when playing.
    func moveCursor(to seconds: Double) {
        cursor = max(0, seconds)
        if status.isPlaying { player?.play(instrument, from: cursor) }
    }

    func edit(_ body: (inout Score) -> Void) {
        instrument.editScore(body)
        refresh()
    }

    func undo() {
        instrument.undo()
        refresh()
    }

    func redo() {
        instrument.redo()
        refresh()
    }

    func openVoicebank(_ url: URL) {
        keepAccess(to: url)
        instrument.setVoicebank(path: url.path)
        refresh()
    }

    func openSong(_ url: URL) {
        keepAccess(to: url)
        do {
            let parts = try SongFile.load(contentsOf: url)
            stop()
            cursor = 0
            instrument.setScore(parts[0])
            openedSongs += 1
            message = parts.count == 1 ? "" : "\(parts.count) パートのうち、最初の「\(parts[0].name)」を読み込みました。"
        } catch {
            message = "\(url.lastPathComponent) を読めません: \(error)"
        }
        refresh()
    }

    /// On an iPad, files that were picked are out of reach without this. Voicebanks are read from all the time, so it
    /// is never given back.
    private func keepAccess(to url: URL) {
        #if os(iOS)
        _ = url.startAccessingSecurityScopedResource()
        #endif
    }
}
#endif
