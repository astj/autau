// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Render/RenderPhrase.cs, Pipeline/PhraseSource.cs (EvaluateVolume)
import Foundation

/// What the audio of a phrase is multiplied with.
struct PhraseGains: Hashable {
    /// Reached one after the other in straight lines.
    var values: [Float]
    /// Samples from the start of the phrase, where the value after each is reached.
    var ends: [Int32]

    /// nil where nothing changes the volume.
    /// - Parameter start: the tick of the first of `count` values, `PitchCurve.interval` apart.
    init?(_ curve: DrawnCurve, notes: [NoteLayout], indices: [Int], start: Int, count: Int, timeAxis: TimeAxis, phraseStart: Double) {
        let linked = indices.filter { notes[$0].note.vibrato.length > 0 && notes[$0].note.vibrato.volumeLink > 0 }
        guard !curve.isEmpty || !linked.isEmpty else { return nil }
        values = curve.values(from: start, count: count).map(CurveExpression.gain)
        for i in linked { Self.addVibrato(of: notes[i], to: &values, start: start) }
        guard values.contains(where: { $0 != 1 }) else { return nil }
        ends = (1...max(1, count)).prefix(count).map { i in
            // The last digits depend on where in the song the phrase is.
            let ms = ((timeAxis.milliseconds(atTick: start + i * PitchCurve.interval) - phraseStart) * 1e6).rounded() / 1e6
            return Int32(clamping: Int(clamping: ms / 1000 * Double(Renderer.sampleRate)))
        }
    }

    private static func addVibrato(of note: NoteLayout, to values: inout [Float], start: Int) {
        let vibrato = note.note.vibrato, interval = PitchCurve.interval
        let first = max(0, Int((Float(note.position - start) / Float(interval)).rounded(.up)))
        let last = min(values.count, (note.end - start) / interval)
        guard first < last else { return }
        // As in `PitchCurve`, all in fractions of the note.
        let period = Float(Double(vibrato.period) / note.durationMs)
        let begin = 1 - vibrato.length / 100
        let fadeIn = vibrato.length / 100 * vibrato.fadeIn / 100
        let fadeOut = vibrato.length / 100 * vibrato.fadeOut / 100
        for i in first..<last {
            let x = Float(start + i * interval - note.position) / Float(note.duration)
            let t = (x - begin) / period + vibrato.shift / 100
            var reduction = (-Float(sin(2 * .pi * Double(t))) / 2 + 0.3) * vibrato.volumeLink / 100
            if x < begin {
                reduction = 0
            } else if x < begin + fadeIn {
                reduction *= (x - begin) / fadeIn
            } else if x > 1 - fadeOut {
                reduction *= (1 - x) / fadeOut
            }
            values[i] *= 1 - reduction
        }
    }
}

/// What the drawn curves add to the sound of each frame, as the engine takes it. Empty for those that change nothing.
struct SoundCurves: Hashable {
    var gender: [Double] = []
    var tension: [Double] = []
    var breathiness: [Double] = []
    var voicing: [Double] = []
    var growl: [Double] = []

    private static var kinds: [(CurveExpression, WritableKeyPath<SoundCurves, [Double]>)] {
        [(.gender, \.gender), (.tension, \.tension), (.breathiness, \.breathiness), (.voicing, \.voicing),
         (.growl, \.growl)]
    }

    /// The curves of a phrase, `PitchCurve.interval` apart. nil when none of them changes anything there.
    /// - Parameter takesGrowl: whether what sings has growl; its curve is left out otherwise.
    init?(_ score: Score, start: Int, count: Int, takesGrowl: Bool) {
        for (expression, path) in Self.kinds where !score[expression].isEmpty && (takesGrowl || expression != .growl) {
            let values = score[expression].values(from: start, count: count)
            let unit = Double(1) / Double(expression == .voicing || expression == .growl ? 100 : 200)
            if values.contains(where: { $0 != 0 }) { self[keyPath: path] = values.map { Double($0) * unit } }
        }
        if isEmpty { return nil }
    }

    var isEmpty: Bool { Self.kinds.allSatisfy { self[keyPath: $0.1].isEmpty } }
    var bytes: Int { Self.kinds.map { self[keyPath: $0.1].count * MemoryLayout<Double>.stride }.reduce(0, +) }

    func map(_ body: ([Double]) -> [Double]) -> SoundCurves {
        var result = self
        for (_, path) in Self.kinds where !self[keyPath: path].isEmpty { result[keyPath: path] = body(self[keyPath: path]) }
        return result
    }
}
