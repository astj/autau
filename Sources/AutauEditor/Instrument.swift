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
        /// The name OpenUtau has for what puts the phonemes of CLASSIC together; nil for the usual one. Kept like the
        /// renderer, also while another renderer is in use.
        public var wavtool: String?
        public var score = Score()
        /// Where the host has the start of the song, in quarter notes.
        public var startBeat = 0.0

        public init() {}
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
    private let separator: HarmonicSeparator?
    private var documentStorage = Document()
    private var unreadStorage: UnreadState?
    private var voicebankStorage = VoicebankState.none
    /// Reading a voicebank takes a while.
    private let loading = DispatchQueue(label: "autau.voicebank", qos: .userInitiated)
    /// Scores to go back to, the last one first to come, and those gone back from. Not saved.
    private var undoStack: [Score] = []
    private var redoStack: [Score] = []
    private static let undoLimit = 200
    /// Counts the times a voicebank was asked for; only the last one matters.
    private var loadNumber = 0

    /// - Parameters:
    ///   - separator: what WORLDLINE-R1.1 needs; without one it cannot be chosen.
    ///   - onChange: called after changes that did not come from `restore`, on the thread that made them.
    public init(separator: HarmonicSeparator? = nil, onChange: (@Sendable () -> Void)? = nil) {
        self.separator = separator
        self.onChange = onChange
    }

    /// Those that work here.
    public var renderers: [RendererName] { RendererName.allCases.filter { engine(for: $0, wavtool: .usual) != nil } }

    /// The one in use, which is the usual one when what the document asks for does not work here.
    public var renderer: RendererName { renderer(of: document) }

    /// What CLASSIC uses, or would use.
    public var wavtool: Renderer.Wavtool { wavtool(of: document) }

    private func wavtool(of document: Document) -> Renderer.Wavtool { document.wavtool.flatMap(Renderer.Wavtool.init) ?? .usual }

    private func renderer(of document: Document) -> RendererName {
        document.renderer.flatMap(RendererName.init).flatMap { engine(for: $0, wavtool: .usual) == nil ? nil : $0 } ?? .usual
    }

    private func engine(for renderer: RendererName, wavtool: Renderer.Wavtool) -> Renderer.Engine? {
        switch renderer {
        case .worldlineR: .worldlineR
        case .worldlineR11: separator.map { .worldlineR11($0) }
        case .classic: .classic(wavtool: wavtool)
        }
    }

    private func engine(of document: Document) -> Renderer.Engine {
        engine(for: renderer(of: document), wavtool: wavtool(of: document)) ?? .worldlineR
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

    public func setWavtool(_ wavtool: Renderer.Wavtool) {
        change { $0.wavtool = wavtool.rawValue }
    }

    public func setScore(_ score: Score) {
        editScore { $0 = score }
    }

    /// Changes the score in a way that can be undone.
    public func editScore(_ body: (inout Score) -> Void) {
        change { document in
            let old = document.score
            body(&document.score)
            if document.score != old {
                undoStack.append(old)
                undoStack.removeFirst(max(0, undoStack.count - Self.undoLimit))
                redoStack = []
            }
        }
    }

    public var canUndo: Bool { lock.withLock { !undoStack.isEmpty } }
    public var canRedo: Bool { lock.withLock { !redoStack.isEmpty } }

    public func undo() {
        change { document in
            guard let score = undoStack.popLast() else { return }
            redoStack.append(document.score)
            document.score = score
        }
    }

    public func redo() {
        change { document in
            guard let score = redoStack.popLast() else { return }
            undoStack.append(document.score)
            document.score = score
        }
    }

    /// Not a step to undo, and undoing keeps it.
    public func rename(_ name: String) {
        change { document in
            let old = document.score.name
            document.score.name = name
            for i in undoStack.indices where undoStack[i].name == old { undoStack[i].name = name }
            for i in redoStack.indices where redoStack[i].name == old { redoStack[i].name = name }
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
        /// 2 has tension, breathiness and voicing among the expressions.
        static let currentVersion = 2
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
