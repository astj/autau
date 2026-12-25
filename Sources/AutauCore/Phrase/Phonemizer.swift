/// Turns lyrics into aliases of a voicebank.
public protocol Phonemizer: Sendable {
    /// The aliases to sing for a note, in order of time.
    func phonemes(for context: PhonemizerContext) -> [PhonemizedAlias]
}

/// A note to find aliases for, with what surrounds it. "+" notes are part of the note they continue.
public struct PhonemizerContext: Sendable {
    public struct Note: Sendable {
        /// Without the hint.
        public var lyric: String
        /// The alias to use, written in brackets after the lyric.
        public var hint: String?
        public var tone: Int
        /// In ticks.
        public var position: Int
        public var duration: Int
        /// How much the velocity stretches consonants; 1 is not at all.
        public var consonantStretch: Double

        public var end: Int { position + duration }
    }

    /// `duration` ends early when the next note starts with a consonant of its own before it.
    public var note: Note
    public var previous: Note?
    public var next: Note?
    /// Whether there is no rest in between.
    public var followsPrevious: Bool
    public var leadsIntoNext: Bool
    public var voicebank: Voicebank
    public var timeAxis: TimeAxis
}

public struct PhonemizedAlias: Hashable, Sendable {
    public var alias: String
    /// Ticks from the start of the note; negative for a consonant before it.
    public var position: Int
    /// Whether this is the note's own sound, which the note's velocity applies to, and not a consonant put around it.
    public var isMain: Bool
    /// Values that go before the note's.
    public var expressions: [NoteExpression: Float]

    public init(alias: String, position: Int = 0, isMain: Bool = true, expressions: [NoteExpression: Float] = [:]) {
        self.alias = alias
        self.position = position
        self.isMain = isMain
        self.expressions = expressions
    }
}

/// Takes the lyric as the alias, as UTAU itself does. UST files made for a voicebank need nothing more.
public struct LyricPhonemizer: Phonemizer {
    public init() {}

    public func phonemes(for context: PhonemizerContext) -> [PhonemizedAlias] {
        let note = context.note
        return [PhonemizedAlias(alias: context.voicebank.oto(lyric: note.lyric, tone: note.tone)?.alias ?? note.lyric)]
    }
}
