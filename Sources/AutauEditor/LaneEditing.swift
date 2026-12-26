import AutauCore
import Foundation

extension CurveExpression {
    /// With OpenUtau's names and abbreviations.
    var abbreviation: String {
        switch self {
        case .dynamics: "DYN"
        case .gender: "GENC"
        case .tension: "TENC"
        case .breathiness: "BREC"
        case .voicing: "VOIC"
        case .growl: "GRWC"
        }
    }

    var title: String { "\(rawValue) (curve)" }

    /// What notes can have besides, which the curve is added to.
    var ofNotes: NoteExpression? {
        switch self {
        case .gender: .gender
        case .tension: .tension
        case .breathiness: .breathiness
        case .voicing: .voicing
        case .dynamics, .growl: nil
        }
    }

    /// A value as it is shown.
    func text(for value: Int) -> String { self == .dynamics ? String(format: "%.1f dB", Double(value) / 10) : "\(value)" }
}

/// What of a phoneme can be dragged.
struct PhonemeHandle: Equatable {
    enum Part: CaseIterable { case position, preutter, overlap }
    /// Index into the places.
    var place: Int
    var part: Part
}

/// Where things are in the strip of phonemes and the panel of expressions: the same as in the piano roll to the right,
/// and from their top down.
struct LaneLayout {
    var roll: PianoRollLayout
    var height: CGFloat
    var timeAxis: TimeAxis

    /// How far from a handle a touch may be.
    static let reach = PianoRollLayout.pointReach
    /// How near to the usual value a touch counts as that.
    static let snap: CGFloat = 3
    /// The room for aliases, above the envelopes.
    static let aliasHeight: CGFloat = 16
    /// The highest volume that has room, in percent.
    private static let highestVolume: CGFloat = 150
    /// Above the lowest and below the highest value.
    private static let margin: CGFloat = 6

    // MARK: Phonemes

    /// The bottom of envelopes.
    var base: CGFloat { height - 4 }

    func x(ofMilliseconds ms: Double) -> CGFloat { roll.x(ofTick: Double(timeAxis.tick(atMilliseconds: ms))) }

    private func y(ofVolume volume: Float) -> CGFloat {
        let volume = volume.isFinite ? min(max(CGFloat(volume), 0), Self.highestVolume) : 0
        return base - volume / Self.highestVolume * (base - Self.aliasHeight)
    }

    func envelope(of place: PhonemePlace) -> [CGPoint] {
        place.envelope.map { CGPoint(x: x(ofMilliseconds: place.positionMs + Double($0.x)), y: y(ofVolume: $0.y)) }
    }

    /// Fading in lasts as long as the overlap, so the handle for that is at its end.
    func position(of part: PhonemeHandle.Part, of place: PhonemePlace) -> CGPoint {
        switch part {
        case .position: CGPoint(x: roll.x(ofTick: Double(place.position)), y: Self.aliasHeight / 2)
        case .preutter: CGPoint(x: x(ofMilliseconds: place.positionMs - place.preutter), y: base)
        case .overlap:
            // Not on that for the preutterance, however quiet the phoneme is.
            CGPoint(x: x(ofMilliseconds: place.positionMs - place.preutter + place.overlap),
                    y: min(y(ofVolume: place.envelope.count > 1 ? place.envelope[1].y : 100), base - 2 * Self.reach))
        }
    }

    /// Without the overlap where there is nothing to overlap with.
    static func parts(ofPlaceAt index: Int, in places: [PhonemePlace]) -> [PhonemeHandle.Part] {
        index > 0 && places[index - 1].end == places[index].position ? PhonemeHandle.Part.allCases : [.position, .preutter]
    }

    /// The nearest handle in reach, or else the nearest line at a position, which goes all the way down.
    func hitHandle(at point: CGPoint, in places: [PhonemePlace]) -> PhonemeHandle? {
        var nearest: (handle: PhonemeHandle, distance: CGFloat)?, nearestLine: (handle: PhonemeHandle, distance: CGFloat)?
        for index in places.indices {
            for part in Self.parts(ofPlaceAt: index, in: places) {
                let position = position(of: part, of: places[index])
                let handle = PhonemeHandle(place: index, part: part)
                let distance = hypot(position.x - point.x, position.y - point.y)
                if distance <= Self.reach, distance < nearest?.distance ?? .infinity { nearest = (handle, distance) }
                let side = abs(position.x - point.x)
                if part == .position, side <= Self.reach, side < nearestLine?.distance ?? .infinity { nearestLine = (handle, side) }
            }
        }
        return (nearest ?? nearestLine)?.handle
    }

    /// Index of the phoneme that sounds at a point, or else of one with a handle in reach.
    func hitPhoneme(at point: CGPoint, in places: [PhonemePlace]) -> Int? {
        let tick = roll.tick(atX: point.x)
        return places.lastIndex { Double($0.position) <= tick && tick < Double($0.end) } ?? hitHandle(at: point, in: places)?.place
    }

