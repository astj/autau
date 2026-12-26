import AutauCore
import Foundation

/// A pitch point of a note.
struct PitchPointIndex: Hashable {
    var note: Int
    var point: Int
}

/// A drag that edits the song. `content(at:)` gives what it would come to if it ended there.
protocol EditorDrag {
    mutating func content(at point: CGPoint) -> EditorContent
    /// The rectangle that selects notes, if this drag does.
    func range(to point: CGPoint) -> CGRect?
}

extension EditorDrag {
    func range(to point: CGPoint) -> CGRect? { nil }
}

extension NoteDrag: EditorDrag {}

/// What is at a place, for the tool for pitch points.
enum PitchHit: Equatable {
    case point(PitchPointIndex)
    /// Next to the bend of a note, where a point can be added.
    case bend(note: Int)
}

extension PianoRollLayout {
    /// How far from a pitch point a touch may be.
    static let pointReach: CGFloat = 22

    func position(of place: PitchPointPlace) -> CGPoint { CGPoint(x: x(ofTick: Double(place.tick)), y: y(ofPitch: place.tone)) }

    /// Where a touch reaches the bend of a note: a frame from the first point to the last.
    func reach(ofBend places: [PitchPointPlace]) -> CGRect? {
        guard let first = places.first, let last = places.last else { return nil }
        let heights = places.map { y(ofPitch: $0.tone) }
        let left = x(ofTick: Double(first.tick)), top = heights.min()! - Self.pointReach
        return CGRect(x: left, y: top, width: max(0, x(ofTick: Double(last.tick)) - left), height: heights.max()! + Self.pointReach - top)
    }

    /// The nearest pitch point in reach, or else the bend.
    func hitPitch(at point: CGPoint, in bends: [[PitchPointPlace]]) -> PitchHit? {
        var nearest: (index: PitchPointIndex, distance: CGFloat)?
        for (note, places) in bends.enumerated() {
            for (index, place) in places.enumerated() {
                let position = position(of: place)
                let distance = hypot(position.x - point.x, position.y - point.y)
                if distance <= Self.pointReach, distance < nearest?.distance ?? .infinity {
                    nearest = (PitchPointIndex(note: note, point: index), distance)
                }
            }
        }
        if let nearest { return .point(nearest.index) }
        return bends.firstIndex { reach(ofBend: $0)?.contains(point) == true }.map { .bend(note: $0) }
    }
}

extension EditorContent {
    /// Selects a pitch point, adds one to a bend, or selects a note.
    func tappedPitch(at point: CGPoint, layout: PianoRollLayout, timeAxis: TimeAxis) -> EditorContent {
        var result = self
        switch layout.hitPitch(at: point, in: score.pitchPointPlaces(timeAxis: timeAxis)) {
        case .point(let index): result.select(index)
        case .bend(let note): result.addPitchPoint(at: point, ofNoteAt: note, layout: layout, timeAxis: timeAxis)
        case nil:
            result.pitchPoint = nil
            result.selection = layout.hit(at: point, in: score.notes).map { [$0.index] } ?? []
        }
        return result
    }

    fileprivate mutating func select(_ index: PitchPointIndex) {
        pitchPoint = index
        selection = [index.note]
    }

    fileprivate mutating func addPitchPoint(at point: CGPoint, ofNoteAt note: Int, layout: PianoRollLayout, timeAxis: TimeAxis) {
        guard let index = score.insertPitchPoint(ofNoteAt: note, tick: layout.tick(atX: point.x), tone: layout.pitch(atY: point.y),
                                                 timeAxis: timeAxis) else { return }
        select(PitchPointIndex(note: note, point: index))
    }

    /// The selected pitch point, if it is there.
    var selectedPitchPoint: PitchPoint? {
        guard let pitchPoint, score.notes.indices.contains(pitchPoint.note) else { return nil }
        let points = score.notes[pitchPoint.note].pitchPoints
        return points.indices.contains(pitchPoint.point) ? points[pitchPoint.point] : nil
    }

    var canDeletePitchPoint: Bool {
        selectedPitchPoint != nil && score.canRemovePitchPoint(pitchPoint!.point, ofNoteAt: pitchPoint!.note)
    }

    mutating func deletePitchPoint() {
        guard canDeletePitchPoint, let index = pitchPoint else { return }
        score.removePitchPoint(index.point, ofNoteAt: index.note)
        pitchPoint = nil
    }

    /// How the bend goes on from the selected point.
    mutating func setPitchShape(_ shape: PitchPoint.Shape) {
        guard selectedPitchPoint != nil, let index = pitchPoint else { return }
        score.notes[index.note].pitchPoints[index.point].shape = shape
    }

    /// Whether the bend of the first selected note begins at the pitch of the note before it.
    var snapsPitch: Bool? { selection.first.flatMap { score.notes.indices.contains($0) ? score.notes[$0].snapsFirstPitchPoint : nil } }

    mutating func setSnapsPitch(_ snaps: Bool) {
        for index in selection where score.notes.indices.contains(index) {
            score.notes[index].snapsFirstPitchPoint = snaps
        }
    }

