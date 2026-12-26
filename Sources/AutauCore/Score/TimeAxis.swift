// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Util/TimeAxis.cs
import Foundation

public struct TempoChange: Codable, Hashable, Sendable {
    /// In ticks from the start of the song.
    public var position: Int
    public var bpm: Double

    public init(position: Int, bpm: Double) {
        self.position = position
        self.bpm = bpm
    }
}

/// Converts between ticks and milliseconds under tempo changes.
public struct TimeAxis: Sendable {
    public static let ticksPerQuarter = 480

    private struct Segment {
        var tickPos: Int
        var bpm: Double
        var tickEnd = Int.max
        var msPos = 0.0
        var msEnd = Double.greatestFiniteMagnitude
        var msPerTick = 0.0
        var ticksPerMs = 0.0
    }

    private let segments: [Segment]

    private static let bpmRange = 1.0...10_000

    /// Changes at the same tick override each other in order; a tempo that is not positive repeats the one before it.
    public init(tempos: [TempoChange]) {
        var segments = [Segment(tickPos: 0, bpm: 0)]
        for tempo in tempos where tempo.position >= 0 {
            if let index = segments.firstIndex(where: { $0.tickPos >= tempo.position }) {
                if segments[index].tickPos == tempo.position {
                    segments[index].bpm = tempo.bpm
                } else {
                    segments.insert(Segment(tickPos: tempo.position, bpm: tempo.bpm), at: index)
                }
            } else {
                segments.append(Segment(tickPos: tempo.position, bpm: tempo.bpm))
            }
        }
        for i in segments.indices {
            if !(segments[i].bpm.isFinite && segments[i].bpm > 0) {
                segments[i].bpm = i == 0 ? 120 : segments[i - 1].bpm
            }
            segments[i].bpm = segments[i].bpm.clamped(to: Self.bpmRange)
            let ticksPerQuarter = Double(Self.ticksPerQuarter)
            segments[i].msPerTick = 60 * 1000 / (segments[i].bpm * ticksPerQuarter)
            segments[i].ticksPerMs = segments[i].bpm * ticksPerQuarter / (60 * 1000)
            if i > 0 {
                let previous = segments[i - 1]
                segments[i].msPos = previous.msPos + Double(segments[i].tickPos - previous.tickPos) * previous.msPerTick
                segments[i - 1].tickEnd = segments[i].tickPos
                segments[i - 1].msEnd = segments[i].msPos
            }
        }
        self.segments = segments
    }

    /// Where each tempo begins, for the audio thread.
    public var tempoStarts: [(tick: Int, ms: Double, msPerTick: Double)] { segments.map { ($0.tickPos, $0.msPos, $0.msPerTick) } }

    public func milliseconds(atTick tick: Double) -> Double {
        let segment = segments.first { Double($0.tickPos) == tick || Double($0.tickEnd) > tick } ?? segments[segments.count - 1]
        return segment.msPos + segment.msPerTick * (tick - Double(segment.tickPos))
    }

    public func milliseconds(atTick tick: Int) -> Double { milliseconds(atTick: Double(tick)) }

    /// OpenUtau's adjusted tempo. Computing it in ticks avoids moving a pitch sample
    /// across a tick boundary when subtracting two large millisecond positions.
    func adjustedTempo(from start: Int, to end: Int) -> Double {
        let first = segments.firstIndex { start < $0.tickEnd } ?? 0
        let tempo = segments[first].bpm
        if end <= segments[first].tickEnd { return tempo }
        var ticks = 0.0
        var position = start
        for segment in segments[first...] {
            let next = min(end, segment.tickEnd)
            ticks += Double(next - position) * (tempo / segment.bpm)
            if next == end { break }
            position = next
        }
        return Double(end - start) / ticks * tempo
    }

    func floorTick(atMilliseconds ms: Double) -> Int {
        tick(atMilliseconds: ms, rounding: .down)
    }

    /// The nearest tick.
    public func tick(atMilliseconds ms: Double) -> Int {
        tick(atMilliseconds: ms, rounding: .toNearestOrEven)
    }

    private func tick(atMilliseconds ms: Double, rounding: FloatingPointRoundingRule) -> Int {
        let segment = segments.first { $0.msPos == ms || $0.msEnd > ms } ?? segments[segments.count - 1]
        let tick = Double(segment.tickPos) + (ms - segment.msPos) * segment.ticksPerMs
        return tick.isFinite ? Int(clamping: tick.rounded(rounding)) : segment.tickPos
    }
}
