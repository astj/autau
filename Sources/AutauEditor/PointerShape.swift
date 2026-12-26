import AutauCore
import Foundation

/// What the pointer of a mouse looks like: what a click or a drag would do there.
enum PointerShape {
    case arrow, pencil, eraser
    /// Selects with a rectangle.
    case cross
    case hand, closedHand
    /// Changes something that goes to the sides, or up and down.
    case sideways, upright
    /// Adds a point.
    case add
}

extension PitchPen {
    /// The other one while ⌘ is held, as Logic changes to its second tool.
    func switched(by change: SelectionChange) -> PitchPen { change == .toggle ? (self == .draw ? .reset : .draw) : self }

    var pointer: PointerShape { self == .draw ? .pencil : .eraser }
}

extension EditorContent {
    /// - Parameter hasVibratoHandles: whether those of the selected note can be taken.
    func pointer(at point: CGPoint, layout: PianoRollLayout, timeAxis: TimeAxis, settings: EditorSettings, hasVibratoHandles: Bool,
                 change: SelectionChange) -> PointerShape {
        switch settings.tool {
        case .drawPitch: return settings.pitchPen.switched(by: change).pointer
        case .pitchPoint:
            return switch layout.hitPitch(at: point, in: score.pitchPointPlaces(timeAxis: timeAxis)) {
            case .point: .hand
            case .bend: .add
            case nil: .arrow
            }
        case .select, .draw:
            if hasVibratoHandles, let singleNote, let handle = layout.hitVibrato(at: point, of: score.notes[singleNote]) {
                return handle == .depth ? .upright : .sideways
            }
            if let hit = layout.hit(at: point, in: score.notes) { return hit.part == .end ? .sideways : .arrow }
            return settings.tool == .draw && change == .replace ? .pencil : .cross
        }
    }
}
