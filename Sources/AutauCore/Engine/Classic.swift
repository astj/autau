// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Classic/ResamplerItem.cs,
// Render/Worldline.cs (Resample), Classic/SharpWavtool.cs (simple), Format/Wave.cs
import COuWavtool
import Foundation

/// Additional inputs for a single Classic resample and for its place in the phrase. Keep them in the phrase's sound key.
struct ClassicItem: Hashable, Sendable {
    struct Point: Hashable, Sendable {
        let x: Float
        let y: Float
    }

    let points: [Point]
    let offset: Int
    let skipSamples: Int
    /// Where convergence measures the phase of both fades.
    private var frequencies = [0.0, 0.0]
    let wavtool: Renderer.Wavtool

    fileprivate struct Flags: Hashable, Sendable {
        let tension, breathiness, voicing: Int

        init(score: Score, note: Note) {
            func value(_ parameter: NoteExpression) -> Int {
                let raw = score.value(parameter, of: note)
                return Int(raw.isFinite ? raw.clamped(to: parameter.range) : parameter.defaultValue)
            }
            tension = value(.tension)
            breathiness = value(.breathiness)
            voicing = value(.voicing)
        }
    }
    private let flags: Flags

    /// The pitch of the note, as the resampler takes it.
    fileprivate enum Pitch: Hashable, Sendable {
        /// Hz, per WORLD frame.
        case frequencies([Double])
        /// Cents from the tone, and the milliseconds from one to the next.
        case bends([Int], tone: Int, interval: Double)

        var bytes: Int {
            switch self {
            case let .frequencies(values): values.count * MemoryLayout<Double>.stride
            case let .bends(values, _, _): values.count * MemoryLayout<Int>.stride
            }
        }
    }

    /// Whether it is for the built-in resampler.
    var isForWorldline: Bool {
        if case .frequencies = pitch { true } else { false }
    }

    /// Inputs to the resampler only. Placement, phase correction and the envelope belong to the wavtool.
    struct ResampleKey: Hashable, Sendable {
        let file: URL
        let offset, consonant, cutoff, stretchedLength: Double
        let velocity, volume, normalize, gender: Int
        fileprivate let flags: Flags
        fileprivate let pitch: Pitch
        fileprivate let curves: SoundCurves?

        var pitchBytes: Int { pitch.bytes + (curves?.bytes ?? 0) }
    }

    func resampleKey(for segment: Phrase.Segment) -> ResampleKey {
        ResampleKey(file: segment.file, offset: segment.offset, consonant: segment.consonant,
                    cutoff: segment.cutoff, stretchedLength: segment.stretchedLength,
                    velocity: segment.velocity, volume: segment.volume, normalize: segment.normalize,
                    gender: segment.gender, flags: flags, pitch: pitch, curves: curves)
    }

    private let pitch: Pitch
    /// Per WORLD frame for the built-in resampler, and on the grid of the bends for others.
    private let curves: SoundCurves?
    private let startMs: Double

    private static let padding = 2
    /// Whether the resampler would have to make far more than what is heard of the note. Damaged oto entries ask for it.
    let isTooLong: Bool
    /// Above it, pitch gets coarser than every five ticks. Nothing is this fast, but damaged files say so.
    private static let maximumBendTempo = 2000.0

