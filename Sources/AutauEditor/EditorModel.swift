#if canImport(SwiftUI)
import AutauCore
import CRenderKernel
import Foundation
import SwiftUI
import UniformTypeIdentifiers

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
        var choices = VoiceChoices()
        var renderer = Instrument.RendererName.usual
        /// The one that the song asks for, when it does not work here.
        var missingRenderer: String?
        var resampler = Instrument.ResamplerName.usual
        var wavtool = Renderer.Wavtool.usual
        /// Like `missingRenderer`, while CLASSIC is in use.
        var missingResampler: String?
        var missingWavtool: String?
        var phraseCount = 0
        var finishedCount = 0
        /// By index of the note.
        var problems: [Int: RenderProblem.Kind] = [:]
        /// Where the sounds of the notes went, when the song was last looked at.
        var phonemes: [PhonemePlace] = []
        var error: String?
        var isPlaying = false
        var isTempoWrong = false
        var canUndo = false
        var canRedo = false
        var unread: Instrument.UnreadState?
        /// The host plays but does not say where it is.
        var isPositionMissing = false
    }

    public let instrument: Instrument
    let player: (any EditorPlayer)?
    @Published public private(set) var document: Instrument.Document
    @Published private(set) var status = Status()
    @Published public var message = ""
    /// Where playing starts, in seconds from the start of the song. Hosts have their own.
    @Published var cursor = 0.0
    @Published var settings = EditorSettings() {
        didSet { if settings.tool != oldValue.tool { pitchPoint = nil } }
    }
    /// Indices of notes in what `content` shows.
    @Published private(set) var selection: IndexSet = []
    @Published private(set) var pitchPoint: PitchPointIndex?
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
    /// Those of a file that was opened, to choose from.
    @Published var parts: [Score] = []
    private var singing: [SongFile.Singing] = []
    /// Takes songs that are read from files, where they should not replace this one.
    public var openScore: ((Score, SongFile.Singing) -> Void)?
    /// What to do about a voicebank that is gone.
    public var voicebankAdvice = ""
    /// What to do about recordings that there is no memory to separate, for WORLDLINE-R1.1 or Hifisampler.
    public var preparationAdvice = ""
    private var lastRetry = Date.distantPast
    /// Asks whether the host leaves out where it plays.
    public var isPositionMissing: (() -> Bool)?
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

    /// The place on the grid next to the cursor, or to the host's position.
    var cursorTick: Int { max(0, settings.step.rounded(Double(timeAxis.tick(atMilliseconds: playhead * 1000)))) }

    /// Looks for changes; call it a few times a second.
    public func refresh() {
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
        case .loaded(let voicebank):
            status.voicebank = voicebank.name
            status.choices = VoiceChoices(voicebank)
        case .failed(let error):
            status.voicebank = "読めません"
            status.isVoicebankMissing = true
            let path = document.voicebankPath ?? "", name = URL(fileURLWithPath: path).lastPathComponent
            status.error = FileManager.default.fileExists(atPath: path) ? "音源「\(name)」を読めません: \(error)"
                : "音源「\(name)」が見つかりません。\(voicebankAdvice)"
        }
        status.renderer = instrument.renderer
        status.missingRenderer = document.renderer.flatMap { $0 == status.renderer.rawValue ? nil : $0 }
        status.resampler = instrument.resampler
        status.wavtool = instrument.wavtool
        if status.renderer == .classic {
            status.missingResampler = document.resampler.flatMap { $0 == status.resampler.rawValue ? nil : $0 }
            status.missingWavtool = document.wavtool.flatMap { $0 == status.wavtool.rawValue ? nil : $0 }
        }
        status.phraseCount = session.phraseCount
        status.finishedCount = session.finishedCount
        status.problems = Dictionary(session.problems.map { ($0.noteIndex, $0.kind) }) { first, _ in first }
        status.phonemes = session.phonemes
        let unprepared = session.errors.count { ($0.underlying as? HarmonicSeparator.Failure) == .notEnoughMemory }
        let unsung = session.errors.count { $0.underlying is ResamplerOutOfMemory }
        if unprepared + unsung > 0 {
            status.error = "メモリ不足で歌えないフレーズがあります（\(unprepared + unsung)）。"
                + (unprepared > 0 ? preparationAdvice : "Resampler を worldline に変えると歌えます。")
            // They may have been prepared elsewhere, or there may be more memory since.
            if session.isFinished, lastRetry.timeIntervalSinceNow < -5 {
                lastRetry = Date()
                instrument.session.retry()
            }
        } else if let error = session.errors.first {
            status.error = "\(session.errors.count) フレーズの合成に失敗しました: \(error)"
        }
        status.isPlaying = kernel.is_playing
        status.isTempoWrong = kernel.is_tempo_wrong
        status.canUndo = instrument.canUndo
        status.canRedo = instrument.canRedo
        status.unread = instrument.unread
        status.isPositionMissing = isPositionMissing?() ?? false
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

    func setRenderer(_ renderer: Instrument.RendererName) {
        guard document.renderer ?? Instrument.RendererName.usual.rawValue != renderer.rawValue else { return }
        instrument.setRenderer(renderer)
        refresh()
    }

    func setResampler(_ resampler: Instrument.ResamplerName) {
        guard document.resampler ?? Instrument.ResamplerName.usual.rawValue != resampler.rawValue else { return }
        instrument.setResampler(resampler)
        refresh()
    }

    func setWavtool(_ wavtool: Renderer.Wavtool) {
        guard document.wavtool ?? Renderer.Wavtool.usual.rawValue != wavtool.rawValue else { return }
        instrument.setWavtool(wavtool)
        refresh()
    }

    // MARK: Notes

    /// What to show: the song, or what a drag makes of it.
    var content: EditorContent { preview ?? EditorContent(score: document.score, selection: selection, pitchPoint: pitchPoint) }

    private func apply(_ content: EditorContent) {
        edit { $0 = content.score }
        selection = content.selection
        pitchPoint = content.pitchPoint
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
        switch settings.tool {
        case .pitchPoint: return apply(content.tappedPitch(at: point, layout: layout, timeAxis: timeAxis))
        case .drawPitch: return
        case .select, .draw, .range: break
        }
        switch content.tapped(at: point, layout: layout, settings: settings) {
        case .content(let content): apply(content)
        case .editLyric(let index): beginLyric(at: index)
        }
    }

    func beginDrag(at point: CGPoint, layout: PianoRollLayout) -> (any EditorDrag)? {
        endLyric()
        return switch settings.tool {
        case .pitchPoint: PitchPointDrag(from: point, content: content, layout: layout, timeAxis: timeAxis)
        case .drawPitch: PitchStroke(from: point, content: content, layout: layout, settings: settings)
        case .select, .draw, .range: NoteDrag(from: point, content: content, layout: layout, settings: settings)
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

    // MARK: Lane

    var lanes: [LaneKind] { status.renderer.lanes(resampler: status.resampler) }

    /// What the lane shows.
    var lane: LaneKind { lanes.contains(settings.lane) ? settings.lane : .phonemes }

    func beginLaneDrag(at point: CGPoint, layout: LaneLayout) -> (any EditorDrag)? {
        endLyric()
        return switch lane {
        case .phonemes: PhonemeDrag(from: point, content: content, places: status.phonemes, layout: layout)
        case .curve(let expression): LaneStroke(from: point, content: content, expression: expression, layout: layout, pen: settings.lanePen)
        }
    }

    func tapLane(at point: CGPoint, layout: LaneLayout) {
        endLyric()
        guard lane == .phonemes else { return }
        apply(content.tappedPhoneme(at: point, in: status.phonemes, layout: layout))
    }

    func doubleTapLane(at point: CGPoint, layout: LaneLayout) {
        guard lane == .phonemes, let index = layout.hitPhoneme(at: point, in: status.phonemes) else { return }
        let place = status.phonemes[index]
        guard content.change(of: place) != nil else { return }
        change { $0.resetPhoneme(place) }
    }

    // MARK: Clipboard

    func copy() { clipboard = content.copied }

    /// At the cursor, or at the host's position.
    func paste() {
        change { $0.paste(clipboard, at: cursorTick) }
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
            if let last = document.score.notes.indices.last { selection = [last] }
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
        forgetPlaces()
        instrument.undo()
        refresh()
    }

    func redo() {
        forgetPlaces()
        instrument.redo()
        refresh()
    }

    /// Other notes may be at these indices afterwards.
    private func forgetPlaces() {
        lyricIndex = nil
        selection = []
        pitchPoint = nil
    }

    /// - Parameter isPicked: by the user, from anywhere.
    public func openVoicebank(_ url: URL, isPicked: Bool = true) {
        if isPicked { keepAccess(to: url) }
        instrument.setVoicebank(path: url.path)
        refresh()
    }

    /// Of the files that `openSong` reads from anywhere.
    public static var songTypes: [UTType] { SongFile.extensions.compactMap { UTType(filenameExtension: $0) } }

    /// Reads a UST, USTX or MIDI file. Asks which part to take when there are several.
    public func openSong(_ url: URL) {
        keepAccess(to: url)
        do {
            let song = try SongFile.load(contentsOf: url)
            message = ""
            if song.parts.count == 1 {
                openPart(song.parts[0], singing: song.singing(ofPart: 0))
            } else {
                singing = song.parts.indices.map(song.singing)
                parts = song.parts
            }
            let omissions = SongFile.Omission.allCases.filter(song.omissions.contains).map(\.title)
            if !omissions.isEmpty {
                message = "\(url.lastPathComponent) のうち、\(omissions.joined(separator: "、"))はまだ反映できません。"
            }
        } catch {
            message = "\(url.lastPathComponent) を読めません: \(error)"
        }
    }

    func openPart(at index: Int) {
        guard parts.indices.contains(index) else { return }
        openPart(parts[index], singing: singing[index])
    }

    func openPart(_ score: Score, singing: SongFile.Singing = .init()) {
        parts = []
        if let openScore {
            openScore(score, singing)
        } else {
            prepareForSong()
            // In order, as what synthesis says about notes goes by their indices.
            instrument.setSinging(singing)
            instrument.setScore(score.limited)
            openedSongs += 1
            refresh()
        }
    }

    /// Goes on with another song, without a way back to this one.
    public func open(_ document: Instrument.Document) {
        prepareForSong()
        instrument.open(document)
        openedSongs += 1
        refresh()
    }

    /// Before another song takes the place of this one.
    private func prepareForSong() {
        stop()
        cursor = 0
        preview = nil
        forgetPlaces()
    }

    /// On an iPad, files that were picked are out of reach without this. Voicebanks are read from all the time, so it
    /// is never given back.
    private func keepAccess(to url: URL) {
        #if os(iOS)
        _ = url.startAccessingSecurityScopedResource()
        #endif
    }
}

private extension SongFile.Omission {
    /// As OpenUtau has them.
    var title: String {
        switch self {
        case .otherCurves: "その他の表情カーブ"
        case .voiceColor: "voice color（CLR）"
        }
    }
}
#endif
