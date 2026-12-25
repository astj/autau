/// Turns lyrics into aliases of a voicebank.
public protocol Phonemizer: Sendable {
    /// The aliases to sing for a note, in order. `position` counts from the start of the note, in ticks.
    func phonemes(for note: Note, previous: Note?, next: Note?, voicebank: Voicebank) -> [PhonemizedAlias]
}

public struct PhonemizedAlias: Hashable, Sendable {
    public var alias: String
    public var position: Int

    public init(alias: String, position: Int = 0) {
        self.alias = alias
        self.position = position
    }
}

/// Takes the lyric as the alias, as UTAU itself does. UST files made for a voicebank need nothing more.
public struct LyricPhonemizer: Phonemizer {
    public init() {}

    public func phonemes(for note: Note, previous: Note?, next: Note?, voicebank: Voicebank) -> [PhonemizedAlias] {
        [PhonemizedAlias(alias: voicebank.oto(lyric: note.lyric, tone: note.tone)?.alias ?? note.lyric)]
    }
}
