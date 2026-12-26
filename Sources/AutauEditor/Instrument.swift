import AutauCore
import Foundation

/// One instance of the plugin: the song and voicebank it was given, and the session that plays them. Knows nothing of
/// hosts or windows. Safe to use from several threads.
public final class Instrument: @unchecked Sendable {
    /// What a project saves.
    public struct Document: Codable, Equatable, Sendable {
        /// The folder of the voicebank. Kept even when it cannot be read, as it may be back the next time.
        public var voicebankPath: String?
        /// Whether lyrics are aliases of the voicebank as they are, instead of Japanese to be fitted to it.
        public var usesLyricsAsAliases = false
        /// The name OpenUtau has for what makes the sound; nil for the usual one. Kept even when there is no such
        /// renderer here, as there may be one where the song is opened next.
        public var renderer: String?
        /// The names OpenUtau has for what makes the phonemes of CLASSIC, and for what puts them together; nil for the
        /// usual ones. Kept like the renderer, also while another renderer is in use.
        public var resampler: String?
        public var wavtool: String?
        public var score = Score()
        /// Where the host has the start of the song, in quarter notes.
        public var startBeat = 0.0

        public init() {}

        /// All of it, also what is not set.
        fileprivate var singing: SongFile.Singing {
            get { .init(renderer: renderer, resampler: resampler, wavtool: wavtool, usesLyricsAsAliases: usesLyricsAsAliases) }
            set {
                (renderer, resampler, wavtool) = (newValue.renderer, newValue.resampler, newValue.wavtool)
                usesLyricsAsAliases = newValue.usesLyricsAsAliases ?? usesLyricsAsAliases
            }
        }

        /// Goes by what a file says, and leaves the rest as it is.
        public mutating func take(_ singing: SongFile.Singing) {
            renderer = singing.renderer ?? renderer
            resampler = singing.resampler ?? resampler
            wavtool = singing.wavtool ?? wavtool
            usesLyricsAsAliases = singing.usesLyricsAsAliases ?? usesLyricsAsAliases
        }
    }

    /// What can make the sound, by OpenUtau's names and in its order.
    public enum RendererName: String, CaseIterable, Sendable {
        case worldlineR = "WORLDLINE-R"
        case worldlineR11 = "WORLDLINE-R1.1"
        case classic = "CLASSIC"

        public static let usual = worldlineR

        /// What notes can be given that changes how they sound.
        var expressions: [NoteExpression] {
            switch self {
            case .worldlineR, .worldlineR11: [.volume, .velocity, .modulation, .gender, .breath]
            case .classic: [.volume, .velocity, .attack, .decay, .gender, .tension, .breathiness, .voicing]
            }
        }

        /// What can be drawn that changes the sound.
        /// - Parameter resampler: what CLASSIC uses.
        func curves(resampler: ResamplerName) -> [CurveExpression] {
            CurveExpression.allCases.filter { $0 != .growl || (self == .classic && resampler == .hifisampler) }
        }
    }

    /// What can make the phonemes of CLASSIC, by OpenUtau's names and in its order.
    public enum ResamplerName: String, CaseIterable, Sendable {
        case worldline
        case hifisampler

        public static let usual = worldline
    }

    /// What some of them need, and not every build has.
    public struct Networks: Sendable {
        /// For WORLDLINE-R1.1.
        public var separator: HarmonicSeparator?
        public var hifisampler: (any Resampler)?

        public init(separator: HarmonicSeparator? = nil, hifisampler: (any Resampler)? = nil) {
            self.separator = separator
            self.hifisampler = hifisampler
        }
    }

    public enum VoicebankState: Sendable {
        case none
        case loading
        case loaded(Voicebank)
        case failed(String)
    }

    public let session = RenderSession()
    private let lock = NSLock()
    private let onChange: (@Sendable () -> Void)?
    private let networks: Networks
    private var documentStorage = Document()
    private var unreadStorage: UnreadState?
    private var voicebankStorage = VoicebankState.none
    /// Reading a voicebank takes a while.
    private let loading = DispatchQueue(label: "autau.voicebank", qos: .userInitiated)
    /// Scores to go back to, the last one first to come, and those gone back from. Not saved.
    private var undoStack: [Step] = []
    private var redoStack: [Step] = []

    private struct Step {
        var score: Score
        /// How the song was sung, where another one took its place. Choosing that by hand is not a step.
        var singing: SongFile.Singing?
        /// The notes that were selected then, by index.
        var selection: IndexSet = []
    }
    private static let undoLimit = 200
    /// Counts the times a voicebank was asked for; only the last one matters.
    private var loadNumber = 0

    /// - Parameters:
    ///   - networks: what is not there cannot be chosen.
    ///   - onChange: called after changes that did not come from `restore`, on the thread that made them.
    public init(networks: Networks = .init(), onChange: (@Sendable () -> Void)? = nil) {
        self.networks = networks
        self.onChange = onChange
    }

