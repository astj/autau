// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Render/RenderPhrase.cs, Pipeline/PhraseSource.cs
import Foundation

/// The pitch line of a run of notes: steps, vibrato, pitch bends and what was drawn.
enum PitchCurve {
    /// Ticks between two samples.
    static let interval = 5

    /// In cents, from the tick `start` on. `indices` are the notes of a phrase and those right next to it.
    static func sample(_ notes: [NoteLayout], indices: [Int], start: Int, count: Int, timeAxis: TimeAxis,
                       deviation: PitchDeviation) -> [Float] {
        var pitches = [Float](repeating: 0, count: count)
        var index = 0
        for i in indices {
            while index < count, start + index * interval < notes[i].end {
                pitches[index] = notes[i].adjustedTone * 100
                index += 1
            }
        }
        index = max(1, index)
        while index < count {
            pitches[index] = pitches[index - 1]
            index += 1
        }
        for i in indices where notes[i].note.vibrato.length > 0 {
            addVibrato(of: notes[i], to: &pitches, start: start)
        }
        for i in indices {
            addBends(of: notes[i], previous: i > 0 ? notes[i - 1] : nil, isFirst: i == indices[0],
                     to: &pitches, start: start, timeAxis: timeAxis)
        }
        if !deviation.isEmpty {
            for (i, cents) in deviation.values(from: start, count: count).enumerated() {
                pitches[i] += Float(cents)
            }
        }
        return pitches
    }

    private static func addVibrato(of note: NoteLayout, to pitches: inout [Float], start: Int) {
        let vibrato = note.note.vibrato
        let first = max(0, Int((Float(note.position - start) / Float(interval)).rounded(.up)))
        let last = min(pitches.count, (note.end - start) / interval)
        guard first < last else { return }
        // All in fractions of the note, whose length in time is taken at its start.
        let period = Float(Double(vibrato.period) / note.durationMs)
        let begin = 1 - vibrato.length / 100
        let fadeIn = vibrato.length / 100 * vibrato.fadeIn / 100
        let fadeOut = vibrato.length / 100 * vibrato.fadeOut / 100
        for i in first..<last {
            let x = Float(start + i * interval - note.position) / Float(note.duration)
            let t = (x - begin) / period + vibrato.shift / 100
            var y = Float(sin(2 * .pi * Double(t))) * vibrato.depth + (vibrato.depth / 100 * vibrato.drift)
            if x < begin {
                y = 0
            } else if x < begin + fadeIn {
                y *= (x - begin) / fadeIn
            } else if x > 1 - fadeOut {
                y *= (1 - x) / fadeOut
            }
            pitches[i] = (note.adjustedTone + y / 100) * 100
        }
    }

    private static func addBends(of note: NoteLayout, previous: NoteLayout?, isFirst: Bool,
                                 to pitches: inout [Float], start: Int, timeAxis: TimeAxis) {
        struct Point {
            /// In ticks.
            var x: Float
            /// In cents.
            var y: Float
            var shape = PitchPoint.Shape.sineInOut
        }
        let base = note.adjustedTone * 100
        let noteMs = timeAxis.milliseconds(atTick: note.position)
        var points = note.pitchPoints.map { point in
            Point(x: Float(timeAxis.tick(atMilliseconds: noteMs + Double(point.x))), y: point.y * 10 + base, shape: point.shape)
        }
        if points.isEmpty {
            points = [Point(x: Float(note.position), y: base), Point(x: Float(note.end), y: base)]
        }
        if isFirst, points[0].x > Float(start) {
            points.insert(Point(x: Float(start), y: points[0].y), at: 0)
        } else if points[0].x > Float(note.position) {
            points.insert(Point(x: Float(note.position), y: points[0].y), at: 0)
        }
        if let last = points.last, last.x < Float(note.end) {
            points.append(Point(x: Float(note.end), y: last.y))
        }

        // The bend is added on top of the steps, so before the note it is relative to the note before.
        var index = max(0, Int((points[0].x - Float(start)) / Float(interval)))
        for (from, to) in zip(points, points.dropFirst()) {
            while index < pitches.count {
                let x = start + index * interval
                guard Float(x) < to.x else { break }
                let pitch = Float(MusicMath.interpolate(from.shape, Double(from.x), Double(to.x), Double(from.y), Double(to.y), at: Double(x)))
                let step = previous.map { x < $0.end ? $0.adjustedTone * 100 : base } ?? base
                pitches[index] += pitch - step
                index += 1
            }
        }
    }
}
