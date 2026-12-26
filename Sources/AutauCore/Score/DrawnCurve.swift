// The curve is OpenUtau's "PITD" and others (MIT, Copyright (c) 2014 StAkira): Ustx/UCurve.cs, Pipeline/PhraseSource.cs
import Foundation

/// Values that were drawn over the song, as what they add to the ones that are there without: to the pitch that the notes
/// make in cents, or to a `CurveExpression`. They belong to places in the song, not to notes, and stay when those move.
public struct DrawnCurve: Codable, Hashable, Sendable {
    public struct Point: Codable, Hashable, Sendable {
        public var tick: Int
        public var value: Int

        public init(tick: Int, value: Int) {
            self.tick = tick
            self.value = value
        }

        private enum CodingKeys: String, CodingKey {
            case tick
            /// What it was when only pitch could be drawn.
            case value = "cents"
        }
    }

    public static let range = -1200...1200
    /// Ticks between two values that are drawn.
    public static let interval = PitchCurve.interval
    /// What a drawn pitch may lose for having fewer points.
    public static let pitchTolerance = 1.0

    /// In order, with straight lines between them. Begins and ends with 0, as there is nothing outside.
    public private(set) var points: [Point] = []

    public init() {}

    /// Takes points as a file may have them. Of several at one tick the last one counts.
    public init(_ points: [Point]) {
        let limited = points.map { Point(tick: $0.tick.clamped(to: -(1 << 31)...1 << 31), value: $0.value.clamped(to: Self.range)) }
        for point in limited.sorted(by: { $0.tick < $1.tick }) {
            if self.points.last?.tick == point.tick { self.points.removeLast() }
            self.points.append(point)
        }
        guard self.points.contains(where: { $0.value != 0 }) else {
            self.points = []
            return
        }
        // The value jumps where a curve just ends.
        if let first = self.points.first, first.value != 0 { self.points.insert(Point(tick: first.tick - 1, value: 0), at: 0) }
        if let last = self.points.last, last.value != 0 { self.points.append(Point(tick: last.tick + 1, value: 0)) }
    }

    public init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode([Point].self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(points)
    }

    func limited(to range: ClosedRange<Int>) -> DrawnCurve {
        points.allSatisfy { range.contains($0.value) } ? self
            : DrawnCurve(points.map { Point(tick: $0.tick, value: $0.value.clamped(to: range)) })
    }

    public var isEmpty: Bool { points.isEmpty }

    public func value(at tick: Int) -> Int {
        value(at: tick, next: index(from: tick))
    }

    /// Values from a tick on, `interval` apart.
    func values(from start: Int, count: Int) -> [Int] {
        guard !points.isEmpty else { return [Int](repeating: 0, count: count) }
        var next = index(from: start)
        return (0..<count).map { i in
            let tick = start + i * Self.interval
            while next < points.count, points[next].tick < tick { next += 1 }
            return value(at: tick, next: next)
        }
    }

    /// Index of the first point that is not before a tick.
    private func index(from tick: Int) -> Int {
        var low = 0, high = points.count
        while low < high {
            let middle = (low + high) / 2
            if points[middle].tick < tick { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func value(at tick: Int, next: Int) -> Int {
        guard next < points.count else { return 0 }
        if points[next].tick == tick { return points[next].value }
        guard next > 0 else { return 0 }
        let from = points[next - 1], to = points[next]
        let y = Double(from.value) + Double(to.value - from.value) * Double(tick - from.tick) / Double(to.tick - from.tick)
        return Int(y.rounded(.toNearestOrEven))
    }

    /// Draws values from a tick on, `interval` apart. All that is further away than that from them stays as it is.
    /// - Parameter tolerance: what values may lose for having fewer points. Below 0.5 they come out as they were drawn.
    public mutating func replace(from start: Int, with values: [Int], tolerance: Double = pitchTolerance) {
        guard !values.isEmpty else { return }
        let before = start - Self.interval, after = start + values.count * Self.interval
        var drawn = [Point(tick: before, value: value(at: before))]
        drawn += values.enumerated().map { Point(tick: start + $0 * Self.interval, value: $1.clamped(to: Self.range)) }
        drawn.append(Point(tick: after, value: value(at: after)))
        self = DrawnCurve(points.prefix { $0.tick < before } + Self.simplified(drawn, tolerance) + points.drop { $0.tick <= after })
    }

    /// Leaves out points that are next to the line between those that stay.
    private static func simplified(_ points: [Point], _ tolerance: Double) -> [Point] {
        var isKept = [Bool](repeating: false, count: points.count)
        isKept[0] = true
        isKept[points.count - 1] = true
        var ranges = [(0, points.count - 1)]
        while let (first, last) = ranges.popLast() {
            guard last - first > 1 else { continue }
            let from = points[first], to = points[last]
            let slope = Double(to.value - from.value) / Double(to.tick - from.tick)
            var farthest = first, distance = tolerance
            for i in first + 1..<last {
                let difference = abs(Double(points[i].value - from.value) - slope * Double(points[i].tick - from.tick))
                if difference > distance { (farthest, distance) = (i, difference) }
            }
            if farthest > first {
                isKept[farthest] = true
                ranges += [(first, farthest), (farthest, last)]
            }
        }
        return points.indices.filter { isKept[$0] }.map { points[$0] }
    }
}

/// What can be drawn next to the pitch, by OpenUtau's names. Units and ranges are its own.
public enum CurveExpression: String, Codable, Hashable, Sendable, CaseIterable, CodingKeyRepresentable {
    /// Tenths of a decibel; the lowest value is silence.
    case dynamics
    case gender, tension, breathiness, voicing
    /// Only Hifisampler has it.
    case growl

    public var range: ClosedRange<Int> {
        switch self {
        case .dynamics: -240...120
        case .gender, .tension, .breathiness: -100...100
        case .voicing, .growl: 0...100
        }
    }

    /// Where nothing is drawn. It changes nothing, and curves in a song hold the difference from it.
    public var usual: Int { self == .voicing ? 100 : 0 }

    /// As a factor.
    static func gain(dynamics: Int) -> Float {
        dynamics <= CurveExpression.dynamics.range.lowerBound ? 0 : Float(pow(10, Double(dynamics) * 0.1 / 20))
    }
}
