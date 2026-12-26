import Foundation

/// What an editor does to notes. They stay in order of position; where that moves a note, its new index is returned.
extension Score {
    /// The highest tone is that of MIDI.
    private static let tones = 0...127
    /// In ticks.
    package static let shortestNote = NoteLayout.minimumDuration

    @discardableResult
    public mutating func insert(_ note: Note) -> Int {
        let index = notes.firstIndex { $0.position > note.position } ?? notes.count
        notes.insert(note, at: index)
        return index
    }

    public mutating func removeNotes(at indices: IndexSet) {
        notes = notes.indices.filter { !indices.contains($0) }.map { notes[$0] }
    }

    /// Moves notes together, only as far as all of them stay in the song and in the range of tones.
    @discardableResult
    public mutating func moveNotes(at indices: IndexSet, ticks: Int = 0, tones: Int = 0) -> IndexSet {
        let moved = indices.filter(notes.indices.contains).map { notes[$0] }
        guard let first = moved.map(\.position).min(), let lowest = moved.map(\.tone).min(), let highest = moved.map(\.tone).max() else {
            return []
        }
        let ticks = max(ticks, min(0, -first))
        let down = min(0, Self.tones.lowerBound - lowest), up = max(0, Self.tones.upperBound - highest)
        let tones = min(max(tones, down), up)
        let all = notes.enumerated().map { index, note in
            var note = note
            let isMoved = indices.contains(index)
            if isMoved {
                note.position += ticks
                note.tone += tones
            }
            return (note: note, isMoved: isMoved)
        }
        // Sorting is stable, so notes at the same position keep their order.
        let sorted = all.sorted { $0.note.position < $1.note.position }
        notes = sorted.map(\.note)
        return IndexSet(sorted.indices.filter { sorted[$0].isMoved })
    }

    public mutating func setDuration(_ duration: Int, ofNoteAt index: Int) {
        notes[index].duration = max(NoteLayout.minimumDuration, duration)
    }

    /// Changes what was set by hand about a sound of a note, and drops it when nothing is left.
    public mutating func changePhoneme(_ index: Int, ofNoteAt note: Int, _ body: (inout PhonemeChange) -> Void) {
        guard notes.indices.contains(note) else { return }
        var change = notes[note].phonemeChanges.first { $0.index == index } ?? PhonemeChange(index: index)
        body(&change)
        change = change.limited
        change.index = index
        notes[note].phonemeChanges.removeAll { $0.index == index }
        if !change.isEmpty { notes[note].phonemeChanges.append(change) }
        notes[note].phonemeChanges.sort { $0.index < $1.index }
    }

    /// The song has this tempo from `position` on, up to the next change.
    public mutating func setTempo(_ bpm: Double, at position: Int) {
        guard bpm.isFinite else { return }
        let change = TempoChange(position: max(0, position), bpm: bpm.clamped(to: 10...1000))
        tempos.removeAll { $0.position == change.position }
        tempos.append(change)
        tempos.sort { $0.position < $1.position }
    }

    /// The first tempo stays, as every song has one.
    public mutating func removeTempo(at position: Int) {
        guard position > 0 else { return }
        tempos.removeAll { $0.position == position }
    }

    /// Gives the notes from `index` on a syllable of `text` each, until either runs out. Returns how many got one.
    @discardableResult
    public mutating func setLyrics(_ text: String, from index: Int = 0) -> Int {
        let syllables = Self.syllables(of: text)
        for (note, syllable) in zip(notes.indices.dropFirst(index), syllables) {
            notes[note].setLyric(syllable)
        }
        return max(0, min(notes.count - index, syllables.count))
    }

    /// Splits lyrics as people write them: kana by kana, without punctuation, where "ー" continues the note before.
    /// Latin letters stay together up to a space. Voicebanks have "ヴ", as Shift-JIS lacks the hiragana.
    public static func syllables(of text: String) -> [String] {
        var syllables: [String] = []
        for word in text.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "ゔ", with: "ヴ").split(whereSeparator: \.isWhitespace) {
            var previous: Character?
            for character in word {
                if "ー〜～".contains(character) {
                    syllables.append("+")
                } else if character.isPunctuation || character.isSymbol, !"+-'・".contains(character) {
                    previous = nil
                    continue
                } else if let previous, character.isASCII ? previous.isASCII : !previous.isASCII && "ぁぃぅぇぉゃゅょゎァィゥェォャュョヮ".contains(character) {
                    syllables[syllables.count - 1].append(character)
                } else {
                    syllables.append(String(character))
                }
                previous = character
            }
        }
        return syllables
    }
}
