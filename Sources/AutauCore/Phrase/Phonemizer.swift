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
        /// One that the voicebank has.
        public var voiceColor = ""
        /// Semitones from the tone to the one that the voicebank's sounds are looked up for.
        public var toneShift = 0
        /// The number of the sounds to take where there are several; 0 for those without one.
        public var alternate = 0

        public var end: Int { position + duration }
    }

    /// `duration` ends early when the next note starts with a consonant of its own before it.
    public var note: Note
    public var previous: Note?
    public var next: Note?
    /// Whether there is no rest in between.
    public var followsPrevious: Bool
    public var leadsIntoNext: Bool
    /// The song's, for what is put around the notes' own sounds.
    public var alternate = 0
    public var voicebank: Voicebank
    public var timeAxis: TimeAxis

    /// What the voicebank has for a lyric in place of the note's.
    /// - Parameter alternate: nil for the note's.
    func oto(lyric: String, for note: Note, alternate: Int? = nil) -> Oto? {
        let tone = note.tone + note.toneShift
        let alternate = alternate ?? note.alternate
        if alternate != 0, let oto = voicebank.oto(lyric: "\(lyric)\(alternate)", tone: tone, color: note.voiceColor) {
            return oto
        }
        return voicebank.oto(lyric: lyric, tone: tone, color: note.voiceColor)
    }
}

public struct PhonemizedAlias: Hashable, Sendable {
    public var alias: String
    /// Ticks from the start of the note; negative for a consonant before it.
    public var position: Int
    /// Which of the note's sounds this is, however many there are. 0 is its own, which the note's velocity applies to; others
    /// are consonants put around it, 1 for one behind and 2 for one in front with `JapanesePhonemizer`.
    public var index: Int
    /// Values that go before the note's.
    public var expressions: [NoteExpression: Float]

    public init(alias: String, position: Int = 0, index: Int = 0, expressions: [NoteExpression: Float] = [:]) {
        self.alias = alias
        self.position = position
        self.index = index
        self.expressions = expressions
    }
}

/// Takes the lyric as the alias, as UTAU itself does. UST files made for a voicebank need nothing more.
public struct LyricPhonemizer: Phonemizer {
    public init() {}

    public func phonemes(for context: PhonemizerContext) -> [PhonemizedAlias] {
        let note = context.note
        return [PhonemizedAlias(alias: context.oto(lyric: note.lyric, for: note)?.alias ?? note.lyric)]
    }
}
