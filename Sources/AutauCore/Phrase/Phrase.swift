// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Pipeline/PhraseSource.cs, Render/RenderPhrase.cs,
// Classic/ResamplerItem.cs
import Foundation

/// A run of phonemes without a gap: the unit of rendering. It holds everything rendering depends on,
/// so equal phrases sound the same.
public struct Phrase: Hashable, Sendable {
    /// One sample to cut out, stretch and place.
    struct Segment: Hashable {
        var alias: String
        var file: URL
        /// Milliseconds in the file; see `Oto`.
        var offset: Double
        var consonant: Double
        var cutoff: Double
        /// Milliseconds of the stretched sample that come before the phoneme and are left out.
        var skip: Double
        /// Length to stretch to, `skip` included.
        var stretchedLength: Double
        /// Where it goes, from the start of the phrase's audio.
        var position: Double
        var length: Double
        var fadeIn: Double
        var fadeOut: Double
        /// Percent.
        var velocity: Int
        var volume: Int
        /// The `P` flag: how far to bring the peak to a common level, in percent.
        var normalize: Int
        /// The `g` flag: positive for a deeper voice.
        var gender: Int
        /// The `B` flag: 50 for the breath of the sample.
        var breath: Int
        /// How much of the sample's own ups and downs of pitch to keep, in percent.
        var modulation: Int
        /// The envelope, when the recording is to be put there as it is.
        var direct: [PhonemePlace.EnvelopePoint]?
        var classic: ClassicItem?
    }

    /// Where the phrase's audio starts in the song, and how long it is, in milliseconds.
    public var startMs: Double
    public var lengthMs: Double
    var segments: [Segment]
    /// Hz, per frame of the engine the phrase is for.
    var f0: [Double]
    /// Per frame too; for Classic they are in the segments.
    var curves: SoundCurves?
    var gains: PhraseGains?

    /// The phrase without its place in the song: what its samples depend on.
    var sound: Phrase {
        // Moving a phrase changes the last digits of positions within it.
        func rounded(_ value: Double) -> Double { (value * 1e6).rounded() / 1e6 }
        var sound = self
        sound.startMs = 0
        sound.lengthMs = rounded(lengthMs)
        for i in segments.indices {
            sound.segments[i].skip = rounded(segments[i].skip)
            sound.segments[i].stretchedLength = rounded(segments[i].stretchedLength)
            sound.segments[i].position = rounded(segments[i].position)
            sound.segments[i].length = rounded(segments[i].length)
            sound.segments[i].fadeIn = rounded(segments[i].fadeIn)
            sound.segments[i].fadeOut = rounded(segments[i].fadeOut)
        }
        return sound
    }

    /// For the noise in the phrase: the same each time and wherever the phrase is, and another one for other phrases.
    var seed: UInt64 {
        // Hasher starts from another state in each process. This is FNV-1a.
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        func add(_ byte: UInt8) { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3 }
        // Moving a phrase changes the last digits, as in `sound`. Without them first, what is halfway between two steps
        // always goes to the same one.
        func add(_ value: Double) {
            let value = Int(clamping: ((value * 1e6).rounded() / 1e4).rounded())
            for shift in stride(from: 0, to: 64, by: 8) { add(UInt8(truncatingIfNeeded: value >> shift)) }
        }
        for segment in segments {
            segment.alias.utf8.forEach(add)
            add(segment.position)
            add(segment.length)
        }
        f0.forEach(add)
        return hash
    }

    /// How far from the start of the song a phrase may be.
    private static let maximumDistanceMs = 3.0 * 60 * 60 * 1000

