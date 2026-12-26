import AutauCore
import Foundation

/// What a touch on the piano roll does.
enum EditorTool: CaseIterable, Sendable {
    case select, draw, pitchPoint, drawPitch
}

/// What the tool for drawing pitch does.
enum PitchPen: CaseIterable, Sendable {
    case draw, reset
}

/// The grid that notes keep to when they are drawn, moved and resized.
enum GridStep: Int, CaseIterable, Sendable {
    case quarter = 480, eighth = 240, eighthTriplet = 160, sixteenth = 120, sixteenthTriplet = 80, thirtySecond = 60, free = 1

    func rounded(_ tick: Double) -> Int { Int((tick / Double(rawValue)).rounded()) * rawValue }
    func roundedDown(_ tick: Double) -> Int { Int((tick / Double(rawValue)).rounded(.down)) * rawValue }

    /// The finest that is easy to tell apart at a zoom.
    static func fitting(_ layout: PianoRollLayout) -> GridStep {
        [.thirtySecond, .sixteenth, .eighth].first { layout.x(ofTick: Double($0.rawValue)) >= 20 } ?? .quarter
    }
}

struct NoteHit: Equatable {
    enum Part { case body, end }
    var index: Int
    var part: Part
}

extension PianoRollLayout {
    /// How far to the right of its end a note can still be taken to change its length.
    static let endMargin: CGFloat = 8

    /// The note at a point; of overlapping ones the last, which is drawn on top.
    func hit(at point: CGPoint, in notes: [Note]) -> NoteHit? {
        var nearEnd: Int?
        for index in notes.indices.reversed() {
            let frame = frame(of: notes[index])
            guard (frame.minY..<frame.maxY).contains(point.y) else { continue }
            if (frame.minX..<max(frame.maxX, frame.minX + 1)).contains(point.x) {
                return NoteHit(index: index, part: point.x >= frame.maxX - min(12, frame.width / 3) ? .end : .body)
            }
            if (frame.maxX..<frame.maxX + Self.endMargin).contains(point.x) {
                nearEnd = nearEnd ?? index
            }
        }
        return nearEnd.map { NoteHit(index: $0, part: .end) }
    }
}

/// How notes are edited at the moment.
struct EditorSettings: Equatable {
    var tool = EditorTool.select
    /// Whether taps with the tool for selecting add up, and any drag selects.
    var selectsSeveral = false
    /// nil goes by the zoom.
    var grid: GridStep? = .eighth
    /// What fits the zoom.
    var fittingGrid = GridStep.eighth
    var isSnapOn = true
    /// Of notes that are drawn with a tap; nil for one step of the grid.
    var noteLength: Int? = 480
    var pitchPen = PitchPen.draw
    /// Whether a drawn pitch is all there is, instead of having the vibrato on top.
    var overwritesPitch = false
    var arePhonemesShown = true
    var areExpressionsShown = false
    var isPropertiesShown = false
    /// Whether the properties are those that notes have when they do not have their own.
    var showsDefaults = false
    /// What was picked for the panel of expressions, also while the renderer does not have it.
    var expression = CurveExpression.dynamics
    /// Shown behind it.
    var lastExpression: CurveExpression?
    var expressionHeight: CGFloat = 140
    /// For the curves in that panel.
    var curvePen = PitchPen.draw
    var isPitchShown = true
    var isVibratoShown = true
    static let lyric = "あ"
    /// Continues the note before, as in OpenUtau.
    static let splitLyric = "+"

    /// The width of the grid, whether or not notes keep to it.
    var gridStep: GridStep { grid ?? fittingGrid }
    /// What notes keep to.
    var step: GridStep { isSnapOn ? gridStep : .free }
    var drawnLength: Int { noteLength ?? gridStep.rawValue }
    /// Whether one finger selects anywhere, instead of scrolling.
    var isSelectingSeveral: Bool { tool == .select && selectsSeveral }

    mutating func show(_ expression: CurveExpression) {
        guard expression != self.expression else { return }
        lastExpression = self.expression
        self.expression = expression
    }
}

/// What is edited: the notes, and which of them are selected.
struct EditorContent: Equatable {
    var score: Score
    var selection: IndexSet = []
    var pitchPoint: PitchPointIndex?
}

/// What choosing notes does to those that are selected already. By the keys that are held, as in OpenUtau.
enum SelectionChange {
    case replace
    /// Takes one note in or out, or adds those in a rectangle.
    case toggle
    /// Goes on up to a note, or adds those in a rectangle.
    case extend
}

/// What a tap comes to.
enum TapResult: Equatable {
    case content(EditorContent)
    case editLyric(Int)
}

