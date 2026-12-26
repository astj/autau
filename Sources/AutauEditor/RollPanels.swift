import Foundation

/// What is under the piano roll, as far as there is room for it.
struct RollPanels: Equatable {
    static let phonemeHeight: CGFloat = 84
    static let expressionHeights: ClosedRange<CGFloat> = 100...400
    /// With the ruler. Less is of no use next to the panel, which was asked for.
    private static let least: CGFloat = 90
    /// The phonemes are there from the start, so they leave more.
    private static let leastWithPhonemes: CGFloat = 200

    /// The keyboard of an iPad on its side leaves less, one of an upright iPad more.
    private static let leastForLyric: CGFloat = 400

    /// nil when it is not shown.
    var expressionHeight: CGFloat?
    var arePhonemesShown = false

    /// - Parameter isLyricEdited: the lyric is written in the roll, which then goes first.
    init(height: CGFloat, settings: EditorSettings, isLyricEdited: Bool = false) {
        var left = height
        if settings.areExpressionsShown, Self.hasRoomForExpressions(height), !isLyricEdited || height >= Self.leastForLyric {
            let chosen = min(max(settings.expressionHeight, Self.expressionHeights.lowerBound), Self.expressionHeights.upperBound)
            expressionHeight = min(chosen, height - Self.least)
            left -= expressionHeight!
        }
        arePhonemesShown = settings.arePhonemesShown && left - Self.phonemeHeight >= Self.leastWithPhonemes
    }

    static func hasRoomForExpressions(_ height: CGFloat) -> Bool { height - expressionHeights.lowerBound >= least }

    /// Whether they show when they are turned on.
    static func hasRoomForPhonemes(_ height: CGFloat, settings: EditorSettings) -> Bool {
        var settings = settings
        settings.arePhonemesShown = true
        return RollPanels(height: height, settings: settings).arePhonemesShown
    }
}

extension PianoRollLayout {
    /// Where to put a bar about the selected notes: near them, where it covers no note if there is such a place.
    /// - Parameters:
    ///   - selected: frames of the selected notes.
    ///   - notes: frames of all notes in sight, in the same coordinates as `room`.
    ///   - below: what belongs to the notes reaches this far below them.
    /// - Returns: nil when none of the selected notes is in sight.
    static func barFrame(size: CGSize, selected: [CGRect], notes: [CGRect], room: CGRect, below: CGFloat = 0) -> CGRect? {
        let gap: CGFloat = 8
        let inSight = selected.map { $0.intersection(room) }.filter { !$0.isNull }
        guard let first = inSight.first, room.width > 0, room.height > 0 else { return nil }
        let box = inSight.dropFirst().reduce(first) { $0.union($1) }
        let x = max(room.minX + gap, min(box.midX - size.width / 2, room.maxX - size.width - gap))
        let top = room.minY + gap / 2, bottom = room.maxY - size.height - gap / 2
        guard top <= bottom else { return CGRect(origin: CGPoint(x: x, y: room.minY), size: size) }
        let above = box.minY - gap - size.height, under = box.maxY + gap + below
        var best: (y: CGFloat, cost: CGFloat)?
        for y in stride(from: top, through: bottom, by: 4) {
            guard y <= above || y >= under else { continue }
            // Above if either will do, as a hand is below.
            let cost = y <= above ? above - y : y - under + 60
            let frame = CGRect(x: x, y: y, width: size.width, height: size.height)
            if cost < best?.cost ?? .infinity, !notes.contains(where: { $0.intersects(frame) }) { best = (y, cost) }
        }
        return CGRect(origin: CGPoint(x: x, y: best?.y ?? min(max(above, top), bottom)), size: size)
    }
}