    /// Splits a score into phrases. Notes that cannot be sung are left out and reported in `problems`.
    static func build(score: Score, voicebank: Voicebank, phonemizer: any Phonemizer,
                      engine: Renderer.Engine = .worldlineR) -> Plan {
        let score = score.limited
        let timeAxis = TimeAxis(tempos: score.tempos)
        let layout = NoteLayout.build(score.notes, timeAxis: timeAxis)
        let all = Phoneme.build(score: score, layout: layout, timeAxis: timeAxis, voicebank: voicebank, phonemizer: phonemizer)
        var problems = layout.indices.filter { layout[$0].overlapsPrevious }.map { RenderProblem(noteIndex: $0, kind: .overlappingNote) }
        problems += all.compactMap { phoneme in
            phoneme.problem.map { problem in
                RenderProblem(noteIndex: phoneme.noteIndex, kind: problem == .unknownAlias ? .unknownAlias(phoneme.alias) : .noDuration)
            }
        }
        let phonemes = all.filter { $0.problem == nil }
        var phrases: [Phrase] = [], notes: [ClosedRange<Int>] = []
        var start = 0
        for end in phonemes.indices.map({ $0 + 1 }) where end == phonemes.count || phonemes[end - 1].end != phonemes[end].position {
            let first = phonemes[start], last = phonemes[end - 1]
            if last.endMs - first.positionMs + first.preutter <= engine.worldline.longestPhraseMs, max(abs(first.positionMs), abs(last.endMs)) <= maximumDistanceMs {
                phrases.append(Phrase(phonemes[start..<end], score: score, layout: layout, timeAxis: timeAxis, engine: engine))
                // Those that only go on with the one before have no phonemes.
                let following = layout.indices[(last.noteIndex + 1)...].prefix { layout[$0].extends != nil }
                notes.append(min(first.noteIndex, last.noteIndex)...(following.last ?? max(first.noteIndex, last.noteIndex)))
            } else {
                problems.append(RenderProblem(noteIndex: first.noteIndex, kind: .tooLong))
            }
            start = end
        }
        return Plan(phrases: phrases, notes: notes, problems: problems.sorted { $0.noteIndex < $1.noteIndex }, phonemes: phonemes.map(PhonemePlace.init))
    }

    /// What a score comes to with a voicebank.
    struct Plan {
        var phrases: [Phrase]
        /// Those that each phrase has.
        var notes: [ClosedRange<Int>]
        var problems: [RenderProblem]
        /// Those that are sung, in order of time.
        var phonemes: [PhonemePlace]
    }

    /// Beyond the highest MIDI note.
    static let maximumFrequency = 13_000.0

    private init(_ phonemes: ArraySlice<Phoneme>, score: Score, layout: [NoteLayout], timeAxis: TimeAxis, engine: Renderer.Engine) {
        let first = phonemes.first!
        let last = phonemes.last!
        let start = first.positionMs - first.preutter
        startMs = start
        lengthMs = last.endMs - first.positionMs + first.preutter
        segments = phonemes.map { Segment($0, score: score, phraseStart: start) }

        // Pitch bends reach over from the notes next to the phrase.
        var notes = Array(first.noteIndex...last.noteIndex)
        while let next = notes.last.map({ $0 + 1 }), next < layout.count, layout[next].extends != nil {
            notes.append(next)
        }
        if let index = notes.first, index > 0, layout[index - 1].end == layout[index].position {
            notes.insert(index - 1, at: 0)
        }
        if let index = notes.last, index + 1 < layout.count, layout[index].end == layout[index + 1].position {
            notes.append(index + 1)
        }
        let leading = max(0, timeAxis.tick(atMilliseconds: first.positionMs) - timeAxis.tick(atMilliseconds: start))
        let pitchStart = first.position - leading
        let pitches = PitchCurve.sample(layout, indices: notes, start: pitchStart,
                                        count: (last.end - pitchStart) / PitchCurve.interval + 1, timeAxis: timeAxis,
                                        deviation: score.pitchDeviation)
        gains = PhraseGains(score[.dynamics], notes: layout, indices: notes, start: pitchStart, count: pitches.count, timeAxis: timeAxis,
                            phraseStart: start)
        let takesGrowl = if case let .classic(resampler, _) = engine { resampler != nil } else { false }
        let drawn = SoundCurves(score, start: pitchStart, count: pitches.count, takesGrowl: takesGrowl)
        if case let .classic(resampler, wavtool) = engine {
            for (index, phoneme) in phonemes.enumerated() {
                segments[index].classic = ClassicItem(segments[index], phoneme: phoneme, score: score, pitches: pitches, curves: drawn,
                                                      phraseStart: start, pitchStart: pitchStart, timeAxis: timeAxis,
                                                      wavtool: wavtool, isForWorldline: resampler == nil)
            }
        }
        let frameMs = engine.worldline.frameMs
        let indices = (0..<Int((lengthMs / frameMs).rounded(.up))).map { frame in
            let tick = timeAxis.tick(atMilliseconds: start + Double(frame) * frameMs) - pitchStart
            return max(0, tick / PitchCurve.interval)
        }
        if case .classic = engine {} else {
            curves = drawn?.map { values in indices.map { values[min($0, values.count - 1)] } }
        }
        f0 = indices.map { index in
            index < pitches.count ? min(MusicMath.toneToFrequency(Double(pitches[index]) * 0.01), Self.maximumFrequency) : 0
        }
    }
}

