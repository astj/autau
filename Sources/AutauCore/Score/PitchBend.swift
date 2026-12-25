import Foundation

/// Where a pitch point is in the song.
public struct PitchPointPlace: Hashable, Sendable {
    public var tick: Int
    /// In semitones; 60 is C4.
    public var tone: Float
    public var shape: PitchPoint.Shape
}

/// What an editor does to the pitch points of notes. As in OpenUtau, a bend ends at the tone of its note, and begins
/// at that of the note before when it snaps.
extension Score {
    /// Those of each note; none for notes that are not sung.
    public func pitchPointPlaces(timeAxis: TimeAxis) -> [[PitchPointPlace]] {
        NoteLayout.build(notes, timeAxis: timeAxis).map { layout in
            guard !layout.overlapsPrevious else { return [] }
            let start = timeAxis.milliseconds(atTick: layout.position)
            return layout.pitchPoints.map { point in
                PitchPointPlace(tick: timeAxis.tick(atMilliseconds: start + Double(point.x)), tone: layout.adjustedTone + point.y / 10, shape: point.shape)
            }
        }
    }

    /// Puts a point at a place, but not past those on its sides.
    public mutating func movePitchPoint(_ index: Int, ofNoteAt noteIndex: Int, toTick tick: Double, tone: Float, timeAxis: TimeAxis) {
        let note = notes[noteIndex]
        let points = note.pitchPoints
        guard points.indices.contains(index) else { return }
        var point = points[index]
        point.x = Float(timeAxis.milliseconds(atTick: tick) - timeAxis.milliseconds(atTick: note.position))
        if index > 0 { point.x = max(point.x, points[index - 1].x) }
        if index + 1 < points.count { point.x = min(point.x, points[index + 1].x) }
        if index == points.count - 1 {
            point.y = 0
        } else if index > 0 || !note.snapsFirstPitchPoint {
            point.y = (tone - note.adjustedTone) * 10
        }
        notes[noteIndex].pitchPoints[index] = point
    }

    /// Adds a point between two others and returns its index.
    public mutating func insertPitchPoint(ofNoteAt noteIndex: Int, tick: Double, tone: Float, timeAxis: TimeAxis) -> Int? {
        let note = notes[noteIndex]
        let x = Float(timeAxis.milliseconds(atTick: tick) - timeAxis.milliseconds(atTick: note.position))
        guard let index = note.pitchPoints.firstIndex(where: { $0.x > x }), index > 0 else { return nil }
        notes[noteIndex].pitchPoints.insert(PitchPoint(x: x, y: (tone - note.adjustedTone) * 10), at: index)
        return index
    }

    /// The first and the last one stay.
    public func canRemovePitchPoint(_ index: Int, ofNoteAt noteIndex: Int) -> Bool {
        index > 0 && index < notes[noteIndex].pitchPoints.count - 1
    }

    public mutating func removePitchPoint(_ index: Int, ofNoteAt noteIndex: Int) {
        guard canRemovePitchPoint(index, ofNoteAt: noteIndex) else { return }
        notes[noteIndex].pitchPoints.remove(at: index)
    }

    public mutating func resetPitchPoints(ofNotesAt indices: IndexSet) {
        for index in indices where notes.indices.contains(index) {
            notes[index].pitchPoints = PitchPoint.defaults
            notes[index].snapsFirstPitchPoint = true
        }
    }
}
