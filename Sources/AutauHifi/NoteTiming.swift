// Ported from OpenUtau's Classic/Hifisampler/HifiSampler.cs, which is ported from hifisampler's backend/resampler.py
// (https://github.com/openhachimi/hifisampler), licensed under the Apache License 2.0; see LICENSE in this folder.
// Modified: translated from Python to C# for OpenUtau, and from C# to Swift for autau. Without the loop mode.
import AutauCore
import Foundation

/// Which part of the sample each frame of the vocoder takes: the consonant at the speed the velocity gives it, and the
/// vowel stretched to fill the length. Times are in seconds.
struct NoteTiming {
    /// From one frame of the vocoder to the next.
    static let hop = Double(Hifisampler.hopSize) / Hifisampler.sampleRate
    /// From one frame of the analysis to the next.
    static let originHop = Double(Hifisampler.originHopSize) / Hifisampler.sampleRate

    /// Frames of the whole sample.
    let sourceFrames: Int
    /// How much slower than the sample the consonant is.
    private let consonantStretch: Double
    private let vowelStretch: Double
    private let consonantEnd: Double
    /// The frames for the vocoder, of those that the whole sample would make.
    private let frames: Range<Int>
    /// What the wavtool asked for.
    let length: Double
    /// Where the note is in the audio of the vocoder.
    let newStart: Double
    let newEnd: Double

    init(sourceFrames: Int, velocity: Int, offset: Double, consonant: Double, cutoff: Double, length: Double) throws {
        let hop = Self.hop
        self.sourceFrames = sourceFrames
        // The last frame is there for half its length.
        let total = Double(sourceFrames - 1) * Self.originHop + Self.originHop / 2 + Self.originHop / 2
        consonantStretch = pow(2, 1 - Double(velocity) / 100)
        let start = offset / 1000
        let end = cutoff < 0 ? start - cutoff / 1000 : total - cutoff / 1000
        consonantEnd = start + consonant / 1000
        guard start < total else { throw Hifisampler.Failure.offsetExceedsDuration }
        guard end > start else { throw Hifisampler.Failure.cutoffBeforeOffset }
        guard end > consonantEnd else { throw Hifisampler.Failure.consonantExceedsCutoff }
        // Whole milliseconds, as hifisampler reads it.
        self.length = length.rounded(.towardZero) / 1000
        let vowel = end - consonantEnd
        vowelStretch = vowel < self.length ? self.length / vowel : 1

        let consonantLength = consonantEnd * consonantStretch
        let count = ((consonantLength + (total - consonantEnd) * vowelStretch) / hop).rounded(.down) + 1
        let first = ((start * consonantStretch + hop / 2) / hop).rounded(.down)
        let last = ((self.length + consonantLength + hop / 2) / hop).rounded(.down)
        let fill = Double(Hifisampler.fill)
        let from = Int(clamping: first > fill ? first - fill : 0)
        frames = from..<max(from, Int(clamping: min(count, last + fill)))
        newStart = start * consonantStretch - Double(from) * hop
        newEnd = self.length + consonantLength - Double(from) * hop
    }

    /// Where in the sample each frame for the vocoder comes from. Never goes back.
    var sourceTimes: [Double] {
        // Frames often fall right between two of the analysis. Which one is taken then depends on the order of these steps.
        let last = Double(sourceFrames - 1) * Self.originHop + Self.originHop / 2
        return frames.map { frame in
            let time = Double(frame) * Self.hop + Self.hop / 2
            let start = consonantEnd * consonantStretch
            let source = time < start ? time / consonantStretch : consonantEnd + (time - start) / vowelStretch
            return source.clamped(to: 0...last)
        }
    }

    /// The analysis frame before a time, and how far it is on the way to the next one. Extrapolates before the middle of
    /// the first frame.
    static func interval(at time: Double, of frames: Int) -> (index: Int, fraction: Double) {
        let position = time / originHop - 0.5
        let index = Int(position.rounded(.down)).clamped(to: 0...frames - 2)
        return (index, position - Double(index))
    }

    /// How much of the length the wavtool keeps comes from voiced parts of the sample.
    /// - Parameter interval: seconds from one value of `f0` to the next.
    func voicedRatio(of f0: [Double], interval: Double, times: [Double]) -> Double {
        var count = 0, voiced = 0
        for (k, source) in times.enumerated() where !f0.isEmpty {
            let time = Double(k) * Self.hop
            guard time >= newStart, time < newStart + length else { continue }
            let frame = Int((source / Self.originHop - 0.5).rounded(.toNearestOrEven)).clamped(to: 0...sourceFrames - 1)
            count += 1
            if f0[min(Int((Double(frame) + 0.5) * Self.originHop / interval), f0.count - 1)] > 40 { voiced += 1 }
        }
        return count == 0 ? 0 : Double(voiced) / Double(count)
    }