private extension Phrase.Segment {
    init(_ phoneme: Phoneme, score: Score, phraseStart: Double) {
        let oto = phoneme.oto!
        // By way of Float, as in OpenUtau, for the same whole percents.
        velocity = Int(score.value(.velocity, of: phoneme.settings) * 0.01 * 100)
        volume = Int(score.value(.volume, of: phoneme.settings) * 0.01 * 100)
        normalize = Int(score.value(.normalize, of: phoneme.settings))
        gender = Int(score.value(.gender, of: phoneme.settings))
        breath = Int(score.value(.breath, of: phoneme.settings))
        modulation = Int(score.value(.modulation, of: phoneme.settings))
        if score.value(.direct, of: phoneme.settings) > 0 {
            // Fades that are longer than the sound would put points behind its end.
            let start = phoneme.envelope[0].x, end = max(start, phoneme.envelope[4].x)
            direct = phoneme.envelope.map { .init(x: $0.x.clamped(to: start...end) - start, y: $0.y / 100) }
        }
        alias = phoneme.alias
        file = oto.file

        let stretch = pow(2, 1 - Double(velocity) * 0.01)
        // A preutterance longer than the oto's takes in the audio before the offset, as far as there is any.
        let pulled = (phoneme.preutter / stretch - oto.preutter).roundedToThousandth.clamped(to: 0...max(0, oto.offset))
        offset = oto.offset - pulled
        consonant = oto.consonant + pulled
        cutoff = oto.cutoff < 0 ? oto.cutoff - pulled : oto.cutoff
        skip = (oto.preutter + pulled) * stretch - phoneme.preutter
        let needed = phoneme.durationMs + phoneme.preutter - phoneme.tailIntrude + phoneme.tailOverlap + skip
        stretchedLength = (max(needed, consonant) / 50 + 0.5).rounded(.up) * 50

        let envelope = phoneme.envelope
        position = phoneme.positionMs - phoneme.preutter - phraseStart
        length = Double(envelope[4].x - envelope[0].x)
        fadeIn = Double(envelope[1].x - envelope[0].x)
        fadeOut = Double(envelope[4].x - envelope[3].x)
    }
}

/// Where a sound of a note went, for showing it and changing it by hand.
public struct PhonemePlace: Hashable, Sendable {
    /// Milliseconds from `positionMs`, and percent.
    public struct EnvelopePoint: Hashable, Sendable {
        public var x: Float
        public var y: Float

        package init(x: Float, y: Float) {
            self.x = x
            self.y = y
        }
    }

    /// Index into the score's notes.
    public var noteIndex: Int
    /// Which of the note's sounds it is, as in `PhonemeChange`.
    public var index: Int
    public var alias: String
    /// In ticks, with the change to it.
    public var position: Int
    public var duration: Int
    /// Milliseconds from the start of the song.
    public var positionMs: Double
    public var endMs: Double
    /// Milliseconds, with the changes to them.
    public var preutter: Double
    public var overlap: Double
    /// Start, end of the fade-in, start of the sound proper, start of the fade-out, end.
    public var envelope: [EnvelopePoint]

    package init(noteIndex: Int, index: Int = 0, alias: String, position: Int, duration: Int, positionMs: Double, endMs: Double,
                 preutter: Double, overlap: Double, envelope: [EnvelopePoint]) {
        self.noteIndex = noteIndex
        self.index = index
        self.alias = alias
        self.position = position
        self.duration = duration
        self.positionMs = positionMs
        self.endMs = endMs
        self.preutter = preutter
        self.overlap = overlap
        self.envelope = envelope
    }

    init(_ phoneme: Phoneme) {
        noteIndex = phoneme.noteIndex
        index = phoneme.change.index
        alias = phoneme.alias
        position = phoneme.position
        duration = phoneme.duration
        positionMs = phoneme.positionMs
        endMs = phoneme.endMs
        preutter = phoneme.preutter
        overlap = phoneme.overlap
        envelope = phoneme.envelope.map { EnvelopePoint(x: $0.x, y: $0.y) }
    }
}

/// A note that could not be sung as written.
public struct RenderProblem: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case unknownAlias(String)
        case overlappingNote
        case noDuration
        case unreadableSample(String)
        /// The phrase from this note on is too long to render, or too far from the start of the song.
        case tooLong
    }
    /// Index into the score's notes.
    public var noteIndex: Int
    public var kind: Kind
}