    // MARK: Curves

    /// What the notes have themselves, from left to right.
    func values(of expression: NoteExpression, in score: Score, as curve: CurveExpression) -> [(left: CGPoint, right: CGFloat)] {
        score.notes.map { note in
            let value = note.expressions[expression] ?? score.defaultExpressions[expression] ?? expression.defaultValue
            let y = y(ofValue: min(max(Int(value.isFinite ? value : 0), curve.range.lowerBound), curve.range.upperBound), of: curve)
            let frame = roll.frame(of: note)
            return (CGPoint(x: frame.minX, y: y), frame.maxX)
        }
    }

    func y(ofValue value: Int, of expression: CurveExpression) -> CGFloat {
        let range = expression.range
        let part = CGFloat(value - range.lowerBound) / CGFloat(range.upperBound - range.lowerBound)
        return height - Self.margin - part * (height - 2 * Self.margin)
    }

    /// The other way round, within the range.
    func value(atY y: CGFloat, of expression: CurveExpression) -> Int {
        let range = expression.range
        let part = min(max((height - Self.margin - y) / (height - 2 * Self.margin), 0), 1)
        return range.lowerBound + Int((part * CGFloat(range.upperBound - range.lowerBound)).rounded())
    }

    /// A height next to the usual value becomes that.
    func snapped(_ y: CGFloat, of expression: CurveExpression) -> CGFloat {
        let usual = self.y(ofValue: expression.usual, of: expression)
        return abs(y - usual) <= Self.snap ? usual : y
    }

    /// The values between two positions, as corners of a line.
    func line(of curve: DrawnCurve, _ expression: CurveExpression, from left: CGFloat, to right: CGFloat) -> [CGPoint] {
        func point(_ tick: Int, _ value: Int) -> CGPoint {
            CGPoint(x: roll.x(ofTick: Double(tick)), y: y(ofValue: value + expression.usual, of: expression))
        }
        guard left.isFinite, right.isFinite, left <= right else { return [] }
        let from = Int(roll.tick(atX: left).rounded(.down)), to = Int(roll.tick(atX: right).rounded(.up))
        return [point(from, curve.value(at: from))]
            + curve.points.lazy.filter { from < $0.tick && $0.tick < to }.map { point($0.tick, $0.value) }
            + [point(to, curve.value(at: to))]
    }
}

extension PhonemePlace {
    var end: Int { position + duration }

    func isSame(as other: PhonemePlace) -> Bool { noteIndex == other.noteIndex && index == other.index }
}

extension EditorContent {
    /// What was changed by hand about a phoneme.
    func change(of place: PhonemePlace) -> PhonemeChange? {
        guard score.notes.indices.contains(place.noteIndex) else { return nil }
        return score.notes[place.noteIndex].phonemeChanges.first { $0.index == place.index }
    }

    /// Selects the note that a phoneme belongs to.
    func tappedPhoneme(at point: CGPoint, in places: [PhonemePlace], layout: LaneLayout) -> EditorContent {
        var result = self
        result.pitchPoint = nil
        // The places may be those of a moment ago.
        let note = layout.hitPhoneme(at: point, in: places).map { places[$0].noteIndex }
        result.selection = note.map { score.notes.indices.contains($0) ? [$0] : [] } ?? []
        return result
    }

    /// - Parameter alias: empty for the one that is found.
    mutating func setAlias(_ alias: String, of place: PhonemePlace) {
        let alias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        score.changePhoneme(place.index, ofNoteAt: place.noteIndex) { $0.alias = alias.isEmpty ? nil : alias }
    }

    /// Takes back all that was changed about a phoneme, its alias too.
    mutating func resetPhoneme(_ place: PhonemePlace) {
        score.changePhoneme(place.index, ofNoteAt: place.noteIndex) { $0 = PhonemeChange(index: place.index) }
    }

    /// The selected notes, or all.
    private var notesToReset: [Int] { selection.isEmpty ? Array(score.notes.indices) : selection.filter(score.notes.indices.contains) }

    var canResetPhonemes: Bool {
        notesToReset.contains { score.notes[$0].phonemeChanges.contains { $0 != $0.withoutTiming } }
    }

    /// Takes back timing and envelopes. Aliases stay.
    mutating func resetPhonemes() {
        for index in notesToReset where !score.notes[index].phonemeChanges.isEmpty {
            score.notes[index].phonemeChanges = score.notes[index].phonemeChanges.map(\.withoutTiming).filter { !$0.isEmpty }
        }
    }
}

private extension PhonemeChange {
    var withoutTiming: PhonemeChange { PhonemeChange(index: index, alias: alias) }
}

/// Moves a phoneme, or changes how it goes over from the one before.
struct PhonemeDrag: EditorDrag {
    /// As far as phonemes are kept apart, in ticks.
    private static let shortest = 10

