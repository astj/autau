import AutauCore
import Foundation

/// The numbers of a vibrato that can be set, in UTAU's order and with OpenUtau's at the end.
enum VibratoValue: CaseIterable, Sendable {
    case length, period, depth, fadeIn, fadeOut, shift, drift, volumeLink

    /// Shorter vibratos than the lowest length are turned off instead.
    var range: ClosedRange<Float> {
        switch self {
        case .length: 5...100
        case .depth: 5...200
        case .period: 50...500
        case .fadeIn, .fadeOut, .shift, .volumeLink: 0...100
        case .drift: -100...100
        }
    }

    func value(in vibrato: Vibrato) -> Float {
        switch self {
        case .length: vibrato.length
        case .depth: vibrato.depth
        case .period: vibrato.period
        case .fadeIn: vibrato.fadeIn
        case .fadeOut: vibrato.fadeOut
        case .shift: vibrato.shift
        case .drift: vibrato.drift
        case .volumeLink: vibrato.volumeLink
        }
    }
}

extension Vibrato {
    /// What turning it on gives.
    static let usual = Vibrato(length: 60, period: 180, depth: 30, fadeIn: 20, fadeOut: 10)

    func with(_ value: Float, for kind: VibratoValue) -> Vibrato {
        func pick(_ other: VibratoValue, _ old: Float) -> Float { kind == other ? value : old }
        // The fade that is set stays as it is set, and the other one gives way.
        let fadeOut = kind == .fadeIn ? min(fadeOut, 100 - value) : pick(.fadeOut, fadeOut)
        return Vibrato(length: pick(.length, length), period: pick(.period, period), depth: pick(.depth, depth),
                       fadeIn: pick(.fadeIn, fadeIn), fadeOut: fadeOut, shift: pick(.shift, shift), drift: pick(.drift, drift),
                       volumeLink: pick(.volumeLink, volumeLink))
    }
}

/// What a voicebank lets notes choose from.
struct VoiceChoices: Equatable {
    /// Empty when there is only one.
    var colors: [String] = []
    /// With the values that make a difference.
    var expressions: [NoteExpression: ClosedRange<Float>] = [:]
    /// How its sounds were recorded, as far as the aliases tell.
    var kind = ""

    init() {}

    init(_ voicebank: Voicebank) {
        colors = voicebank.voiceColors.count > 1 ? voicebank.voiceColors : []
        if voicebank.hasPitches { expressions[.toneShift] = NoteExpression.toneShift.range }
        kind = Self.kind(of: voicebank.otos.lazy.map(\.phonetic))
        if voicebank.alternateCount > 0 { expressions[.alternate] = 0...Float(voicebank.alternateCount) }
    }
}

extension VoiceChoices {
    /// "a か" is for joining on to a vowel, and "a k" for going over to a consonant.
    static func kind(of aliases: some Sequence<String>) -> String {
        var joined = 0, consonants = 0
        for alias in aliases {
            let parts = alias.split(separator: " ")
            guard parts.count == 2, let first = parts[0].first, parts[0].count == 1, "aiueonN".contains(first) else { continue }
            if parts[1].allSatisfy(\.isASCII) { consonants += 1 } else { joined += 1 }
        }
        // A few are often there for other ends.
        return joined < 20 && consonants < 20 ? "単独音" : joined >= consonants ? "連続音" : "CVVC"
    }
}

/// Whose settings are looked at.
enum VoiceTarget {
    case selection
    /// Those of notes that have nothing of their own.
    case song
}

/// How notes are sung.
extension EditorContent {
    private var selected: [Int] { selection.filter(score.notes.indices.contains) }

    /// Of the first selected note, or of the song, which is also what a note without its own has.
    func value(of expression: NoteExpression, for target: VoiceTarget) -> Float {
        let song = score.defaultExpressions[expression] ?? expression.defaultValue
        return target == .song ? song : selected.first.flatMap { score.notes[$0].expressions[expression] } ?? song
    }

    /// Whether there is something to take back by setting nil.
    func isSet(_ expression: NoteExpression, for target: VoiceTarget) -> Bool {
        target == .song ? score.defaultExpressions[expression] != nil : selected.contains { score.notes[$0].expressions[expression] != nil }
    }

    /// Whether a curve changes the value on the way through what is looked at.
    func hasCurve(for expression: NoteExpression, target: VoiceTarget) -> Bool {
        guard let curve = CurveExpression.allCases.first(where: { $0.ofNotes == expression }).map({ score[$0] }), !curve.isEmpty else { return false }
        return target == .song || selected.contains { index in
            let note = score.notes[index]
            return curve.value(at: note.position) != 0 || curve.points.contains { $0.value != 0 && note.position <= $0.tick && $0.tick < note.end }
        }
    }

    /// - Parameter value: nil for that of the song, and for the usual one of the song.
    mutating func set(_ value: Float?, for expression: NoteExpression, of target: VoiceTarget) {
        let value = value.map { min(max($0, expression.range.lowerBound), expression.range.upperBound) }
        switch target {
        case .song: score.defaultExpressions[expression] = value
        case .selection: for index in selected { score.notes[index].expressions[expression] = value }
        }
    }

    /// Of the first selected note, or of the song.
    func voiceColor(for target: VoiceTarget) -> String {
        target == .song ? score.voiceColor : selected.first.flatMap { score.notes[$0].voiceColor } ?? score.voiceColor
    }

    func isVoiceColorSet(for target: VoiceTarget) -> Bool {
        target == .song ? !score.voiceColor.isEmpty : selected.contains { score.notes[$0].voiceColor != nil }
    }

    /// - Parameter color: nil for that of the song, and for the main one of the song.
    mutating func setVoiceColor(_ color: String?, of target: VoiceTarget) {
        switch target {
        case .song: score.voiceColor = color ?? ""
        case .selection: for index in selected { score.notes[index].voiceColor = color }
        }
    }

    /// Of the first selected note; nil without one.
    var vibrato: Vibrato? { selected.first.map { score.notes[$0].vibrato } }

    /// Notes without a vibrato get the usual one with this value.
    mutating func setVibrato(_ value: Float, for kind: VibratoValue) {
        for index in selected {
            let vibrato = score.notes[index].vibrato
            score.notes[index].vibrato = (vibrato.length > 0 ? vibrato : .usual).with(value, for: kind)
        }
    }

    mutating func setVibrato(isOn: Bool) {
        for index in selected where (score.notes[index].vibrato.length > 0) != isOn {
            score.notes[index].vibrato = isOn ? .usual : Vibrato()
        }
    }
}