extension EditorContent {
    func tapped(at point: CGPoint, layout: PianoRollLayout, settings: EditorSettings, change: SelectionChange = .replace) -> TapResult {
        var result = self
        if let index = layout.hit(at: point, in: score.notes)?.index {
            if change == .extend {
                result.extendSelection(to: index)
            } else if change == .toggle || settings.isSelectingSeveral {
                result.selection.formSymmetricDifference([index])
            } else if selection == [index] {
                return .editLyric(index)
            } else {
                result.selection = [index]
            }
        } else if change != .replace {
            // Missing a note should not lose the others.
            return .content(self)
        } else if settings.tool == .draw {
            let start = max(0, settings.step.roundedDown(layout.tick(atX: point.x)))
            result.draw(from: start, to: start + settings.drawnLength, tone: layout.tone(atY: point.y))
        } else {
            result.selection = []
        }
        return .content(result)
    }

    /// Selects all from the selected notes to another one.
    mutating func extendSelection(to index: Int) {
        selection.formUnion(IndexSet(min(selection.first ?? index, index)...max(selection.last ?? index, index)))
    }

    /// Adds a note and selects it. There is one voice, so the note before ends where it starts, and it ends where the
    /// next one starts.
    mutating func draw(from start: Int, to end: Int, tone: Int) {
        if let previous = score.notes.lastIndex(where: { $0.position < start }), score.notes[previous].end > start {
            score.setDuration(start - score.notes[previous].position, ofNoteAt: previous)
        }
        let next = score.notes.first { $0.position > start }?.position ?? .max
        let index = score.insert(Note(position: start, duration: min(end, next) - start, tone: tone, lyric: EditorSettings.lyric))
        selection = [index]
    }

    mutating func deleteSelection() {
        score.removeNotes(at: selection)
        pitchPoint = nil
        selection = []
    }

    /// Splits each selected note at a place in it, or else in the middle. What follows continues it, with its vibrato.
    mutating func splitSelection(at tick: Int, step: GridStep) {
        var selected = IndexSet()
        for old in selection.filter(score.notes.indices.contains).reversed() {
            let note = score.notes[old]
            guard let place = Self.split(of: note, at: tick, step: step) else {
                selected.insert(old)
                continue
            }
            var end = note
            end.position = place
            end.duration = note.end - place
            end.lyric = EditorSettings.splitLyric
            end.pitchPoints = PitchPoint.defaults
            end.snapsFirstPitchPoint = true
            end.phonemeChanges = []
            score.setDuration(place - note.position, ofNoteAt: old)
            score.notes[old].vibrato = Vibrato()
            score.notes.insert(end, at: old + 1)
            // Those after it, which were there first, move on.
            selected = IndexSet(selected.map { $0 + 1 }).union([old, old + 1])
        }
        pitchPoint = nil
        selection = selected
    }

    func canSplitSelection(at tick: Int, step: GridStep) -> Bool {
        selection.contains { score.notes.indices.contains($0) && Self.split(of: score.notes[$0], at: tick, step: step) != nil }
    }

    private static func split(of note: Note, at tick: Int, step: GridStep) -> Int? {
        // Notes from files may be of any length.
        guard note.duration >= 2 * Score.shortestNote else { return nil }
        let inside = note.position + Score.shortestNote...note.end - Score.shortestNote
        if inside.contains(tick) { return tick }
        let middle = step.rounded(Double(note.position) + Double(note.duration) / 2)
        return inside.contains(middle) ? middle : note.position + note.duration / 2
    }

    // MARK: By keys

    mutating func transpose(by tones: Int) {
        selection = score.moveNotes(at: selection, tones: tones)
    }

    mutating func moveSelection(by steps: Int, step: GridStep) {
        selection = score.moveNotes(at: selection, ticks: steps * step.rawValue)
    }

    mutating func resizeSelection(by steps: Int, step: GridStep) {
        for index in selection where score.notes.indices.contains(index) {
            let duration = score.notes[index].duration
            score.setDuration(max(min(duration, step.rawValue), duration + steps * step.rawValue), ofNoteAt: index)
        }
    }

    /// Goes to the note after the selected ones, or before them; without any, to the first.
    mutating func selectNeighbour(isNext: Bool, extends: Bool) {
        pitchPoint = nil
        guard let first = selection.first, let last = selection.last else {
            selection = score.notes.isEmpty ? [] : [0]
            return
        }
        let index = min(max(isNext ? last + 1 : first - 1, 0), score.notes.count - 1)
        guard index >= 0 else { return }
        selection = extends ? selection.union([index]) : [index]
    }

    /// The selected notes, from tick 0 on.
    var copied: [Note] {
        let notes = selection.filter(score.notes.indices.contains).map { score.notes[$0] }
        let start = notes.first?.position ?? 0
        return notes.map {
            var note = $0
            note.position -= start
            return note
        }
    }

    /// Adds notes from `copied` and selects them.
    mutating func paste(_ notes: [Note], at tick: Int) {
        guard !notes.isEmpty else { return }
        let pasted = notes.map {
            var note = $0
            note.position += tick
            return note
        }
        // New ones come after what is at the same place already.
        let all = score.notes.map { ($0, false) } + pasted.map { ($0, true) }
        let sorted = all.sorted { $0.0.position < $1.0.position }
        score.notes = sorted.map(\.0)
        pitchPoint = nil
        selection = IndexSet(sorted.indices.filter { sorted[$0].1 })
    }

