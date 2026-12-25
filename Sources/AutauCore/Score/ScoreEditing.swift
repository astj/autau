import Foundation

/// What an editor does to notes. They stay in order of position; where that moves a note, its new index is returned.
extension Score {
    /// The highest tone is that of MIDI.
    private static let tones = 0...127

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

    /// Gives the notes from `index` on a syllable of `text` each, until either runs out. Notes that continue the one
    /// before keep doing so. Returns how many syllables found a note.
    @discardableResult
    public mutating func setLyrics(_ text: String, from index: Int = 0) -> Int {
        var index = index
        var count = 0
        for syllable in Self.syllables(of: text) {
            while index < notes.count, notes[index].continuesPrevious, !syllable.hasPrefix("+") {
                index += 1
            }
            guard index < notes.count else { break }
            notes[index].lyric = syllable
            index += 1
            count += 1
        }
        return count
    }

    /// Splits lyrics as people type them: at spaces if there are any, else kana by kana, where "ー" continues the note.
    static func syllables(of text: String) -> [String] {
        let words = text.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count == 1 else { return words }
        var syllables: [String] = []
        var wasLatin = false
        for character in words[0] {
            let isLatin = character.isASCII
            if isLatin && wasLatin || !syllables.isEmpty && !wasLatin && "ぁぃぅぇぉゃゅょゎァィゥェォャュョヮ".contains(character) {
                syllables[syllables.count - 1].append(character)
            } else {
                syllables.append("ー〜～".contains(character) ? "+" : String(character))
            }
            wasLatin = isLatin
        }
        return syllables
    }
}

extension Note {
    public var continuesPrevious: Bool { lyric.hasPrefix("+") }
}