    /// Those that work here.
    public var renderers: [RendererName] { RendererName.allCases.filter { $0 != .worldlineR11 || networks.separator != nil } }
    public var resamplers: [ResamplerName] { ResamplerName.allCases.filter { $0 != .hifisampler || networks.hifisampler != nil } }

    /// The one in use, which is the usual one when what the document asks for does not work here.
    public var renderer: RendererName { renderer(of: document) }
    /// What CLASSIC uses, or would use.
    public var resampler: ResamplerName { resampler(of: document) }
    public var wavtool: Renderer.Wavtool { wavtool(of: document) }

    private func renderer(of document: Document) -> RendererName {
        document.renderer.flatMap(RendererName.init).flatMap { renderers.contains($0) ? $0 : nil } ?? .usual
    }

    private func resampler(of document: Document) -> ResamplerName {
        document.resampler.flatMap(ResamplerName.init).flatMap { resamplers.contains($0) ? $0 : nil } ?? .usual
    }

    private func wavtool(of document: Document) -> Renderer.Wavtool { document.wavtool.flatMap(Renderer.Wavtool.init) ?? .usual }

    private func engine(of document: Document) -> Renderer.Engine {
        switch renderer(of: document) {
        case .worldlineR: .worldlineR
        case .worldlineR11: networks.separator.map { .worldlineR11($0) } ?? .worldlineR
        case .classic: .classic(resampler: resampler(of: document) == .hifisampler ? networks.hifisampler : nil, wavtool: wavtool(of: document))
        }
    }

    public var document: Document { lock.withLock { documentStorage } }
    public var voicebank: VoicebankState { lock.withLock { voicebankStorage } }
    /// What `restore(keepingUnread:)` could not read, until something is changed.
    public var unread: UnreadState? { lock.withLock { unreadStorage } }

    /// Waits until everything asked for so far can be played.
    public func waitUntilFinished() {
        loading.sync {}
        session.waitUntilFinished()
    }

    // MARK: Changes

    /// Also reads the voicebank again when it is the same.
    public func setVoicebank(path: String?) {
        change(reloadsVoicebank: true) { $0.voicebankPath = path }
    }

    public func setUsesLyricsAsAliases(_ value: Bool) {
        change { $0.usesLyricsAsAliases = value }
    }

    public func setRenderer(_ renderer: RendererName) {
        change { $0.renderer = renderer.rawValue }
    }

    public func setResampler(_ resampler: ResamplerName) {
        change { $0.resampler = resampler.rawValue }
    }

    public func setWavtool(_ wavtool: Renderer.Wavtool) {
        change { $0.wavtool = wavtool.rawValue }
    }

    public func setScore(_ score: Score) {
        editScore { $0 = score }
    }

    /// Another song in place of this one, with how it is to be sung. One step to undo.
    /// - Parameter selection: the notes that are selected, for coming back.
    public func setSong(_ score: Score, singing: SongFile.Singing, selection: IndexSet = []) {
        change { document in
            push(Step(score: document.score, singing: document.singing, selection: selection))
            document.score = score
            document.take(singing)
        }
    }

    /// With the lock held.
    private func push(_ step: Step) {
        undoStack.append(step)
        undoStack.removeFirst(max(0, undoStack.count - Self.undoLimit))
        redoStack = []
    }

    /// With the lock held. Goes to the last step of a stack, and leaves the way back on the other one. Gives the notes
    /// that were selected there.
    private func go(to stack: inout [Step], from other: inout [Step], _ document: inout Document, selection: IndexSet) -> IndexSet {
        guard let step = stack.popLast() else { return selection }
        other.append(Step(score: document.score, singing: step.singing.map { _ in document.singing }, selection: selection))
        document.score = step.score
        if let singing = step.singing { document.singing = singing }
        return step.selection
    }

    /// Changes the score in a way that can be undone.
    /// - Parameter selection: the notes that are selected before, for coming back.
    public func editScore(selection: IndexSet = [], _ body: (inout Score) -> Void) {
        change { document in
            let old = document.score
            body(&document.score)
            if document.score != old { push(Step(score: old, selection: selection)) }
        }
    }

    public var canUndo: Bool { lock.withLock { !undoStack.isEmpty } }
    public var canRedo: Bool { lock.withLock { !redoStack.isEmpty } }

    /// - Parameter selection: the notes that are selected now.
    /// - Returns: those that were selected in the score that comes back.
    @discardableResult
    public func undo(selection: IndexSet = []) -> IndexSet {
        var selection = selection
        change { selection = go(to: &undoStack, from: &redoStack, &$0, selection: selection) }
        return selection
    }

    @discardableResult
    public func redo(selection: IndexSet = []) -> IndexSet {
        var selection = selection
        change { selection = go(to: &redoStack, from: &undoStack, &$0, selection: selection) }
        return selection
    }

    /// Not a step to undo, and undoing keeps it.
    public func rename(_ name: String) {
        change { document in
            let old = document.score.name
            document.score.name = name
            for i in undoStack.indices where undoStack[i].score.name == old { undoStack[i].score.name = name }
            for i in redoStack.indices where redoStack[i].score.name == old { redoStack[i].score.name = name }
        }
    }

