#if canImport(SwiftUI)
import AutauCore
import CRenderKernel
import Foundation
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
public final class EditorModel: ObservableObject {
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

    public let instrument: Instrument
    let player: (any EditorPlayer)?
    @Published public private(set) var document: Instrument.Document
    @Published private(set) var status = Status()
    @Published public var message = ""
    /// Where playing starts, in seconds from the start of the song. Hosts have their own.
    @Published var cursor = 0.0
    @Published var settings = EditorSettings()
    /// Indices of notes in what `content` shows.
    @Published private(set) var selection: IndexSet = []
    /// What a drag would do if it ended now.
    @Published private(set) var preview: EditorContent?
    /// The note whose lyric is being typed.
    @Published private(set) var lyricIndex: Int?
    /// What was typed so far. The note keeps its lyric while this is empty.
    @Published var lyric = ""
    /// Copied notes, from tick 0 on.
    @Published private(set) var clipboard: [Note] = []
    private(set) var timeAxis: TimeAxis
    /// Those of `content`.
    private(set) var pitchLines: [PitchLine]
    /// Goes up with each song that is opened here.
    @Published private(set) var openedSongs = 0

    /// - Parameter player: where no host plays the song.
    public init(instrument: Instrument, player: (any EditorPlayer)? = nil) {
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
            selection = IndexSet(selection.filter { $0 < document.score.notes.count })
            if let index = lyricIndex, index >= document.score.notes.count { lyricIndex = nil }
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

    public func edit(_ body: (inout Score) -> Void) {
        instrument.editScore(body)
        refresh()
    }

    // MARK: Notes

    /// What to show: the song, or what a drag makes of it.
    var content: EditorContent { preview ?? EditorContent(score: document.score, selection: selection) }

    private func apply(_ content: EditorContent) {
        edit { $0 = content.score }
        selection = content.selection
    }

    /// Changes notes in one step for undoing.
    func change(_ body: (inout EditorContent) -> Void) {
        endLyric()
        var content = content
        body(&content)
        apply(content)
    }

    func tap(at point: CGPoint, layout: PianoRollLayout) {
        endLyric()
        switch content.tapped(at: point, layout: layout, settings: settings) {
        case .content(let content): apply(content)
        case .editLyric(let index): beginLyric(at: index)
        }
    }

    func show(_ content: EditorContent?) {
        let old = self.content.score
        preview = content
        if self.content.score != old {
            pitchLines = PitchLine.lines(of: self.content.score)
        }
    }

    func endDrag(_ content: EditorContent) {
        apply(content)
        show(nil)
    }

    func copy() { clipboard = content.copied }

    /// At the cursor, or at the host's position.
    func paste() {
        let tick = settings.step.rounded(Double(timeAxis.tick(atMilliseconds: playhead * 1000)))
        change { $0.paste(clipboard, at: max(0, tick)) }
    }

    func selectAll() { selection = IndexSet(document.score.notes.indices) }

    // MARK: Lyrics

    func beginLyric(at index: Int) {
        guard document.score.notes.indices.contains(index) else { return }
        selection = [index]
        lyric = ""
        lyricIndex = index
    }

    /// Keeps what was typed.
    func endLyric() {
        guard lyricIndex != nil else { return }
        _ = commitLyric()
        lyricIndex = nil
    }

    /// Keeps what was typed and goes on with the next note.
    func submitLyric() {
        guard let last = commitLyric(), last + 1 < document.score.notes.count else {
            lyricIndex = nil
            return
        }
        beginLyric(at: last + 1)
    }

    private func commitLyric() -> Int? {
        guard let index = lyricIndex, document.score.notes.indices.contains(index) else { return nil }
        var content = content
        guard let last = content.setLyric(lyric, ofNoteAt: index, isAlias: document.usesLyricsAsAliases) else { return index }
        apply(content)
        return last
    }

    func undo() {
        lyricIndex = nil
        instrument.undo()
        refresh()
    }

    func redo() {
        lyricIndex = nil
        instrument.redo()
        refresh()
    }

    public func openVoicebank(_ url: URL) {
        keepAccess(to: url)
        instrument.setVoicebank(path: url.path)
        refresh()
    }

    public func openSong(_ url: URL) {
        keepAccess(to: url)
        do {
            let parts = try SongFile.load(contentsOf: url)
            prepareForSong()
            instrument.setScore(parts[0])
            openedSongs += 1
            message = parts.count == 1 ? "" : "\(parts.count) パートのうち、最初の「\(parts[0].name)」を読み込みました。"
        } catch {
            message = "\(url.lastPathComponent) を読めません: \(error)"
        }
        refresh()
    }

    /// Before another song takes the place of this one.
    private func prepareForSong() {
        stop()
        cursor = 0
        preview = nil
        lyricIndex = nil
        selection = []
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