    init(_ segment: Phrase.Segment, phoneme: Phoneme, score: Score, pitches: [Float], curves drawn: SoundCurves?, phraseStart: Double,
         pitchStart: Int, timeAxis: TimeAxis, wavtool: Renderer.Wavtool, isForWorldline: Bool) {
        self.wavtool = wavtool
        flags = Flags(score: score, note: phoneme.settings)
        // The envelope truncates the skip, while placement rounds it.
        let skip = segment.skip * 44100 / 1000
        let position = Int((segment.position * 44100 / 1000).roundedToEven)
        skipSamples = Int(skip.roundedToEven)
        offset = position - skipSamples
        let shift = -Double(phoneme.envelope[0].x)
        points = phoneme.envelope.map { point in
            Point(x: Float((Double(point.x) + shift) * 44100 / 1000) + Float(Int(skip)), y: point.y / 100)
        }
        if wavtool == .convergence {
            func frequency(at sample: Int) -> Double {
                let ms = Float(sample) / 44100 * 1000
                let tick = timeAxis.tick(atMilliseconds: phraseStart + Double(ms))
                let index = Int((Double(tick - pitchStart) / Double(PitchCurve.interval)).roundedToEven)
                let tone = pitches[index.clamped(to: 0...(pitches.count - 1))] / 100
                return min(MusicMath.toneToFrequency(Double(tone)), Phrase.maximumFrequency)
            }
            var note = Self.note(points, offset: offset, skip: skipSamples, frequencies: frequencies), positions: [Int32] = [0, 0]
            OuWavtoolFrequencyPositions(&note, Int32(clamping: Int(segment.stretchedLength * 44100 / 1000)), &positions)
            frequencies = positions.map { frequency(at: Int($0)) }
        }

        let frameMs = Worldline.r.frameMs
        let offsetFraction = segment.offset - floor(segment.offset / frameMs) * frameMs
        let start = Double(Self.padding) * frameMs + offsetFraction
        startMs = start

        // The resampler's five-tick grid has a single tempo even across a tempo change.
        let adjustedTempo = timeAxis.adjustedTempo(from: phoneme.position, to: phoneme.end)
        let tempo = isForWorldline ? adjustedTempo : min(adjustedTempo, Self.maximumBendTempo)
        let resolution = Double(TimeAxis.ticksPerQuarter)
        let interval = Double(PitchCurve.interval)
        let step = 60_000 * interval / (tempo * resolution)
        let origin = phoneme.positionMs - (phoneme.preutter + segment.skip)
        let duration = phoneme.positionMs + Double(phoneme.envelope[4].x) - origin
        let count = max(0, Int(clamping: ceil(tempo * resolution * duration / 60_000 / interval)))
        let firstTick = timeAxis.floorTick(atMilliseconds: phraseStart)
        let tone = Double(phoneme.settings.tone)

        /// Of what the phrase has every five ticks.
        func value(_ index: Int, of values: (Int) -> Double) -> Double {
            let ms = origin + Double(index) * step
            let tick = timeAxis.floorTick(atMilliseconds: ms)
            let interval = PitchCurve.interval
            let position = (Double(tick - firstTick) / Double(interval)).clamped(to: 0...Double(pitches.count - 1))
            let lower = Int(position)
            let upper = Int(ceil(position))
            let width = timeAxis.milliseconds(atTick: tick + interval) - timeAxis.milliseconds(atTick: tick)
            let alpha = (ms - timeAxis.milliseconds(atTick: firstTick + lower * interval)) / width
            return values(lower) + (values(upper) - values(lower)) * alpha
        }
        // Only sample the two bends needed at each WORLD frame. At high tempos the grid can be very large.
        func bend(_ index: Int) -> Double { (value(index) { Double(pitches[$0]) } - tone * 100).roundedToEven }

        isTooLong = !(segment.stretchedLength < segment.length + 60_000)
        guard isForWorldline else {
            let bends = isTooLong ? [] : (0..<count).map { Int(clamping: bend($0)) }
            pitch = .bends(bends, tone: phoneme.settings.tone, interval: step)
            // Those that change nothing here are left out, which keeps the cache key of the note.
            let sampled = isTooLong ? nil : drawn?.map { values in
                let part = (0..<count).map { index in value(index) { values[$0] } }
                return part.contains { $0 != 0 } ? part : []
            }
            curves = sampled?.isEmpty == false ? sampled : nil
            return
        }

        let frames = isTooLong ? 0 : Int(ceil(segment.stretchedLength / frameMs)) + 2 * Self.padding
        let bendStep = 60_000 / tempo / resolution * interval
        /// Between two of what the resampler gets every five ticks; 0 where it gets nothing.
        func atFrame(_ frame: Int, _ value: (Int) -> Double) -> Double {
            guard count > 0 else { return 0 }
            let position = ((Double(frame) * frameMs - start) / bendStep).clamped(to: 0...Double(count - 1))
            let index = Int(position)
            let fraction = position - Double(index)
            return value(index) * (1 - fraction) + value(Int(ceil(position))) * fraction
        }
        pitch = .frequencies((0..<frames).map { min(MusicMath.toneToFrequency(tone + atFrame($0, bend) * 0.01), Phrase.maximumFrequency) })
        curves = drawn?.map { values in (0..<frames).map { atFrame($0) { index in value(index) { values[$0] } } } }
    }

