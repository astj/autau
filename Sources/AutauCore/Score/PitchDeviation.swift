// The curve is OpenUtau's "PITD" (MIT, Copyright (c) 2014 StAkira): Ustx/UCurve.cs, Pipeline/PhraseSource.cs
import Foundation

/// A pitch that was drawn, as what it adds to the pitch that the notes make. It belongs to places in the song, not to
/// notes, and stays when they move.
public struct PitchDeviation: Codable, Hashable, Sendable {
    public struct Point: Codable, Hashable, Sendable {
        public var tick: Int
        public var cents: Int

        public init(tick: Int, cents: Int) {
            self.tick = tick
            self.cents = cents
        }
    }

    /// In cents.
    public static let range = -1200...1200
    /// Ticks between two values that are drawn.
    public static let interval = PitchCurve.interval
    /// What drawn values may lose for having fewer points, in cents.
    private static let tolerance = 1.0

    /// In order, with straight lines between them. Begins and ends with 0, as there is nothing outside.
    public private(set) var points: [Point] = []

    public init() {}

    /// Takes points as a file may have them. Of several at one tick the last one counts.
    public init(_ points: [Point]) {
        let limited = points.map { Point(tick: $0.tick.clamped(to: -(1 << 31)...1 << 31), cents: $0.cents.clamped(to: Self.range)) }
        for point in limited.sorted(by: { $0.tick < $1.tick }) {
            if self.points.last?.tick == point.tick { self.points.removeLast() }
            self.points.append(point)
        }
        guard self.points.contains(where: { $0.cents != 0 }) else {
            self.points = []
            return
        }
        // The value jumps where a curve just ends.
        if let first = self.points.first, first.cents != 0 { self.points.insert(Point(tick: first.tick - 1, cents: 0), at: 0) }
        if let last = self.points.last, last.cents != 0 { self.points.append(Point(tick: last.tick + 1, cents: 0)) }
    }

    public init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode([Point].self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(points)
    }

    public var isEmpty: Bool { points.isEmpty }

    /// In cents.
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
        if points[next].tick == tick { return points[next].cents }
        guard next > 0 else { return 0 }
        let from = points[next - 1], to = points[next]
        let y = Double(from.cents) + Double(to.cents - from.cents) * Double(tick - from.tick) / Double(to.tick - from.tick)
        return Int(y.rounded(.toNearestOrEven))
    }

    /// Draws values from a tick on, `interval` apart. All that is further away than that from them stays as it is.
    public mutating func replace(from start: Int, with values: [Int]) {
        guard !values.isEmpty else { return }
        let before = start - Self.interval, after = start + values.count * Self.interval
        var drawn = [Point(tick: before, cents: value(at: before))]
        drawn += values.enumerated().map { Point(tick: start + $0 * Self.interval, cents: $1.clamped(to: Self.range)) }
        drawn.append(Point(tick: after, cents: value(at: after)))
        self = PitchDeviation(points.prefix { $0.tick < before } + Self.simplified(drawn) + points.drop { $0.tick <= after })
    }

    /// Leaves out points that are next to the line between those that stay.
    private static func simplified(_ points: [Point]) -> [Point] {
        var isKept = [Bool](repeating: false, count: points.count)
        isKept[0] = true
        isKept[points.count - 1] = true
        var ranges = [(0, points.count - 1)]
        while let (first, last) = ranges.popLast() {
            guard last - first > 1 else { continue }
            let from = points[first], to = points[last]
            let slope = Double(to.cents - from.cents) / Double(to.tick - from.tick)
            var farthest = first, distance = tolerance
            for i in first + 1..<last {
                let difference = abs(Double(points[i].cents - from.cents) - slope * Double(points[i].tick - from.tick))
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
