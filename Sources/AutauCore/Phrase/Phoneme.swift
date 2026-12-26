// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): WorkGraph/DocValidationPipeline.cs
import Foundation

/// An alias placed on the time line, with its timing against its neighbors settled.
struct Phoneme {
    struct EnvelopePoint: Hashable {
        /// Milliseconds from the position of the phoneme.
        var x: Float
        /// Percent.
        var y: Float
    }

    enum Problem: Hashable {
        case unknownAlias
        case overlappingNote
        case noDuration
    }

    let alias: String
    let noteIndex: Int
    /// The note, with the values that apply to this phoneme.
    let settings: Note
    let change: PhonemeChange
    /// In ticks.
    var position: Int
    var duration = 0
    var positionMs = 0.0
    var endMs = 0.0
    var oto: Oto?
    var problem: Problem?
    var preutter = 0.0
    var overlap = 0.0
    /// How far the next phoneme reaches into this one, and how much of that they share.
    var tailIntrude = 0.0
    var tailOverlap = 0.0
    /// Follows the phoneme before it without a gap, and shares time with it.
    var isAdjacent = false
    var isOverlapped = false
    /// p0 to p4: start, end of the fade-in, note start, start of the fade-out, end.
    var envelope: [EnvelopePoint] = []

    var end: Int { position + duration }
    var durationMs: Double { endMs - positionMs }

    static func build(score: Score, layout: [NoteLayout], timeAxis: TimeAxis, voicebank: Voicebank, phonemizer: any Phonemizer) -> [Phoneme] {
        var phonemes = place(score: score, layout: layout, timeAxis: timeAxis, voicebank: voicebank, phonemizer: phonemizer)
        // Aliases that come out of order are pushed apart, from the last one back.
        for i in phonemes.indices.dropLast().reversed() {
            phonemes[i].position = min(phonemes[i].position, phonemes[i + 1].position - 10)
        }
        for i in phonemes.indices {
            settleDuration(of: i, in: &phonemes, layout: layout, timeAxis: timeAxis)
            if phonemes[i].problem == nil {
                phonemes[i].oto = voicebank.oto(alias: phonemes[i].alias)
                if phonemes[i].oto == nil {
                    phonemes[i].problem = .unknownAlias
                }
            }
            if phonemes[i].problem == nil {
                let velocity = score.value(.velocity, of: phonemes[i].settings)
                settleOverlap(of: i, in: &phonemes, velocity: velocity)
            }
        }
        for i in phonemes.indices where phonemes[i].problem == nil {
            let fadeIn = phonemes[i].isOverlapped ? phonemes[i].overlap : 5
            let nextIsOverlapped = i + 1 < phonemes.count && phonemes[i + 1].isOverlapped
            let fadeOut = nextIsOverlapped ? phonemes[i].tailOverlap : 35
            phonemes[i].shapeEnvelope(fadeIn: fadeIn, fadeOut: fadeOut, score: score)
        }
        return phonemes
    }

    private static func place(score: Score, layout: [NoteLayout], timeAxis: TimeAxis, voicebank: Voicebank,
                              phonemizer: any Phonemizer) -> [Phoneme] {
        // "+" notes belong to the note they continue, so phonemizers only see the others.
        let sung = layout.indices.filter { layout[$0].extends == nil && !layout[$0].overlapsPrevious }
        let notes = sung.map { index in
            let note = layout[index].note
            let (lyric, hint) = splitHint(note.lyric)
            let color = note.voiceColor ?? score.voiceColor
            return PhonemizerContext.Note(
                lyric: lyric, hint: hint, tone: note.tone, position: layout[index].position,
                duration: layout[index].extendedDuration,
                consonantStretch: pow(2, 1 - Double(score.value(.velocity, of: note)) / 100),
                voiceColor: voicebank.voiceColors.contains(color) ? color : "",
                toneShift: Int(score.value(.toneShift, of: note)), alternate: Int(score.value(.alternate, of: note)))
        }
        // From the last note back, since a consonant before a note takes time from the note before.
        var result: [[Phoneme]] = []
        var nextStart: Int?
        for k in notes.indices.reversed() {
            let previous = k > 0 ? notes[k - 1] : nil
            let next = k + 1 < notes.count ? notes[k + 1] : nil
            var note = notes[k]
            note.duration += min(0, (nextStart ?? note.end) - note.end)
            let aliases = phonemizer.phonemes(for: PhonemizerContext(
                note: note, previous: previous, next: next,
                followsPrevious: previous.map { $0.end >= note.position } ?? false,
                leadsIntoNext: next.map { notes[k].end >= $0.position } ?? false,
                alternate: Int(score.defaultExpressions[.alternate] ?? 0),
                voicebank: voicebank, timeAxis: timeAxis))
            nextStart = aliases.first.map { note.position + $0.position }
            result.append(aliases.map { alias in
                var settings = layout[sung[k]].note
                if alias.index != 0 {
                    settings.expressions[.velocity] = nil
                    settings.expressions[.direct] = nil
                }
                settings.expressions.merge(alias.expressions) { $1 }
                let change = settings.phonemeChanges.first { $0.index == alias.index } ?? PhonemeChange(index: alias.index)
                return Phoneme(alias: change.alias ?? alias.alias, noteIndex: sung[k], settings: settings, change: change,
                               position: note.position + alias.position + change.offset)
            })
        }
        return result.reversed().flatMap { $0 }
    }

