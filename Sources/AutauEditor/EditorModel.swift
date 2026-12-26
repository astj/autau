#if canImport(SwiftUI)
import AutauCore
import CRenderKernel
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Plays the song where no host does.
@MainActor
public protocol EditorPlayer: AnyObject {
    /// In seconds from the start of the song.
    /// - Parameters:
    ///   - end: where it stops, if it does before `stop`.
    ///   - loopStart: where it goes on from there instead.
    func play(_ instrument: Instrument, from seconds: Double, until end: Double?, loopStart: Double?)
    func stop()
    /// Gets ready for tones that sound while nothing plays.
    func wake()
    func setMetronome(_ isOn: Bool)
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
        /// Indices of the notes that do not sound yet, once that takes a while.
        var unfinishedNotes = IndexSet()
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
        didSet {
            guard settings.tool != oldValue.tool else { return }
            pitchPoint = nil
            isBarHidden = false
        }
    }
    /// In ticks. Without one, looping goes from the start of the song to its end.
    @Published private(set) var loop: Range<Int>?
    @Published private(set) var isLooping = false
    @Published var isMetronomeOn = false {
        didSet { player?.setMetronome(isMetronomeOn) }
    }
    /// Whether notes sound while they are written or moved.
    @Published var isGuideOn = UserDefaults.standard.object(forKey: guideKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(isGuideOn, forKey: Self.guideKey) }
    }
    private static let guideKey = "guideTone"
    /// Whether romaji becomes kana when it is typed, for where no input method reaches the text fields.
    @Published var isRomajiConverted = UserDefaults.standard.bool(forKey: romajiKey) {
        didSet { UserDefaults.standard.set(isRomajiConverted, forKey: Self.romajiKey) }
    }
    private static let romajiKey = "romajiLyrics"
    private var renderingStart: Date?
    private static let noticeableDelay = 0.4
    private var guideTone: Int?
    private var guideEnd: Task<Void, Never>?
    /// What is played in place of the whole song, in ticks.
    private var part: (end: Int, loopStart: Int?)?
    /// Whether the bar for the selected notes would only be in the way, as while writing one after the other.
    @Published private(set) var isBarHidden = false
    /// Whether text is typed somewhere, for which the keys are then.
    @Published var isTyping = false
    /// A note to scroll to. Goes up with each time.
    @Published private(set) var revealed: (note: Int, count: Int) = (0, 0)
    /// The phoneme whose alias is being typed.
    @Published private(set) var aliasPlace: PhonemePlace?
    /// Whether the lyrics of several notes are being typed.
    @Published var isEditingLyrics = false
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
    /// Goes up each time the cursor is moved, for having it in sight.
    @Published private(set) var cursorMoves = 0
    /// The file that this song was read from, and which of its parts it is. Not saved.
    @Published private(set) var file: (url: URL, part: Int)?
    /// The file that `parts` are of.
    private var partsFile: URL?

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
            if changesTempo, status.isPlaying { start(from: playhead) }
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
        // Most edits are rendered at once, where notes would only flicker.
        if session.unfinishedNotes.isEmpty {
            renderingStart = nil
        } else {
            let start = renderingStart ?? Date()
            renderingStart = start
            if start.timeIntervalSinceNow < -Self.noticeableDelay { status.unfinishedNotes = session.unfinishedNotes }
        }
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
        if status.isPlaying, player != nil, part == nil, kernel.seconds > songEnd + 0.5 { player?.stop() }
    }

    private var songEnd: Double { timeAxis.milliseconds(atTick: PianoRollLayout.end(of: document.score)) / 1000 }

    // MARK: Playing

    func togglePlaying() {
        if status.isPlaying {
            stop()
        } else {
            part = nil
            if isLooping {
                let loop = loopRange
                part = (loop.upperBound, loop.lowerBound)
                let tick = timeAxis.tick(atMilliseconds: cursor * 1000)
                if !loop.contains(tick) { return start(from: seconds(atTick: loop.lowerBound)) }
            }
            start(from: cursor)
        }
    }

    /// Only the selected notes and what is between them.
    func playSelection() {
        let notes = selection.filter(document.score.notes.indices.contains).map { document.score.notes[$0] }
        guard let first = notes.first, let end = notes.map(\.end).max() else { return }
        let begin = max(0, first.position)
        part = (max(end, begin), isLooping ? begin : nil)
        start(from: seconds(atTick: begin))
    }

    private func start(from seconds: Double) {
        player?.play(instrument, from: seconds, until: part.map { self.seconds(atTick: $0.end) }, loopStart: part?.loopStart.map(self.seconds))
    }

    private func seconds(atTick tick: Int) -> Double { timeAxis.milliseconds(atTick: tick) / 1000 }

    /// The kernel takes a moment to notice; until then nothing here may start the player again.
    private func stop() {
        player?.stop()
        status.isPlaying = false
    }

    /// Goes on from there when playing.
    func moveCursor(to seconds: Double) {
        cursor = max(0, seconds)
        cursorMoves += 1
        guard status.isPlaying else { return }
        // Beyond the end of a part there is only the rest of the song.
        if let end = part?.end, cursor >= self.seconds(atTick: end) { part = nil }
        start(from: cursor)
    }

    func moveCursor(bySteps steps: Int) {
        let step = settings.gridStep.rawValue
        moveCursor(to: seconds(atTick: max(0, settings.gridStep.rounded(Double(cursorTick)) + steps * step)))
    }

    func moveCursor(toNextBar isNext: Bool) {
        let tick = max(0, timeAxis.tick(atMilliseconds: playhead * 1000)), end = PianoRollLayout.end(of: document.score)
        moveCursor(to: seconds(atTick: PianoRollLayout.bar(nextTo: tick, isNext: isNext, end: end, isPlaying: status.isPlaying)))
    }

    /// What looping goes round: what was chosen, or the whole song up to the end of its last bar.
    private var loopRange: Range<Int> {
        if let loop { return loop }
        let bar = PianoRollLayout.quartersPerBar * TimeAxis.ticksPerQuarter
        return 0..<max(1, (PianoRollLayout.end(of: document.score) + bar - 1) / bar) * bar
    }

    func setLooping(_ isOn: Bool) {
        isLooping = isOn
        updatePart()
    }

    /// Choosing a range is for looping it.
    func setLoop(_ range: Range<Int>?) {
        loop = range.flatMap { $0.isEmpty ? nil : $0 }
        isLooping = loop != nil
        updatePart()
    }

    private func updatePart() {
        guard status.isPlaying else { return }
        part = isLooping ? (loopRange.upperBound, loopRange.lowerBound) : nil
        let tick = timeAxis.tick(atMilliseconds: playhead * 1000)
        start(from: isLooping && !loopRange.contains(tick) ? seconds(atTick: loopRange.lowerBound) : playhead)
    }

    // MARK: Guide tones

    /// - Parameter seconds: nil until `endGuide`.
    func guide(_ tone: Int, for seconds: Double? = nil) {
        guideEnd?.cancel()
        guideTone = tone
        player?.wake()
        instrument.session.kernel.setGuide(frequency: 440 * pow(2, Double(tone - 69) / 12))
        guard let seconds else { return }
        guideEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.endGuide() }
        }
    }

    func endGuide() {
        guard guideTone != nil else { return }
        guideTone = nil
        guideEnd?.cancel()
        instrument.session.kernel.setGuide(frequency: 0)
    }

    /// For notes that are touched. The song is enough while it plays.
    private func guideNote(_ tone: Int?, for seconds: Double? = nil) {
        guard isGuideOn, !status.isPlaying, let tone, PianoRollLayout.tones.contains(tone), seconds != nil || tone != guideTone else { return }
        guide(tone, for: seconds)
    }

    // MARK: Changes

    public func edit(_ body: (inout Score) -> Void) {
        instrument.editScore(selection: selection, body)
        refresh()
    }

    func setRenderer(_ renderer: Instrument.RendererName) {
        guard document.renderer ?? Instrument.RendererName.usual.rawValue != renderer.rawValue else { return }
        instrument.setRenderer(renderer)
        refresh()
    }

    func setUsesLyricsAsAliases(_ uses: Bool) {
        guard document.usesLyricsAsAliases != uses else { return }
        instrument.setUsesLyricsAsAliases(uses)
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

    /// With the tempo that is there already, to be changed then.
    func addTempo(at tick: Int) {
        let bpm = document.score.tempos.last { $0.position <= tick }?.bpm ?? 120
        edit { $0.setTempo(bpm, at: tick) }
    }

    // MARK: Notes

    /// What to show: the song, or what a drag makes of it.
    var content: EditorContent { preview ?? EditorContent(score: document.score, selection: selection, pitchPoint: pitchPoint) }

    private func apply(_ content: EditorContent) {
        isBarHidden = settings.tool == .draw && content.score.notes.count > document.score.notes.count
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

    /// - Parameter isLong: only selects, where a short tap may do more.
    func tap(at point: CGPoint, layout: PianoRollLayout, isLong: Bool = false, change: SelectionChange = .replace) {
        endLyric()
        switch settings.tool {
        case .pitchPoint: return apply(content.tappedPitch(at: point, layout: layout, timeAxis: timeAxis))
        case .drawPitch: return
        case .select, .draw: break
        }
        switch content.tapped(at: point, layout: layout, settings: settings, change: change) {
        case .content(let content):
            apply(content)
            guideNote(content.singleNote.map { content.score.notes[$0].tone }, for: 0.25)
        case .editLyric(let index): if !isLong { beginLyric(at: index) }
        }
    }

    func beginDrag(at point: CGPoint, layout: PianoRollLayout, change: SelectionChange = .replace) -> (any EditorDrag)? {
        endLyric()
        switch settings.tool {
        case .pitchPoint: return PitchPointDrag(from: point, content: content, layout: layout, timeAxis: timeAxis)
        case .drawPitch: return PitchStroke(from: point, content: content, layout: layout, settings: settings, change: change)
        case .select, .draw:
            if hasVibratoHandles, let drag = VibratoDrag(from: point, content: content, layout: layout) { return drag }
            let drag = NoteDrag(from: point, content: content, layout: layout, settings: settings, change: change)
            // So that undoing the drag leaves the note selected.
            selection = drag.selection
            return drag
        }
    }

    /// Selects with a rectangle, whatever is where it begins.
    func beginRange(at point: CGPoint, layout: PianoRollLayout) -> (any EditorDrag)? {
        endLyric()
        return NoteDrag(rangeFrom: point, content: content, layout: layout, settings: settings)
    }

    /// For what a drag has hold of, on its way.
    func hear(_ drag: any EditorDrag, at point: CGPoint) { guideNote((drag as? NoteDrag)?.tone(at: point)) }

    /// Below the selected note.
    var hasVibratoHandles: Bool { settings.tool == .select && settings.isVibratoShown && lyricIndex == nil }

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

    // MARK: Phonemes and expressions

    var expressions: [CurveExpression] { status.renderer.curves(resampler: status.resampler) }

    /// What the panel shows.
    var expression: CurveExpression { expressions.contains(settings.expression) ? settings.expression : .dynamics }

    func beginPhonemeDrag(at point: CGPoint, layout: LaneLayout) -> PhonemeDrag? {
        endLyric()
        return PhonemeDrag(from: point, content: content, places: status.phonemes, layout: layout)
    }

    func beginStroke(at point: CGPoint, layout: LaneLayout, change: SelectionChange = .replace) -> LaneStroke {
        endLyric()
        return LaneStroke(from: point, content: content, expression: expression, layout: layout, pen: settings.curvePen.switched(by: change))
    }

    func tapPhoneme(at point: CGPoint, layout: LaneLayout) {
        endLyric()
        apply(content.tappedPhoneme(at: point, in: status.phonemes, layout: layout))
    }

    /// nil where there is none.
    func phoneme(at point: CGPoint, layout: LaneLayout) -> PhonemePlace? {
        layout.hitPhoneme(at: point, in: status.phonemes).map { status.phonemes[$0] }
    }

    func beginAlias(of place: PhonemePlace) {
        endLyric()
        aliasPlace = place
    }

    /// - Parameter alias: nil to leave it.
    func endAlias(_ alias: String?) {
        guard let place = aliasPlace else { return }
        aliasPlace = nil
        guard let alias, alias != place.alias else { return }
        change { $0.setAlias(alias, of: place) }
    }

    // MARK: Notes that cannot be sung

    /// Goes to the next one after the selected notes, or to the first.
    func showNextProblem() {
        endLyric()
        let indices = status.problems.keys.sorted()
        guard let index = indices.first(where: { $0 > selection.last ?? -1 }) ?? indices.first, document.score.notes.indices.contains(index) else { return }
        // Of the tools, those for notes show what is selected.
        if settings.tool != .draw { settings.tool = .select }
        isBarHidden = false
        pitchPoint = nil
        selection = [index]
        reveal(index)
    }

    /// Of the selected note.
    var problem: String? { preview == nil ? content.singleNote.flatMap { status.problems[$0]?.title } : nil }

    private func reveal(_ note: Int) { revealed = (note, revealed.count + 1) }

    func revealSelection() {
        if let first = selection.first { reveal(first) }
    }

    /// Changes which notes are selected, by keys.
    func select(_ body: (inout EditorContent) -> Void) {
        change(body)
        revealSelection()
        guideNote(content.singleNote.map { document.score.notes[$0].tone }, for: 0.25)
    }

    // MARK: Clipboard

    func copy() { clipboard = content.copied }

    func cut() {
        copy()
        change { $0.deleteSelection() }
    }

    /// With a pitch point selected, not the note that it belongs to.
    func delete() { change { $0.pitchPoint == nil ? $0.deleteSelection() : $0.deletePitchPoint() } }

    var canDelete: Bool { pitchPoint == nil ? !selection.isEmpty : content.canDeletePitchPoint }

    /// At the cursor where that is in a note, or else in the middle.
    func split() { change { $0.splitSelection(at: cursorTick, step: settings.gridStep) } }

    /// At the cursor, or at the host's position.
    func paste() {
        change { $0.paste(clipboard, at: cursorTick) }
    }

    func selectAll() {
        change { $0.selection = IndexSet($0.score.notes.indices) }
    }

    // MARK: Lyrics

    /// In place for one note, and all together for several, or for the whole song when none is selected.
    func editLyrics() {
        if let index = content.singleNote { beginLyric(at: index) } else { isEditingLyrics = !document.score.notes.isEmpty }
    }

    /// The notes that `setLyrics` is for.
    var notesForLyrics: [Int] {
        let selected = selection.filter(document.score.notes.indices.contains)
        return selected.isEmpty ? Array(document.score.notes.indices) : selected
    }

    /// What typed text stands for: kana, where the user wants that for romaji and the voicebank does not have it under that name.
    func lyrics(from text: String) -> String {
        guard isRomajiConverted, let kana = Romaji.kana(text) else { return text }
        guard case .loaded(let voicebank) = instrument.voicebank else { return document.usesLyricsAsAliases ? text : kana }
        func has(_ lyric: String) -> Bool { voicebank.oto(lyric: lyric, tone: 60) != nil }
        // Only what is there can be sung as it is.
        if document.usesLyricsAsAliases { return has(text) || !has(kana) ? text : kana }
        // One in romaji has these.
        return has(text) || ["ka", "- ka", "a ka"].contains(where: has) ? text : kana
    }

    /// The same for several words.
    func syllables(from text: String) -> [String] {
        Score.syllables(of: text.split(whereSeparator: \.isWhitespace).map { lyrics(from: String($0)) }.joined(separator: " "))
    }

    /// One syllable for each note.
    func setLyrics(_ text: String) {
        let notes = notesForLyrics, syllables = syllables(from: text)
        change { content in
            for (index, syllable) in zip(notes, syllables) { content.score.notes[index].setLyric(syllable) }
        }
    }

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
        guard let last = content.setLyric(lyrics(from: lyric.trimmingCharacters(in: .whitespacesAndNewlines)), ofNoteAt: index, isAlias: document.usesLyricsAsAliases) else { return index }
        apply(content)
        return last
    }

    func undo() {
        endLyric()
        come(back: instrument.undo)
    }

    func redo() {
        endLyric()
        come(back: instrument.redo)
    }

    /// The notes that were selected in the score that comes back are so again.
    private func come(back go: (IndexSet) -> IndexSet) {
        aliasPlace = nil
        pitchPoint = nil
        let selection = go(selection)
        refresh()
        self.selection = IndexSet(selection.filter(document.score.notes.indices.contains))
    }

    /// Other notes are at these indices in another song.
    private func forgetPlaces() {
        lyricIndex = nil
        aliasPlace = nil
        selection = []
        pitchPoint = nil
        loop = nil
        isLooping = false
        part = nil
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
        guard let song = read(url) else { return }
        partsFile = url
        singing = song.parts.indices.map(song.singing)
        parts = song.parts
        // Nothing to choose from.
        if parts.count == 1 { openPart(at: 0) }
    }

    /// Takes the song from its file again, which another program may have changed. One step to undo.
    func reloadFile() {
        endLyric()
        guard let file, let song = read(file.url) else { return }
        guard song.parts.indices.contains(file.part) else {
            message = "\(file.url.lastPathComponent) に、開いていたパートがもうありません。"
            return
        }
        stop()
        preview = nil
        let old = selection
        lyricIndex = nil
        aliasPlace = nil
        selection = []
        pitchPoint = nil
        // Where songs are kept, it may have been given another name.
        var score = song.parts[file.part].limited
        score.name = document.score.name
        instrument.setSong(score, singing: song.singing(ofPart: file.part), selection: old)
        refresh()
    }

    private func read(_ url: URL) -> SongFile.Song? {
        do {
            let song = try SongFile.load(contentsOf: url)
            let omissions = SongFile.Omission.allCases.filter(song.omissions.contains).map(\.title)
            message = omissions.isEmpty ? "" : "\(url.lastPathComponent) のうち、\(omissions.joined(separator: "、"))はまだ反映できません。"
            return song
        } catch {
            message = "\(url.lastPathComponent) を読めません: \(error)"
            return nil
        }
    }

    func openPart(at index: Int) {
        guard parts.indices.contains(index) else { return }
        let count = openedSongs
        openPart(parts[index], singing: singing[index])
        // An app may not have been able to keep it.
        if openedSongs != count { file = partsFile.map { ($0, index) } }
    }

    func openPart(_ score: Score, singing: SongFile.Singing = .init()) {
        parts = []
        if let openScore {
            openScore(score, singing)
        } else {
            let selection = selection
            prepareForSong()
            // In order, as what synthesis says about notes goes by their indices.
            instrument.setSong(score.limited, singing: singing, selection: selection)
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
        file = nil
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

private extension RenderProblem.Kind {
    var title: String {
        switch self {
        case .unknownAlias(let alias): "音源に「\(alias)」がありません"
        case .overlappingNote: "前の音符と重なっています"
        case .noDuration: "短すぎて鳴らせません"
        case .unreadableSample(let name): "音源の「\(name)」を読めません"
        case .tooLong: "フレーズが長すぎるか、曲の始めから離れすぎています"
        }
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
