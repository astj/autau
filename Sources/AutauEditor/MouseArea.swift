#if os(macOS)
import AppKit
import SwiftUI

/// Where the pointer is. Not observed: nothing is drawn for it.
@MainActor
final class Mouse {
    /// As hovering tells it, from the corner of the area.
    var place: CGPoint?
    fileprivate weak var view: NSView?

    /// The gesture for a pinch does not say where it is before macOS 14, but the event that it comes from does.
    var pinchPlace: CGPoint? {
        guard let view, let event = NSApp.currentEvent, event.type == .magnify, event.window === view.window else { return place }
        return view.convert(event.locationInWindow, from: nil)
    }
}

/// Lies over the piano roll and takes only clicks with the right button, or with Control, which open a menu. The one of
/// SwiftUI does not say where it was opened.
struct MouseArea: NSViewRepresentable {
    var mouse: Mouse
    /// For a place from the top left corner. Nothing opens without items.
    var menu: (CGPoint) -> [NoteMenuItem]

    func makeNSView(context: Context) -> Area {
        let view = Area()
        mouse.view = view
        return view
    }

    func updateNSView(_ view: Area, context: Context) { view.items = menu }

    final class Area: NSView {
        var items: (CGPoint) -> [NoteMenuItem] = { _ in [] }

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, Self.opensMenu(event) else { return nil }
            return super.hitTest(point)
        }

        private static func opensMenu(_ event: NSEvent) -> Bool {
            event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let items = items(convert(event.locationInWindow, from: nil))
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
#endif
