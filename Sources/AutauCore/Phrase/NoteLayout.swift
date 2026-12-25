// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): WorkGraph/WorkUnits.cs, Pipeline/PhraseSource.cs
import Foundation

/// What a note's neighbors make of it.
struct NoteLayout {
    static let minimumDuration = 10

    let note: Note
    let duration: Int
    /// The note's own length and that of the "+" notes that continue it.
    private(set) var extendedDuration: Int
    /// Index of the note this one continues.
    let extends: Int?
    /// Starts before the end of the note before it; such notes are not sung.
    let overlapsPrevious: Bool
    let durationMs: Double
    /// With the first one moved to the pitch of the note before, where it snaps.
    let pitchPoints: [PitchPoint]

    var position: Int { note.position }
    var end: Int { note.position + duration }
    var adjustedTone: Float { note.adjustedTone }

    static func build(_ notes: [Note], timeAxis: TimeAxis) -> [NoteLayout] {
        var result: [NoteLayout] = []
        for (i, note) in notes.enumerated() {
            let duration = max(minimumDuration, note.duration)
            let previous = result.last
            let touches = previous?.end == note.position
            let head = touches && note.lyric.hasPrefix("+") ? previous?.extends ?? i - 1 : nil
            let overlaps = previous.map { $0.end > note.position } ?? false
            var points = note.pitchPoints
            if !overlaps, note.snapsFirstPitchPoint, !points.isEmpty {
                points[0].y = touches ? (previous!.adjustedTone - note.adjustedTone) * 10 : 0
            }
            if let head {
                result[head].extendedDuration = note.position + duration - result[head].position
            }
            result.append(NoteLayout(
                note: note, duration: duration, extendedDuration: duration, extends: head, overlapsPrevious: overlaps,
                durationMs: timeAxis.milliseconds(atTick: note.position + duration) - timeAxis.milliseconds(atTick: note.position),
                pitchPoints: points))
        }
        return result
    }
}
