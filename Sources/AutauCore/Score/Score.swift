import Foundation

/// A single voice part: notes with lyrics on a tick grid of 480 per quarter note.
public struct Score: Codable, Hashable, Sendable {
    public var name: String
    public var tempos: [TempoChange]
    /// In order of position.
    public var notes: [Note]
    /// Values for notes that do not set their own.
    public var defaultExpressions: [NoteExpression: Float]
    /// For notes that do not have their own; "" is the main one.
    public var voiceColor = ""
    /// The voicebank a UST names. Informational; the caller picks the voicebank.
    public var voiceDirectory: String?
    public var pitchDeviation: DrawnCurve
    /// What was drawn, each as the difference from the usual value.
    public private(set) var curves: [CurveExpression: DrawnCurve] = [:]

    public init(name: String = "", tempos: [TempoChange] = [.init(position: 0, bpm: 120)], notes: [Note] = [],
                defaultExpressions: [NoteExpression: Float] = [:], voiceDirectory: String? = nil, pitchDeviation: DrawnCurve = .init()) {
        self.name = name
        self.tempos = tempos
        self.notes = notes
        self.defaultExpressions = defaultExpressions
        self.voiceDirectory = voiceDirectory
        self.pitchDeviation = pitchDeviation
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        tempos = try container.decode([TempoChange].self, forKey: .tempos)
        notes = try container.decode([Note].self, forKey: .notes)
        defaultExpressions = try container.decode([NoteExpression: Float].self, forKey: .defaultExpressions)
        voiceDirectory = try container.decodeIfPresent(String.self, forKey: .voiceDirectory)
        // Songs saved before there were these have none.
        voiceColor = try container.decodeIfPresent(String.self, forKey: .voiceColor) ?? ""
        pitchDeviation = try container.decodeIfPresent(DrawnCurve.self, forKey: .pitchDeviation) ?? DrawnCurve()
        for (expression, curve) in try container.decodeIfPresent([CurveExpression: DrawnCurve].self, forKey: .curves) ?? [:] {
            self[expression] = curve
        }
    }

    /// The difference from the usual value; nothing drawn is an empty curve.
    public subscript(expression: CurveExpression) -> DrawnCurve {
        get { curves[expression] ?? DrawnCurve() }
        set {
            let range = expression.range.lowerBound - expression.usual...expression.range.upperBound - expression.usual
            let curve = newValue.limited(to: range)
            curves[expression] = curve.isEmpty ? nil : curve
        }
    }

    func value(_ expression: NoteExpression, of note: Note) -> Float {
        note.expressions[expression] ?? defaultExpressions[expression] ?? expression.defaultValue
    }

    /// In order and with numbers that arithmetic can take, whatever a file said. Songs do not come near the limits.
    public var limited: Score {
        func limited(_ expressions: [NoteExpression: Float]) -> [NoteExpression: Float] {
            expressions.reduce(into: [:]) { $0[$1.key] = $1.value.clamped(to: $1.key.range) }
        }
        var score = self
        score.defaultExpressions = limited(defaultExpressions)
        for i in notes.indices {
            let note = notes[i]
            score.notes[i].position = note.position.clamped(to: -(1 << 31)...1 << 31)
            score.notes[i].duration = note.duration.clamped(to: -(1 << 31)...1 << 31)
            score.notes[i].tone = note.tone.clamped(to: -1000...1000)
            score.notes[i].tuning = note.tuning.clamped(to: -100_000...100_000)
            score.notes[i].pitchPoints = note.pitchPoints.map { point in
                PitchPoint(x: point.x.clamped(to: -1e7...1e7), y: point.y.clamped(to: -1e5...1e5), shape: point.shape)
            }
            let vibrato = note.vibrato
            score.notes[i].vibrato = Vibrato(length: vibrato.length, period: vibrato.period, depth: vibrato.depth, fadeIn: vibrato.fadeIn,
                                             fadeOut: vibrato.fadeOut, shift: vibrato.shift, drift: vibrato.drift, volumeLink: vibrato.volumeLink)
            score.notes[i].expressions = limited(note.expressions)
            score.notes[i].phonemeChanges = note.phonemeChanges.map(\.limited)
        }
        // Sorting is stable.
        score.notes.sort { $0.position < $1.position }
        // One tempo at each place, the last one given for it, and always one at the start.
        score.tempos = [TempoChange(position: 0, bpm: 120)]
        for tempo in tempos.sorted(by: { $0.position < $1.position }) where tempo.position >= 0 && tempo.bpm.isFinite && tempo.bpm > 0 {
            if score.tempos.last?.position == tempo.position { score.tempos.removeLast() }
            score.tempos.append(tempo)
        }
        return score
    }
}