    /// Puts what was typed on a note. Several kana go to the notes that follow, one each. Returns the last note that
    /// got a lyric, or nil when nothing was typed.
    mutating func setLyric(_ text: String, ofNoteAt index: Int, isAlias: Bool) -> Int? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, score.notes.indices.contains(index) else { return nil }
        // Aliases like "a か" belong to one note as they are.
        if !isAlias, !text.contains(where: \.isASCII), Score.syllables(of: text).count > 0 {
            return index + score.setLyrics(text, from: index) - 1
        }
        score.notes[index].setLyric(text)
        return index
    }
}

/// A drag on the piano roll, from where it began. Nothing adds up on the way: each point gives the whole result.
struct NoteDrag {
    private enum Kind {
        case move(Int), resize(Int), range, draw
    }

    /// Less than this is a tap.
    static let minimumDistance: CGFloat = 5

    private let kind: Kind
    private let start: CGPoint
    /// What was there when the drag began, with the note that it took selected.
    private let content: EditorContent
    private let layout: PianoRollLayout
    private let settings: EditorSettings
    /// Whether a rectangle adds to what is selected.
    private let adds: Bool

    init(from start: CGPoint, content: EditorContent, layout: PianoRollLayout, settings: EditorSettings, change: SelectionChange = .replace) {
        self.start = start
        self.layout = layout
        self.settings = settings
        adds = change != .replace
        var content = content
        if let hit = layout.hit(at: start, in: content.score.notes) {
            if change == .extend {
                content.extendSelection(to: hit.index)
            } else if !content.selection.contains(hit.index) {
                content.selection = adds || settings.isSelectingSeveral ? content.selection.union([hit.index]) : [hit.index]
            }
            kind = hit.part == .end ? .resize(hit.index) : .move(hit.index)
        } else {
            kind = settings.tool == .draw && !adds ? .draw : .range
        }
        self.content = content
    }

    /// Selects with a rectangle, also when it begins on a note.
    init(rangeFrom start: CGPoint, content: EditorContent, layout: PianoRollLayout, settings: EditorSettings) {
        (self.start, self.content, self.layout, self.settings, adds) = (start, content, layout, settings, false)
        kind = .range
    }

    /// Whether it takes notes elsewhere.
    var moves: Bool { if case .move = kind { true } else { false } }

    /// The note that the drag has hold of.
    var selection: IndexSet { content.selection }

    /// The tone of that note, for hearing it.
    func tone(at point: CGPoint) -> Int? {
        switch kind {
        case .move(let index):
            let tone = content.score.notes[index].tone + layout.tone(atY: point.y) - layout.tone(atY: start.y)
            return min(max(tone, PianoRollLayout.tones.lowerBound), PianoRollLayout.tones.upperBound)
        case .draw: return layout.tone(atY: start.y)
        case .resize, .range: return nil
        }
    }

    /// The rectangle that selects notes, if this drag does.
    func range(to point: CGPoint) -> CGRect? {
        guard case .range = kind else { return nil }
        return CGRect(x: min(start.x, point.x), y: min(start.y, point.y), width: abs(point.x - start.x), height: abs(point.y - start.y))
    }

    func content(at point: CGPoint) -> EditorContent {
        var result = content
        let ticks = layout.tick(atX: point.x) - layout.tick(atX: start.x)
        switch kind {
        case .move(let index):
            let position = content.score.notes[index].position
            let tones = layout.tone(atY: point.y) - layout.tone(atY: start.y)
            result.selection = result.score.moveNotes(at: content.selection, ticks: snapped(position, by: ticks) - position, tones: tones)
        case .resize(let index):
            let end = content.score.notes[index].end
            let change = snapped(end, by: ticks) - end
            for index in content.selection {
                let shortest = min(content.score.notes[index].duration, settings.step.rawValue)
                result.score.setDuration(max(shortest, content.score.notes[index].duration + change), ofNoteAt: index)
            }
        case .range:
            let range = range(to: point)!
            let inside = IndexSet(content.score.notes.indices.filter { layout.frame(of: content.score.notes[$0]).intersects(range) })
            result.selection = adds ? content.selection.union(inside) : inside
        case .draw:
            let from = max(0, settings.step.roundedDown(layout.tick(atX: min(start.x, point.x))))
            let to = settings.step.rounded(layout.tick(atX: max(start.x, point.x)))
            result.draw(from: from, to: max(to, from + settings.step.rawValue), tone: layout.tone(atY: start.y))
        }
        return result
    }

    /// To the grid, but not before it has gone half a step, so that notes off the grid can be moved up and down.
    private func snapped(_ tick: Int, by ticks: Double) -> Int {
        abs(ticks) * 2 < Double(settings.step.rawValue) ? tick : settings.step.rounded(Double(tick) + ticks)
    }
}