    /// A lyric can end in a hint to phonemizers, as in "read [r eh d]".
    private static func splitHint(_ lyric: String) -> (lyric: String, hint: String?) {
        guard let start = lyric.firstIndex(of: "["), let end = lyric.lastIndex(of: "]"), start < end else { return (lyric.trimmed, nil) }
        let hint = String(lyric[lyric.index(after: start)..<end]).trimmed
        return (String(lyric[..<start] + lyric[lyric.index(after: end)...]).trimmed, hint.isEmpty ? nil : hint)
    }

    private static func settleDuration(of i: Int, in phonemes: inout [Phoneme], layout: [NoteLayout], timeAxis: TimeAxis) {
        let note = layout[phonemes[i].noteIndex]
        if note.overlapsPrevious {
            phonemes[i].problem = .overlappingNote
            return
        }
        let position = phonemes[i].position
        var duration = note.position + note.extendedDuration - position
        if i + 1 < phonemes.count {
            let next = phonemes[i + 1]
            if next.noteIndex == phonemes[i].noteIndex + 1, note.end == layout[next.noteIndex].position {
                duration = .max
            }
            duration = min(duration, next.position - position)
        }
        phonemes[i].duration = duration
        phonemes[i].positionMs = timeAxis.milliseconds(atTick: position)
        phonemes[i].endMs = timeAxis.milliseconds(atTick: position + duration)
        if duration <= 0 {
            phonemes[i].problem = .noDuration
        }
    }

    /// Fits preutterance and overlap into the time the phoneme before leaves.
    private static func settleOverlap(of i: Int, in phonemes: inout [Phoneme], velocity: Float) {
        guard let oto = phonemes[i].oto else { return }
        let change = (preutter: Double(phonemes[i].change.preutter), overlap: Double(phonemes[i].change.overlap))
        let stretch = pow(2, Double(1 - velocity / 100))
        var overlap = oto.overlap * stretch
        var preutter = oto.preutter * stretch
        guard i > 0 else {
            phonemes[i].preutter = max(0, preutter + change.preutter)
            phonemes[i].overlap = overlap + change.overlap
            return
        }
        let previous = phonemes[i - 1]
        let gap = phonemes[i].positionMs - previous.endMs
        let available = previous.durationMs
        var limit = preutter
        if gap <= 0 {
            phonemes[i].isAdjacent = true
            // The part before the overlap may take up to half of the phoneme before.
            if overlap > 0, preutter - overlap > available * 0.5 {
                limit = available * 0.5 / (preutter - overlap) * preutter
            }
            limit = min(limit, available)
            if previous.preutter < 5 {
                limit = min(limit, available + previous.preutter - 5)
            }
        } else if gap < preutter {
            limit = gap
        }
        if preutter > limit {
            overlap *= preutter > 0 ? limit / preutter : 0
            preutter = limit
        }
        if overlap < 0 {
            overlap = max(overlap, min(0, 35 - available + preutter))
        }
        preutter = max(0, preutter + change.preutter)
        overlap += change.overlap
        if available - preutter < 5 {
            overlap = max(overlap, 5 - (available - preutter))
        }
        phonemes[i].preutter = preutter
        phonemes[i].overlap = overlap
        let isAdjacent = phonemes[i].isAdjacent
        phonemes[i].isOverlapped = isAdjacent && overlap > 0
        phonemes[i - 1].tailIntrude = isAdjacent ? max(preutter, preutter - overlap) : 0
        phonemes[i - 1].tailOverlap = isAdjacent ? max(overlap, 0) : 0
    }

    private mutating func shapeEnvelope(fadeIn: Double, fadeOut: Double, score: Score) {
        let volume = score.value(.volume, of: settings)
        let attack = score.value(.attack, of: settings)
        let decay = score.value(.decay, of: settings)
        let x0 = Float(-preutter)
        let x1 = Float(max(Double(x0 + 5), Double(x0) + fadeIn + Double(change.attackTime)))
        let x2 = max(0, x1)
        let x4 = Float(durationMs - tailIntrude + tailOverlap)
        let x3 = Float(max(Double(x2), Double(x4) - fadeOut - Double(change.releaseTime)))
        envelope = [
            .init(x: x0, y: 0),
            .init(x: x1, y: attack * volume / 100),
            .init(x: x2, y: volume),
            .init(x: x3, y: volume * (1 - decay / 100)),
            .init(x: x4, y: 0),
        ]
    }
}