    /// For a resampler that is not built in.
    func item(for segment: Phrase.Segment, source: SourceSample, f0: @escaping @Sendable (Int) -> [Double],
              harmonic: @escaping @Sendable (HarmonicSeparator) throws -> [Float]) -> ResamplerItem? {
        guard case let .bends(bends, tone, interval) = pitch else { return nil }
        func units(_ path: KeyPath<SoundCurves, [Double]>, _ scale: Double, _ usual: Double = 0) -> [Float] {
            curves?[keyPath: path].map { Float($0 * scale + usual) } ?? []
        }
        let drawn = ResamplerItem.Curves(gender: units(\.gender, 200), tension: units(\.tension, 200),
                                         breathiness: units(\.breathiness, 200), voicing: units(\.voicing, 100, 100),
                                         growl: units(\.growl, 100))
        return ResamplerItem(samples: source.samples, peak: source.peak, offset: segment.offset, consonant: segment.consonant,
                             cutoff: segment.cutoff, length: segment.stretchedLength, tone: tone, bends: bends, bendInterval: interval,
                             velocity: segment.velocity, volume: segment.volume, normalize: segment.normalize, gender: segment.gender,
                             tension: flags.tension, breathiness: flags.breathiness, voicing: flags.voicing,
                             curves: drawn, makeF0: f0, makeHarmonic: harmonic)
    }

    /// With the built-in resampler. Nothing when the item is not for it.
    func resample(_ segment: Phrase.Segment, source: SourceSample, cache: AnalysisCache) throws -> [Float]? {
        guard case let .frequencies(pitch) = pitch else { return nil }
        // The resampler refuses this, unlike the phrase synthesizers.
        let totalMs = Double(source.samples.count) / Double(Worldline.sampleRate) * 1000
        let endMs = segment.cutoff < 0 ? segment.offset - segment.cutoff : totalMs - segment.cutoff
        if endMs > totalMs + 0.1 { throw PhraseSynthesizer.Failure.cutoffExceedsDuration }
        let synthesizer = try PhraseSynthesizer(source.engine)
        try synthesizer.setNote(segment, frames: -Self.padding..<(pitch.count - Self.padding),
                                breathiness: 0.5 + Double(flags.breathiness) * 0.005, source: source, cache: cache)
        try synthesizer.setPitch(pitch)
        if let curves { try synthesizer.setCurves(curves) }
        let f0 = synthesizer.f0
        let voiced = Double(f0.count { $0 > 40 }) / Double(f0.count)
        let audio = try synthesizer.synthesize(tension: 0.5 + Double(flags.tension) * 0.005,
                                               voicing: Double(flags.voicing) * 0.01)
        let first = min(audio.count, Int(startMs * 44100 / 1000))
        let end = min(audio.count, first + Int(segment.stretchedLength * 44100 / 1000))
        let output = audio[first..<end]

        // Classic normalizes after synthesis. Use the file peak for mostly unvoiced samples.
        let gain = ResamplerItem.levelingGain(peak: Double(output.lazy.map(abs).max() ?? 0), filePeak: Double(source.peak),
                                              voicedRatio: voiced, amount: segment.normalize)
        let volume = Double(segment.volume) * 0.01
        return output.map { Float(Double($0) * gain * volume) }
    }

    /// The two tools exchange signed 16-bit PCM in OpenUtau.
    static func quantized(_ samples: [Float]) -> [Float] {
        var samples = samples
        OuQuantize(&samples, Int32(samples.count))
        return samples
    }

    var note: OuWavtoolNote { Self.note(points, offset: offset, skip: skipSamples, frequencies: frequencies) }

    private static func note(_ points: [Point], offset: Int, skip: Int, frequencies: [Double]) -> OuWavtoolNote {
        func point(_ i: Int) -> OuEnvelopePoint { OuEnvelopePoint(x: points[i].x, y: points[i].y) }
        return OuWavtoolNote(offset: Int32(clamping: offset), skip: Int32(clamping: skip),
                             envelope: (point(0), point(1), point(2), point(3), point(4)), frequencies: (frequencies[0], frequencies[1]))
    }
}

/// Puts the notes of one phrase together.
final class WavtoolMixer {
    private let tool: OpaquePointer

    init(_ wavtool: Renderer.Wavtool) {
        let kind = switch wavtool {
        case .simple: OU_WAVTOOL_SIMPLE
        case .convergence: OU_WAVTOOL_CONVERGENCE
        case .coalesce: OU_WAVTOOL_COALESCE
        }
        tool = OuWavtoolCreate(kind)
    }

    deinit { OuWavtoolFree(tool) }

    func add(_ samples: [Float], item: ClassicItem) -> Bool {
        var note = item.note
        return OuWavtoolAdd(tool, &note, samples, Int32(samples.count)) == 1
    }

    func finish() -> [Float] {
        let count = Int(OuWavtoolFinish(tool))
        return Array(UnsafeBufferPointer(start: OuWavtoolSamples(tool), count: count))
    }
}
