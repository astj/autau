import Foundation

/// The pitch of notes that follow each other without a gap, as it is sung, for showing it. Needs no voicebank.
public struct PitchLine: Hashable, Sendable {
    /// Ticks between two values.
    public static let interval = PitchCurve.interval

    /// The tick of the first value.
    public var start: Int
    /// In semitones; 60 is C4.
    public var tones: [Float]
    var end: Int { start + (tones.count - 1) * Self.interval }

    /// Longer lines are left out, as phrases like that are not sung either.
    private static let maximumLengthMs = 10.0 * 60 * 1000
    /// For all lines together; over ten hours at 120 bpm. Only damaged files have more, and lose the rest.
    static let maximumCount = 8_000_000
    /// How long before its first note a line may start.
    private static let maximumLeadMs = 500.0

    /// The lines of all notes but those that overlap the one before them, which are not sung.
    public static func lines(of score: Score) -> [PitchLine] {
        let score = score.limited
        let timeAxis = TimeAxis(tempos: score.tempos)
        let notes = NoteLayout.build(score.notes, timeAxis: timeAxis)
        var lines: [PitchLine] = []
        var run: [Int] = []
        var count = 0
        for i in notes.indices {
            if !notes[i].overlapsPrevious {
                run.append(i)
            }
            let isLast = i + 1 == notes.count || notes[i + 1].overlapsPrevious || notes[i + 1].position != notes[i].end
            if isLast, let first = run.first, let last = run.last {
                if let line = line(of: notes, indices: run, previousEnd: first > 0 ? notes[first - 1].end : nil, end: notes[last].end,
                                   maximumCount: maximumCount - count, timeAxis: timeAxis, deviation: score.pitchDeviation) {
                    count += line.tones.count
                    lines.append(line)
                }
                run = []
            }
        }
        return lines
    }

    private static func line(of notes: [NoteLayout], indices: [Int], previousEnd: Int?, end: Int, maximumCount: Int,
                             timeAxis: TimeAxis, deviation: PitchDeviation) -> PitchLine? {
        let first = notes[indices[0]]
        let firstMs = timeAxis.milliseconds(atTick: first.position)
        let lead = Double(first.pitchPoints.first?.x ?? 0).clamped(to: -maximumLeadMs...0)
        let start = max(min(timeAxis.tick(atMilliseconds: firstMs + lead), first.position), previousEnd ?? .min)
        guard timeAxis.milliseconds(atTick: end) - firstMs <= maximumLengthMs else { return nil }
        let count = (end - start) / PitchCurve.interval + 1
        guard count <= maximumCount else { return nil }
        let cents = PitchCurve.sample(notes, indices: indices, start: start, count: count, timeAxis: timeAxis, deviation: deviation)
        return PitchLine(start: start, tones: cents.map { $0 / 100 })
    }
}

extension [PitchLine] {
    /// In semitones. Between lines that of the next one's start, and after them that of the last one's end.
    public func tone(at tick: Int) -> Float? {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if self[middle].end < tick { low = middle + 1 } else { high = middle }
        }
        guard low < count else { return last?.tones.last }
        let line = self[low]
        let (index, rest) = Swift.max(0, tick - line.start).quotientAndRemainder(dividingBy: PitchLine.interval)
        guard rest > 0, index + 1 < line.tones.count else { return line.tones[Swift.min(index, line.tones.count - 1)] }
        return line.tones[index] + (line.tones[index + 1] - line.tones[index]) * Float(rest) / Float(PitchLine.interval)
    }
}