    mutating func resetPitchBends() {
        score.resetPitchPoints(ofNotesAt: selection)
        pitchPoint = nil
    }
}

/// Moves a pitch point, which is added first where there is none. It moves as far as the touch does, as a finger
/// covers it.
struct PitchPointDrag: EditorDrag {
    private let start: CGPoint
    private let content: EditorContent
    private let index: PitchPointIndex
    /// Where the point was.
    private let position: CGPoint
    private let layout: PianoRollLayout
    private let timeAxis: TimeAxis

    init?(from start: CGPoint, content: EditorContent, layout: PianoRollLayout, timeAxis: TimeAxis) {
        var content = content
        switch layout.hitPitch(at: start, in: content.score.pitchPointPlaces(timeAxis: timeAxis)) {
        case .point(let index): content.select(index)
        case .bend(let note): content.addPitchPoint(at: start, ofNoteAt: note, layout: layout, timeAxis: timeAxis)
        case nil: return nil
        }
        guard content.selectedPitchPoint != nil, let index = content.pitchPoint else { return nil }
        self.start = start
        self.content = content
        self.index = index
        position = layout.position(of: content.score.pitchPointPlaces(timeAxis: timeAxis)[index.note][index.point])
        self.layout = layout
        self.timeAxis = timeAxis
    }

    func content(at point: CGPoint) -> EditorContent {
        var result = content
        let place = CGPoint(x: position.x + point.x - start.x, y: position.y + point.y - start.y)
        result.score.movePitchPoint(index.point, ofNoteAt: index.note, toTick: layout.tick(atX: place.x), tone: layout.pitch(atY: place.y),
                                    timeAxis: timeAxis)
        return result
    }
}

/// Draws the pitch where the pen goes, or takes back what was drawn.
struct PitchStroke: EditorDrag {
    private let content: EditorContent
    private let layout: PianoRollLayout
    private let resets: Bool
    /// The pitch that what is drawn adds to.
    private let base: [PitchLine]
    private var stroke: CurveStroke

    init(from start: CGPoint, content: EditorContent, layout: PianoRollLayout, settings: EditorSettings, change: SelectionChange = .replace) {
        self.content = content
        self.layout = layout
        resets = settings.pitchPen.switched(by: change) == .reset
        stroke = CurveStroke(from: start, score: content.score, layout: layout)
        var score = content.score
        score.pitchDeviation = DrawnCurve()
        if !settings.overwritesPitch {
            // What is drawn is the middle of the vibrato.
            for i in score.notes.indices { score.notes[i].vibrato = Vibrato() }
        }
        base = resets ? [] : PitchLine.lines(of: score)
    }

    mutating func content(at point: CGPoint) -> EditorContent {
        stroke.add(point) { [layout, base, resets] tick, y in
            resets ? 0 : base.tone(at: tick).map { Int(((layout.pitch(atY: y) - $0) * 100).rounded()) }
        }
        var result = content
        result.pitchPoint = nil
        stroke.draw(on: &result.score.pitchDeviation, tolerance: DrawnCurve.pitchTolerance)
        return result
    }
}

/// The way of a pen, as values for a curve.
struct CurveStroke {
    private static let interval = DrawnCurve.interval

    private let layout: PianoRollLayout
    /// The last interval of the song.
    private let end: Double
    /// Where the pen was last.
    private var last: CGPoint
    /// What was drawn so far, one value for each interval from `first` on, which counts intervals too.
    private var first: Int?
    private var values: [Int] = []

    init(from start: CGPoint, score: Score, layout: PianoRollLayout) {
        self.layout = layout
        end = (layout.tick(atX: layout.width(of: score)) / Double(Self.interval)).rounded()
        last = start
    }

    /// Goes on to a point.
    /// - Parameter value: for a tick and the height of the pen there; nil where nothing can be drawn, which ends the way.
    mutating func add(_ point: CGPoint, value: (_ tick: Int, _ y: CGFloat) -> Int?) {
        guard point.x.isFinite, point.y.isFinite, last.x.isFinite, last.y.isFinite else { return }
        let from = step(at: last), to = step(at: point)
        for step in stride(from: from, through: to, by: from <= to ? 1 : -1) {
            // Where the pen was on its way there.
            let way = from == to ? 1 : CGFloat(step - from) / CGFloat(to - from)
            guard let value = value(step * Self.interval, last.y + (point.y - last.y) * way) else { return }
            set(value, at: step)
        }
        last = point
    }

    func draw(on curve: inout DrawnCurve, tolerance: Double) {
        guard let first else { return }
        curve.replace(from: first * Self.interval, with: values, tolerance: tolerance)
    }

    private func step(at point: CGPoint) -> Int {
        Int(min(max(0, layout.tick(atX: point.x) / Double(Self.interval)), end).rounded())
    }

    /// Steps come one next to the other.
    private mutating func set(_ value: Int, at step: Int) {
        guard let first else {
            first = step
            values = [value]
            return
        }
        if step < first {
            values.insert(value, at: 0)
            self.first = step
        } else if step - first == values.count {
            values.append(value)
        } else {
            values[step - first] = value
        }
    }
}