    let part: PhonemeHandle.Part
    private let start: CGPoint
    private let content: EditorContent
    /// What was there when the drag began.
    private let place: PhonemePlace
    private let layout: LaneLayout
    /// What may be added to the value: ticks or milliseconds.
    private let limits: ClosedRange<Double>

    init?(from start: CGPoint, content: EditorContent, places: [PhonemePlace], layout: LaneLayout) {
        // The places may be those of a moment ago.
        guard let handle = layout.hitHandle(at: start, in: places), content.score.notes.indices.contains(places[handle.place].noteIndex) else { return nil }
        let place = places[handle.place], previous = handle.place > 0 ? places[handle.place - 1] : nil
        part = handle.part
        self.start = start
        self.content = content
        self.place = place
        self.layout = layout
        // Values beyond these would not show, and would have to be taken back before anything moves again.
        let toPrevious = previous.map { $0.positionMs - place.positionMs } ?? -.infinity
        switch handle.part {
        case .position:
            limits = min(0, Double((previous?.position ?? -Self.shortest) + Self.shortest - place.position))...Double(max(0, place.duration - Self.shortest))
        case .preutter:
            limits = min(0, -place.preutter)...max(0, -toPrevious - place.preutter)
        case .overlap:
            let now = place.overlap - place.preutter
            limits = min(0, toPrevious - now)...max(0, place.endMs - place.positionMs - now)
        }
    }

    func content(at point: CGPoint) -> EditorContent {
        var result = content
        let value = value(at: point)
        result.score.changePhoneme(place.index, ofNoteAt: place.noteIndex) {
            switch part {
            case .position: $0.offset += Int(value)
            case .preutter: $0.preutter += Float(value)
            case .overlap: $0.overlap += Float(value)
            }
        }
        return result
    }

    /// Where the phoneme goes, as far as that can be told before the song is looked at again.
    func place(at point: CGPoint) -> PhonemePlace {
        let value = value(at: point)
        var place = place
        let isComplete = place.envelope.count == 5
        switch part {
        case .position:
            place.position += Int(value)
            place.duration -= Int(value)
            let ms = layout.timeAxis.milliseconds(atTick: place.position)
            // The end stays where it is.
            if isComplete {
                for i in 3...4 { place.envelope[i].x = max(place.envelope[2].x, place.envelope[i].x - Float(ms - place.positionMs)) }
            }
            place.positionMs = ms
        case .preutter:
            place.preutter += value
            if isComplete {
                place.envelope[0].x -= Float(value)
                place.envelope[1].x -= Float(value)
            }
        case .overlap:
            place.overlap += value
            if isComplete { place.envelope[1].x = max(place.envelope[0].x, Float(place.overlap - place.preutter)) }
        }
        if isComplete { place.envelope[2].x = max(0, place.envelope[1].x) }
        return place
    }

    /// What to add: ticks to the position, and milliseconds to the others.
    private func value(at point: CGPoint) -> Double {
        let distance = layout.roll.tick(atX: point.x - start.x)
        // A song is not that long.
        let ticks = distance.isFinite ? min(max(distance, -1e6), 1e6) : 0
        func milliseconds(from handle: PhonemeHandle.Part) -> Double {
            let tick = layout.roll.tick(atX: layout.position(of: handle, of: place).x)
            return layout.timeAxis.milliseconds(atTick: tick + ticks) - layout.timeAxis.milliseconds(atTick: tick)
        }
        let value = switch part {
        case .position: ticks
        case .preutter: -milliseconds(from: .preutter)
        case .overlap: milliseconds(from: .overlap)
        }
        // Whole ticks stay whole, as the limits for them are.
        return min(max(value.rounded(), limits.lowerBound), limits.upperBound)
    }
}

/// Draws the values of an expression where the pen goes, or takes them back to the usual one.
struct LaneStroke: EditorDrag {
    private let content: EditorContent
    private let layout: LaneLayout
    private let expression: CurveExpression
    private let resets: Bool
    private var stroke: CurveStroke

    init(from start: CGPoint, content: EditorContent, expression: CurveExpression, layout: LaneLayout, pen: PitchPen) {
        self.content = content
        self.layout = layout
        self.expression = expression
        resets = pen == .reset
        stroke = CurveStroke(from: CGPoint(x: start.x, y: layout.snapped(start.y, of: expression)), score: content.score, layout: layout.roll)
    }

    mutating func content(at point: CGPoint) -> EditorContent {
        stroke.add(CGPoint(x: point.x, y: layout.snapped(point.y, of: expression))) { [layout, expression, resets] _, y in
            resets ? 0 : layout.value(atY: y, of: expression) - expression.usual
        }
        var result = content
        // Exactly, as only the lowest value of the dynamics is silence.
        stroke.draw(on: &result.score[expression], tolerance: 0.49)
        return result
    }
}
