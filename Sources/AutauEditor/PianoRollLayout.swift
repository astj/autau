import AutauCore
import Foundation

/// Where things are in the piano roll: ticks to the right, tones upwards. Coordinates start at the first tick and the
/// top of the highest tone, without the ruler and the keyboard.
struct PianoRollLayout: Equatable {
    static let tones = 0...127
    static let pointsPerQuarterRange: ClosedRange<CGFloat> = 6...240
    static let rowHeightRange: ClosedRange<CGFloat> = 12...60
    /// Songs have no time signature yet, so bars are of 4/4.
    static let quartersPerBar = 4

    var pointsPerQuarter: CGFloat = 56 {
        didSet { pointsPerQuarter = min(max(pointsPerQuarter, Self.pointsPerQuarterRange.lowerBound), Self.pointsPerQuarterRange.upperBound) }
    }
    /// Tall enough to take notes with a finger. Two octaves fit at the lowest.
    var rowHeight: CGFloat = 28 {
        didSet { rowHeight = min(max(rowHeight, Self.rowHeightRange.lowerBound), Self.rowHeightRange.upperBound) }
    }

    var height: CGFloat { CGFloat(Self.tones.count) * rowHeight }

    /// Leaves some empty bars at the end. Ends at a length that a damaged file cannot make unusable.
    func width(of score: Score) -> CGFloat {
        let end = min(max(Self.end(of: score), 0), 4 * 60 * 60 * 8 * TimeAxis.ticksPerQuarter)
        return x(ofTick: Double(end)) + CGFloat(8 * Self.quartersPerBar) * pointsPerQuarter
    }

    /// In ticks. Takes any number that a file may have.
    static func end(of score: Score) -> Int {
        let limits = -(1 << 31)...1 << 31
        return score.notes.map { min(max($0.position, limits.lowerBound), limits.upperBound) + min(max($0.duration, 0), limits.upperBound) }.max() ?? 0
    }

    func x(ofTick tick: Double) -> CGFloat { CGFloat(tick) / CGFloat(TimeAxis.ticksPerQuarter) * pointsPerQuarter }
    func tick(atX x: CGFloat) -> Double { Double(x / pointsPerQuarter) * Double(TimeAxis.ticksPerQuarter) }
    /// Takes any number that a file may have.
    func y(ofTone tone: Int) -> CGFloat { (CGFloat(Self.tones.upperBound) - CGFloat(tone)) * rowHeight }

    /// The middle of the row for a whole tone. For what a damaged file may ask for, far away but still a place.
    func y(ofPitch pitch: Float) -> CGFloat {
        let pitch = pitch.isFinite ? CGFloat(min(max(pitch, -1000), 1000)) : 0
        return (CGFloat(Self.tones.upperBound) - pitch + 0.5) * rowHeight
    }

    /// The other way round, within the tones there are.
    func pitch(atY y: CGFloat) -> Float {
        let highest = CGFloat(Self.tones.upperBound)
        return Float(min(max(highest + 0.5 - y / rowHeight, CGFloat(Self.tones.lowerBound)), highest))
    }

    func tone(atY y: CGFloat) -> Int {
        let row = min(max((y / rowHeight).rounded(.down), 0), CGFloat(Self.tones.count - 1))
        return Self.tones.upperBound - Int(row)
    }

    func frame(of note: Note) -> CGRect {
        CGRect(x: x(ofTick: Double(note.position)), y: y(ofTone: note.tone), width: x(ofTick: Double(max(note.duration, 0))), height: rowHeight)
    }

    /// The tones with a row between two heights, from the lowest.
    func tones(from top: CGFloat, to bottom: CGFloat) -> ClosedRange<Int> {
        let highest = tone(atY: top)
        return min(tone(atY: bottom), highest)...highest
    }

    struct Line: Equatable {
        enum Kind { case bar, beat, division }
        var tick: Int
        var kind: Kind
        /// From 1. Only where there is room for it.
        var barNumber: Int?
    }

    /// The vertical lines between two positions: those of the grid where there is room, and fewer than all bars where there is not.
    func lines(from left: CGFloat, to right: CGFloat, grid: GridStep = .eighth) -> [Line] {
        guard right >= left, left.isFinite, right.isFinite else { return [] }
        let barWidth = pointsPerQuarter * CGFloat(Self.quartersPerBar)
        var barsPerLine = 1
        while barWidth * CGFloat(barsPerLine) < 20 { barsPerLine *= 2 }
        var barsPerNumber = barsPerLine
        while barWidth * CGFloat(barsPerNumber) < 44 { barsPerNumber *= 2 }
        let ticksPerBar = Self.quartersPerBar * TimeAxis.ticksPerQuarter
        let step = [grid.rawValue, TimeAxis.ticksPerQuarter].first { x(ofTick: Double($0)) >= 10 } ?? barsPerLine * ticksPerBar
        let first = Int((max(left, 0) / x(ofTick: Double(step))).rounded(.up)) * step
        let last = right < 0 ? -1 : Int(tick(atX: right).rounded(.down))
        return stride(from: first, through: last, by: step).map { tick in
            let bar = tick / ticksPerBar
            let isBar = tick % ticksPerBar == 0
            return Line(tick: tick, kind: isBar ? .bar : tick % TimeAxis.ticksPerQuarter == 0 ? .beat : .division,
                        barNumber: isBar && bar % barsPerNumber == 0 ? bar + 1 : nil)
        }
    }

    /// The top left corner to begin with: the first note at the left, and the middle of the melody in the middle.
    func start(of score: Score, visibleHeight: CGFloat) -> CGPoint {
        let tones = score.notes.map { min(max($0.tone, Self.tones.lowerBound), Self.tones.upperBound) }
        let middle = tones.isEmpty ? 60 : (tones.min()! + tones.max()!) / 2
        let first = score.notes.first.map { max($0.position, 0) } ?? 0
        let ticksPerBar = Self.quartersPerBar * TimeAxis.ticksPerQuarter
        return CGPoint(x: x(ofTick: Double(first / ticksPerBar * ticksPerBar)),
                       y: min(max(y(ofTone: middle) + (rowHeight - visibleHeight) / 2, 0), max(0, height - visibleHeight)))
    }

    /// The start of the bar for going back or on by one, within the song. While it plays, one that has only just begun
    /// is left behind too, so that going back twice gets further.
    static func bar(nextTo tick: Int, isNext: Bool, end: Int, isPlaying: Bool = false) -> Int {
        let bar = quartersPerBar * TimeAxis.ticksPerQuarter
        if isNext { return max(tick, min(tick / bar + 1, (end + bar - 1) / bar) * bar) }
        return max(0, tick - 1 - (isPlaying ? TimeAxis.ticksPerQuarter : 0)) / bar * bar
    }

    /// Bar and beat, from 1.
    static func place(ofTick tick: Int) -> String {
        let bar = quartersPerBar * TimeAxis.ticksPerQuarter
        return "\(tick / bar + 1) 小節 \(String(format: "%.4g", Double(tick % bar) / Double(TimeAxis.ticksPerQuarter) + 1)) 拍"
    }

    static func isBlackKey(_ tone: Int) -> Bool { [1, 3, 6, 8, 10].contains(tone % 12) }

    /// 60 is C4, as in OpenUtau.
    static func name(ofTone tone: Int) -> String {
        ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"][tone % 12] + String(tone / 12 - 1)
    }
}