/// Per-note parameters. Units and ranges are OpenUtau's, but for the usual breath, which is UTAU's.
public enum NoteExpression: String, Codable, Hashable, Sendable, CaseIterable, CodingKeyRepresentable {
    case velocity, volume, attack, decay, modulation, gender, breath, lowpass, normalize

    /// Classic worldline flags Mt, Mb and Mv. Mb is independent of the UTAU B flag.
    case tension, breathiness, voicing

    /// Which of a voicebank's sounds are taken: those for a pitch some semitones away, and those with a number behind,
    /// such as "か2". The pitch that is sung stays.
    case toneShift, alternate

    /// Above 0, the recording goes into the song as it is, without the pitch and the length of the note. For breaths and the like.
    case direct

    public var range: ClosedRange<Float> {
        switch self {
        case .velocity, .volume, .attack: 0...200
        case .gender, .tension, .breathiness: -100...100
        case .decay, .modulation, .breath, .lowpass, .normalize, .voicing: 0...100
        case .toneShift: -36...36
        case .alternate: 0...16
        case .direct: 0...1
        }
    }

    public var defaultValue: Float {
        switch self {
        case .velocity, .volume, .attack, .voicing: 100
        case .normalize: 86
        case .breath: 50
        case .decay, .modulation, .gender, .lowpass, .tension, .breathiness, .toneShift, .alternate, .direct: 0
        }
    }

    /// The UTAU flag that sets it.
    init?(flag: String) {
        switch flag {
        case "g": self = .gender
        case "B": self = .breath
        case "H": self = .lowpass
        case "P": self = .normalize
        case "Mt": self = .tension
        case "Mb": self = .breathiness
        case "Mv": self = .voicing
        default: return nil
        }
    }
}

public struct Note: Codable, Hashable, Sendable {
    /// In ticks.
    public var position: Int
    public var duration: Int
    /// MIDI note number; 60 is C4.
    public var tone: Int
    /// A lyric starting with "+" continues the note before it.
    public var lyric: String
    /// In cents.
    public var tuning: Int
    public var pitchPoints: [PitchPoint]
    /// Whether the first pitch point starts from the pitch of the note before it.
    public var snapsFirstPitchPoint: Bool
    public var vibrato: Vibrato
    public var expressions: [NoteExpression: Float]
    /// nil for that of the song.
    public var voiceColor: String?
    /// Changes to the sounds that are made of the lyric, at most one for each.
    public var phonemeChanges: [PhonemeChange]

    public init(position: Int, duration: Int, tone: Int, lyric: String, tuning: Int = 0,
                pitchPoints: [PitchPoint] = PitchPoint.defaults, snapsFirstPitchPoint: Bool = true,
                vibrato: Vibrato = .init(), expressions: [NoteExpression: Float] = [:], voiceColor: String? = nil,
                phonemeChanges: [PhonemeChange] = []) {
        self.position = position
        self.duration = duration
        self.tone = tone
        self.lyric = lyric
        self.tuning = tuning
        self.pitchPoints = pitchPoints
        self.snapsFirstPitchPoint = snapsFirstPitchPoint
        self.vibrato = vibrato
        self.expressions = expressions
        self.voiceColor = voiceColor
        self.phonemeChanges = phonemeChanges
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        position = try container.decode(Int.self, forKey: .position)
        duration = try container.decode(Int.self, forKey: .duration)
        tone = try container.decode(Int.self, forKey: .tone)
        lyric = try container.decode(String.self, forKey: .lyric)
        tuning = try container.decode(Int.self, forKey: .tuning)
        pitchPoints = try container.decode([PitchPoint].self, forKey: .pitchPoints)
        snapsFirstPitchPoint = try container.decode(Bool.self, forKey: .snapsFirstPitchPoint)
        vibrato = try container.decode(Vibrato.self, forKey: .vibrato)
        expressions = try container.decode([NoteExpression: Float].self, forKey: .expressions)
        // Songs saved before there were these have none.
        voiceColor = try container.decodeIfPresent(String.self, forKey: .voiceColor)
        phonemeChanges = try container.decodeIfPresent([PhonemeChange].self, forKey: .phonemeChanges) ?? []
    }