    /// The pitch of the note for each frame of the sample. Frames that the note does not use take the nearest values.
    /// - Parameters:
    ///   - tones: from the start of the note, one every `interval` seconds.
    ///   - tone: for a note without them.
    func sourceTones(_ tones: [Double], tone: Double, interval: Double, times: [Double]) -> [Double] {
        guard !tones.isEmpty else { return .init(repeating: tone, count: sourceFrames) }
        var sums = [Double](repeating: 0, count: sourceFrames)
        var weights = sums
        for (k, time) in times.enumerated() {
            let position = ((Double(k) * Self.hop - newStart) / interval).clamped(to: 0...Double(tones.count - 1))
            let index = Int(position)
            let next = min(index + 1, tones.count - 1)
            let value = tones[index] + (tones[next] - tones[index]) * (position - Double(index))
            // The two frames that the vocoder's frame is made from.
            let frame = (time / Self.originHop - 0.5).clamped(to: 0...Double(sourceFrames - 1))
            let lower = Int(frame), upper = min(lower + 1, sourceFrames - 1)
            let weight = frame - Double(lower)
            sums[lower] += (1 - weight) * value
            weights[lower] += 1 - weight
            sums[upper] += weight * value
            weights[upper] += weight
        }
        let known = weights.indices.filter { weights[$0] > 1e-9 }
        guard let first = known.first, let last = known.last else { return .init(repeating: tone, count: sourceFrames) }
        var result = [Double](repeating: 0, count: sourceFrames)
        for i in result.indices {
            result[i] = i <= first ? sums[first] / weights[first] : sums[last] / weights[last]
        }
        for (a, b) in zip(known, known.dropFirst()) {
            let (from, to) = (sums[a] / weights[a], sums[b] / weights[b])
            for i in a..<b { result[i] = from + (to - from) * Double(i - a) / Double(b - a) }
        }
        return result
    }

    /// A value per analysis frame, read between the middles of the frames.
    static func value(of values: [Double], atSample sample: Int) -> Double {
        let position = (Double(sample) / Double(Hifisampler.originHopSize) - 0.5).clamped(to: 0...Double(values.count - 1))
        let index = Int(position)
        guard index + 1 < values.count else { return values[index] }
        return values[index] + (values[index + 1] - values[index]) * (position - Double(index))
    }
}

/// The pitch of a note, as a smooth curve through the points of its bend.
struct NotePitch {
    private let start: Double
    private let interval: Double
    private let values: [Double]
    /// The slope at each of them, per interval.
    private let slopes: [Double]

    static func frequency(of tone: Double) -> Double {
        // Notes go from 8 to 12544 Hz, and damaged files beyond that.
        (440 * pow(2, (tone - 69) / 12)).clamped(to: 5...13_000)
    }

    /// MIDI note numbers.
    static func bent(_ item: ResamplerItem) -> [Double] { item.bends.map { Double($0) / 100 + Double(item.tone) } }

    /// - Parameter start: where the bend starts, in seconds.
    init(_ item: ResamplerItem, start: Double) {
        self.start = start
        interval = item.bendInterval / 1000
        // hifisampler ends the bend with a point of its own.
        values = Self.bent(item) + [Double(item.tone)]
        slopes = Self.akimaSlopes(values)
    }

    /// As scipy.interpolate.Akima1DInterpolator has it, for points that are 1 apart. Empty for fewer than three.
    private static func akimaSlopes(_ values: [Double]) -> [Double] {
        let count = values.count
        guard count > 2 else { return [] }
        // Two more on either side.
        var steps = [0, 0] + (1..<count).map { values[$0] - values[$0 - 1] } + [0, 0]
        steps[1] = 2 * steps[2] - steps[3]
        steps[0] = 2 * steps[1] - steps[2]
        steps[count + 1] = 2 * steps[count] - steps[count - 1]
        steps[count + 2] = 2 * steps[count + 1] - steps[count]
        let changes = (1..<steps.count).map { abs(steps[$0] - steps[$0 - 1]) }
        let largest = (0..<count).map { changes[$0] + changes[$0 + 2] }.max()!
        return (0..<count).map { i in
            let before = changes[i], after = changes[i + 2]
            return before + after > 1e-9 * largest
                ? (after * steps[i + 1] + before * steps[i + 2]) / (before + after)
                : 0.5 * (steps[i + 3] + steps[i])
        }
    }

    /// MIDI note numbers.
    func tones(at times: [Double]) -> [Double] {
        times.map { time in
            let position = ((time - start) / interval).clamped(to: 0...Double(values.count - 1))
            guard values.count > 1 else { return values[0] }
            let index = min(Int(position), values.count - 2)
            let (x, y, step) = (position - Double(index), values[index], values[index + 1] - values[index])
            guard !slopes.isEmpty else { return y + step * x }
            let bend = slopes[index] + slopes[index + 1] - 2 * step
            return ((bend * x + step - slopes[index] - bend) * x + slopes[index]) * x + y
        }
    }
}