    /// Goes on with another song.
    public func open(_ document: Document) {
        change {
            $0 = document
            undoStack = []
            redoStack = []
        }
    }

    public func setStartBeat(_ beat: Double) {
        change { $0.startBeat = beat }
    }

    private func change(reloadsVoicebank: Bool = false, _ body: (inout Document) -> Void) {
        let isChanged = apply(reloadsVoicebank: reloadsVoicebank) { document in
            let old = document
            body(&document)
            if document != old { unreadStorage = nil }
        }
        guard isChanged else { return }
        // Without the lock, as it leads into the host.
        onChange?()
    }

    /// Calls `body` with the lock held. Returns whether there is something new to save.
    @discardableResult
    private func apply(reloadsVoicebank: Bool = false, _ body: (inout Document) -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let old = documentStorage
        body(&documentStorage)
        let document = documentStorage
        if document.score != old.score || document.startBeat != old.startBeat {
            session.setScore(document.score, startBeat: document.startBeat)
        }
        if reloadsVoicebank || document.voicebankPath != old.voicebankPath {
            loadVoicebank()
        } else if document.usesLyricsAsAliases != old.usesLyricsAsAliases || engine(of: document) != engine(of: old),
                  case .loaded(let voicebank) = voicebankStorage {
            startRenderer(voicebank)
        }
        return document != old
    }

    /// With the lock held.
    private func loadVoicebank() {
        loadNumber += 1
        let number = loadNumber
        guard let path = documentStorage.voicebankPath else {
            voicebankStorage = .none
            session.setRenderer(nil)
            return
        }
        voicebankStorage = .loading
        loading.async { [self] in
            guard lock.withLock({ number == loadNumber }) else { return }
            let result = Result { try Voicebank(directory: URL(fileURLWithPath: path, isDirectory: true)) }
            lock.withLock {
                guard number == loadNumber else { return }
                switch result {
                case .success(let voicebank):
                    voicebankStorage = .loaded(voicebank)
                    startRenderer(voicebank)
                case .failure(let error):
                    voicebankStorage = .failed(error.localizedDescription)
                    session.setRenderer(nil)
                }
            }
        }
    }

    /// With the lock held.
    private func startRenderer(_ voicebank: Voicebank) {
        let phonemizer: any Phonemizer = documentStorage.usesLyricsAsAliases ? LyricPhonemizer() : JapanesePhonemizer()
        session.setRenderer(Renderer(voicebank: voicebank, phonemizer: phonemizer, engine: engine(of: documentStorage)))
    }

    // MARK: Saving

    private struct SavedState: Codable {
        /// Goes up when older versions could no longer read the document.
        /// 2 has tension, breathiness and voicing among the expressions, 3 tone shift and alternate, and voice colors.
        static let currentVersion = 3
        var version = currentVersion
        var document: Document
    }

    /// What could not be read stays as it was.
    public func savedState() throws -> Data {
        let (document, unread) = lock.withLock { (documentStorage, unreadStorage) }
        return try unread?.data ?? Self.savedState(of: document)
    }

    public static func savedState(of document: Document) throws -> Data {
        try JSONEncoder().encode(SavedState(document: document))
    }

    public enum RestoreError: Error {
        /// Saved by a later version of the plugin.
        case tooNew
    }

    public static func document(fromSavedState data: Data) throws -> Document {
        struct Header: Codable { var version: Int }
        guard try JSONDecoder().decode(Header.self, from: data).version <= SavedState.currentVersion else {
            throw RestoreError.tooNew
        }
        var document = try JSONDecoder().decode(SavedState.self, from: data).document
        document.score = document.score.limited
        return document
    }

    /// Changes nothing when it throws.
    /// - Parameter resolve: where the voicebank is by now that was at a path.
    public func restore(_ data: Data, resolvingVoicebank resolve: (String) -> String = { $0 }) throws {
        var document = try Self.document(fromSavedState: data)
        document.voicebankPath = document.voicebankPath.map(resolve)
        replace(with: document, unread: nil)
    }

    /// A state that a host asked for, but that could not be read.
    public struct UnreadState: Equatable, Sendable {
        public var data: Data
        /// Whether a later version of the plugin saved it; otherwise it is damaged.
        public var isTooNew: Bool
    }

    /// For hosts that cannot be told of a failure. They take the song for the one in `data` in any case, and save it in
    /// its place, so what cannot be read is kept for saving, with an empty song to look at.
    public func restore(keepingUnread data: Data, resolvingVoicebank resolve: (String) -> String = { $0 }) {
        do {
            try restore(data, resolvingVoicebank: resolve)
        } catch {
            let isTooNew = if case RestoreError.tooNew = error { true } else { false }
            replace(with: Document(), unread: UnreadState(data: data, isTooNew: isTooNew))
        }
    }

    private func replace(with document: Document, unread: UnreadState?) {
        apply {
            $0 = document
            undoStack = []
            redoStack = []
            unreadStorage = unread
        }
    }
}
