#if canImport(SwiftUI)
import SwiftUI

extension SelectionChange {
    /// By the keys that are held now.
    @MainActor
    static var byKeys: SelectionChange {
        #if os(macOS)
        SelectionChange(NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags)
        #else
        .replace
        #endif
    }
}

#if os(macOS)
extension SelectionChange {
    fileprivate init(_ keys: NSEvent.ModifierFlags) {
        self = keys.contains(.command) ? .toggle : keys.contains(.shift) ? .extend : .replace
    }
}

/// Where the pointer is, and what it looks like. Not observed: nothing is drawn for it.
@MainActor
final class Mouse {
    fileprivate weak var view: MouseArea.Area?

    /// The gesture for a pinch does not say where it is before macOS 14, but the event that it comes from does.
    var pinchPlace: CGPoint? {
        guard let view, let event = NSApp.currentEvent, event.type == .magnify, event.window === view.window else { return view?.place }
        return view.convert(event.locationInWindow, from: nil)
    }

    /// While a button is held, nothing else changes it.
    func show(_ shape: PointerShape) { shape.cursor.set() }

    /// Once a drag is over.
    func update() { view?.update(isDragged: true) }
}

/// Lies over what is edited and lets clicks through, but for those with the right button, or with Control, which open a
/// menu; the one of SwiftUI does not say where it was opened. Shows what the others would do by the shape of the pointer.
struct MouseArea: NSViewRepresentable {
    var mouse: Mouse?
    /// For a place from the top left corner. Nothing opens without items.
    var menu: ((CGPoint) -> [NoteMenuItem])?
    /// nil where something else decides.
    var pointer: (CGPoint, SelectionChange) -> PointerShape?

    func makeNSView(context: Context) -> Area {
        let view = Area()
        mouse?.view = view
        return view
    }

    func updateNSView(_ view: Area, context: Context) {
        view.items = menu
        view.pointer = pointer
    }

    static func dismantleNSView(_ view: Area, coordinator: ()) { view.leave() }

    final class Area: NSView {
        var items: ((CGPoint) -> [NoteMenuItem])?
        var pointer: (CGPoint, SelectionChange) -> PointerShape? = { _, _ in nil }
        /// Where the pointer is, from the top left corner.
        private(set) var place: CGPoint?
        private var keys: Timer?
        private var lastKeys = SelectionChange.replace

        override var isFlipped: Bool { true }

        // MARK: The pointer

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            // In a host, neither the app nor the window need be the active one.
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { move(event) }
        override func mouseMoved(with event: NSEvent) { move(event) }
        override func cursorUpdate(with event: NSEvent) { move(event) }

        override func mouseExited(with event: NSEvent) {
            leave()
            if NSEvent.pressedMouseButtons == 0 { NSCursor.arrow.set() }
        }

        func leave() {
            place = nil
            keys?.invalidate()
            keys = nil
        }

        private func move(_ event: NSEvent) {
            place = convert(event.locationInWindow, from: nil)
            lastKeys = SelectionChange(event.modifierFlags)
            show(lastKeys)
            guard keys == nil else { return }
            // Hosts may keep keys to themselves, so there is no event to wait for.
            let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
            RunLoop.main.add(timer, forMode: .common)
            keys = timer
        }

        /// Looks at the keys again.
        func update(isDragged: Bool = false) {
            let new = SelectionChange(NSEvent.modifierFlags)
            // A drag goes on as it began.
            if isDragged, place != nil, let event = NSApp.currentEvent, event.type == .leftMouseUp, event.window === window {
                place = convert(event.locationInWindow, from: nil)
            }
            guard isDragged || (new != lastKeys && NSEvent.pressedMouseButtons == 0) else { return }
            lastKeys = new
            show(new)
        }

        private func show(_ change: SelectionChange) {
            guard let place, let shape = pointer(place, change) else { return }
            shape.cursor.set()
        }

        // MARK: The menu

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard items != nil, let event = NSApp.currentEvent, Self.opensMenu(event) else { return nil }
            return super.hitTest(point)
        }

        private static func opensMenu(_ event: NSEvent) -> Bool {
            event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let items = items?(convert(event.locationInWindow, from: nil)) ?? []
            return items.isEmpty ? nil : Self.menu(of: items)
        }

        private static func menu(of items: [NoteMenuItem]) -> NSMenu {
            let menu = NSMenu()
            // Each says itself whether it can be chosen.
            menu.autoenablesItems = false
            for item in items { menu.addItem(Self.item(of: item)) }
            return menu
        }

        private static func item(of item: NoteMenuItem) -> NSMenuItem {
            let result: NSMenuItem
            switch item.kind {
            case .separator: return .separator()
            case .action(let action): result = ActionItem(item.title, action: action)
            case .submenu(let items):
                result = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                result.submenu = menu(of: items)
            }
            result.isEnabled = item.isEnabled
            result.state = item.isOn ? .on : .off
            return result
        }
    }

    private final class ActionItem: NSMenuItem {
        private let perform: () -> Void

        init(_ title: String, action: @escaping () -> Void) {
            perform = action
            super.init(title: title, action: #selector(choose), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError("not in a file") }

        @objc private func choose() { perform() }
    }
}

extension PointerShape {
    @MainActor
    var cursor: NSCursor {
        switch self {
        case .arrow: .arrow
        case .pencil: Self.pencilCursor
        case .eraser: Self.eraserCursor
        case .cross: .crosshair
        case .hand: .openHand
        case .closedHand: .closedHand
        case .sideways: .resizeLeftRight
        case .upright: .resizeUpDown
        case .add: .dragCopy
        }
    }

    @MainActor private static let pencilCursor = cursor(of: "pencil", tip: 2)
    @MainActor private static let eraserCursor = cursor(of: "eraser.fill", tip: 4)

    /// Black with a white edge, like those of the system. Both tools work with their lower left corner.
    /// - Parameter tip: how far that is inside the image, to the right and up.
    @MainActor
    private static func cursor(of symbol: String, tip: CGFloat) -> NSCursor {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold)) else { return .crosshair }
        func tinted(_ color: NSColor) -> NSImage {
            NSImage(size: image.size, flipped: false) { rect in
                image.draw(in: rect)
                color.set()
                rect.fill(using: .sourceAtop)
                return true
            }
        }
        let white = tinted(.white), black = tinted(.black), edge: CGFloat = 2
        let size = NSSize(width: image.size.width + 2 * edge, height: image.size.height + 2 * edge)
        let result = NSImage(size: size, flipped: false) { _ in
            for step in 0..<16 {
                let angle = CGFloat(step) / 8 * .pi
                white.draw(at: NSPoint(x: edge + 1.5 * cos(angle), y: edge + 1.5 * sin(angle)), from: .zero, operation: .sourceOver, fraction: 1)
            }
            black.draw(at: NSPoint(x: edge, y: edge), from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        return NSCursor(image: result, hotSpot: NSPoint(x: edge + tip, y: size.height - edge - tip))
    }
}
#endif
#endif
