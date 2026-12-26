import AutauCore
import Foundation

/// What of a vibrato can be dragged in the piano roll.
enum VibratoHandle: CaseIterable, Sendable {
    /// Where it begins, which gives its length.
    case start
    case depth
    case period
}

extension PianoRollLayout {
    /// From one handle to the next at least, so that a finger can tell them apart on a short note.
    private static let vibratoSpacing: CGFloat = 40
    private static let vibratoReach: CGFloat = 20
    /// Below the note.
    private static let vibratoDistance: CGFloat = 18

    /// Where the handles are, below a note with a vibrato. None without.
    func vibratoHandles(of note: Note) -> [(handle: VibratoHandle, position: CGPoint)] {
        guard note.vibrato.length > 0 else { return [] }
        let frame = frame(of: note), y = frame.maxY + Self.vibratoDistance
        let start = frame.maxX - frame.width * CGFloat(note.vibrato.length) / 100
        let depth = max((start + frame.maxX) / 2, start + Self.vibratoSpacing)
        return [(.start, CGPoint(x: start, y: y)), (.depth, CGPoint(x: depth, y: y)),
                (.period, CGPoint(x: max(frame.maxX, depth + Self.vibratoSpacing), y: y))]
    }

    func hitVibrato(at point: CGPoint, of note: Note) -> VibratoHandle? {
        let near = vibratoHandles(of: note).map { ($0.handle, hypot($0.position.x - point.x, $0.position.y - point.y)) }.min { $0.1 < $1.1 }
        return near.flatMap { $0.1 <= Self.vibratoReach ? $0.0 : nil }
    }

    /// Where touches are for the handles.
    func vibratoReach(of note: Note) -> [CGRect] {
        vibratoHandles(of: note).map { CGRect(origin: $0.position, size: .zero).insetBy(dx: -Self.vibratoReach, dy: -Self.vibratoReach) }
    }
}

extension EditorContent {
    /// The only selected note, whose vibrato has handles.
    var singleNote: Int? { selection.count == 1 ? selection.first.flatMap { score.notes.indices.contains($0) ? $0 : nil } : nil }
}

/// Changes one number of the vibrato of a note.
struct VibratoDrag: EditorDrag {
    let handle: VibratoHandle
    private let start: CGPoint
    private let content: EditorContent
    private let index: Int
    private let layout: PianoRollLayout

    init?(from start: CGPoint, content: EditorContent, layout: PianoRollLayout) {
        guard let index = content.singleNote, let handle = layout.hitVibrato(at: start, of: content.score.notes[index]) else { return nil }
        self.start = start
        self.content = content
        self.index = index
        self.handle = handle
        self.layout = layout
    }

    var kind: VibratoValue {
        switch handle {
        case .start: .length
        case .depth: .depth
        case .period: .period
        }
    }

    func value(at point: CGPoint) -> Float {
        let note = content.score.notes[index], old = kind.value(in: note.vibrato)
        let change: CGFloat = switch handle {
        case .start: (start.x - point.x) / max(layout.frame(of: note).width, 1) * 100
        // As far as the pitch line goes.
        case .depth: (start.y - point.y) / layout.rowHeight * 100
        case .period: point.x - start.x
        }
        let value = (old + Float(change.isFinite ? change : 0)).rounded()
        return min(max(value, kind.range.lowerBound), kind.range.upperBound)
    }

    func content(at point: CGPoint) -> EditorContent {
        var result = content
        result.setVibrato(value(at: point), for: kind)
        return result
    }
}