    /// Aliases that were chosen for another lyric go with it.
    public mutating func setLyric(_ lyric: String) {
        guard lyric != self.lyric else { return }
        self.lyric = lyric
        for i in phonemeChanges.indices { phonemeChanges[i].alias = nil }
        phonemeChanges.removeAll(where: \.isEmpty)
    }

    public var end: Int { position + duration }
    var adjustedTone: Float { Float(tone) + Float(tuning) / 100 }
}

/// What was changed by hand about one of the sounds of a note: where it is and how it goes over from the one before.
public struct PhonemeChange: Codable, Hashable, Sendable {
    /// Which sound; see `PhonemizedAlias`.
    public var index: Int
    /// To sing in place of the one that was found.
    public var alias: String?
    /// Ticks to move it by.
    public var offset: Int
    /// Milliseconds to add to what follows from oto.ini and the time there is.
    public var preutter: Float
    public var overlap: Float
    /// Milliseconds by which fading in takes longer, and fading out starts earlier.
    public var attackTime: Float
    public var releaseTime: Float

    public init(index: Int, alias: String? = nil, offset: Int = 0, preutter: Float = 0, overlap: Float = 0, attackTime: Float = 0,
                releaseTime: Float = 0) {
        self.index = index
        self.alias = alias
        self.offset = offset
        self.preutter = preutter
        self.overlap = overlap
        self.attackTime = attackTime
        self.releaseTime = releaseTime
    }

    public var isEmpty: Bool { self == PhonemeChange(index: index) }

    var limited: PhonemeChange {
        func limited(_ value: Float) -> Float { value.clamped(to: -10_000...10_000) }
        return PhonemeChange(index: index, alias: alias, offset: offset.clamped(to: -1_000_000...1_000_000), preutter: limited(preutter),
                             overlap: limited(overlap), attackTime: limited(attackTime), releaseTime: limited(releaseTime))
    }
}

public struct PitchPoint: Codable, Hashable, Sendable {
    /// How the pitch moves on to the next point.
    public enum Shape: String, Codable, Sendable {
        case sineInOut, linear, sineIn, sineOut
    }

    /// Milliseconds from the start of the note.
    public var x: Float
    /// Tenths of a semitone from the tone of the note.
    public var y: Float
    public var shape: Shape

    public init(x: Float, y: Float, shape: Shape = .sineInOut) {
        self.x = x
        self.y = y
        self.shape = shape
    }

    public static let defaults = [PitchPoint(x: -40, y: 0), PitchPoint(x: 40, y: 0)]
}

public struct Vibrato: Codable, Hashable, Sendable {
    /// Percentage of the note, from its end. 0 is no vibrato.
    public private(set) var length: Float = 0
    /// Milliseconds.
    public private(set) var period: Float = 175
    /// Cents.
    public private(set) var depth: Float = 25
    /// Percentage of the vibrato.
    public private(set) var fadeIn: Float = 10
    public private(set) var fadeOut: Float = 10
    /// Percentage of the period.
    public private(set) var shift: Float = 0
    /// Percentage of the depth, moving the whole vibrato up or down.
    public private(set) var drift: Float = 0
    /// How much quieter it gets where the vibrato is low, in percent.
    public private(set) var volumeLink: Float = 0

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        length = try container.decode(Float.self, forKey: .length)
        period = try container.decode(Float.self, forKey: .period)
        depth = try container.decode(Float.self, forKey: .depth)
        fadeIn = try container.decode(Float.self, forKey: .fadeIn)
        fadeOut = try container.decode(Float.self, forKey: .fadeOut)
        shift = try container.decode(Float.self, forKey: .shift)
        drift = try container.decode(Float.self, forKey: .drift)
        volumeLink = try container.decodeIfPresent(Float.self, forKey: .volumeLink) ?? 0
    }

    /// Out-of-range values are clamped; `fadeIn` gives way when both fades do not fit, as in OpenUtau.
    public init(length: Float, period: Float = 175, depth: Float = 25, fadeIn: Float = 10, fadeOut: Float = 10,
                shift: Float = 0, drift: Float = 0, volumeLink: Float = 0) {
        self.length = length.clamped(to: 0...100)
        self.period = period.clamped(to: 5...500)
        self.depth = depth.clamped(to: 5...200)
        self.fadeOut = fadeOut.clamped(to: 0...100)
        self.fadeIn = min(fadeIn.clamped(to: 0...100), 100 - self.fadeOut)
        self.shift = shift.clamped(to: 0...100)
        self.drift = drift.clamped(to: -100...100)
        self.volumeLink = abs(volumeLink).clamped(to: 0...100)
    }
}

extension Comparable {
    package func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
