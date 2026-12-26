#if canImport(SwiftUI)
import AutauCore
import Foundation

/// What the right button of a mouse opens on the piano roll.
struct NoteMenuItem {
    enum Kind {
        case action(() -> Void)
        case submenu([NoteMenuItem])
        case separator
    }

    var title = ""
    var kind: Kind
    var isEnabled = true
    var isOn = false

    static var separator: NoteMenuItem { NoteMenuItem(kind: .separator) }
}

extension EditorModel {
    /// Selects what is at a place, and gives what can be done with it. As in OpenUtau, the notes that are selected stay
    /// so when it is one of them.
    func menu(at point: CGPoint, layout: PianoRollLayout) -> [NoteMenuItem] {
        endLyric()
        switch settings.tool {
        case .select, .draw:
            let index = layout.hit(at: point, in: document.score.notes)?.index
            if index.map(selection.contains) != true { change { $0.selection = index.map { [$0] } ?? [] } }
            return index == nil ? emptyMenu : noteMenu
        case .pitchPoint:
            switch layout.hitPitch(at: point, in: document.score.pitchPointPlaces(timeAxis: timeAxis)) {
            case .point:
                tap(at: point, layout: layout)
                return pitchPointMenu
            case .bend(let note):
                change {
                    $0.selection = [note]
                    $0.pitchPoint = nil
                }
                return [item("点を追加") { $0.tap(at: point, layout: layout) }, resetItem]
            case nil:
                tap(at: point, layout: layout)
                return selection.isEmpty ? [] : [resetItem]
            }
        case .drawPitch: return []
        }
    }

    private var noteMenu: [NoteMenuItem] {
        var items = [
            item("歌詞を編集") { $0.editLyrics() },
            .separator,
            item("切り取り") { $0.cut() },
            item("コピー") { $0.copy() },
            pasteItem,
            item("削除") { $0.delete() },
            .separator,
            item("分割", isEnabled: content.canSplitSelection(at: cursorTick, step: settings.gridStep)) { $0.split() },
        ]
        if player != nil { items.append(item("選択した音符を再生") { $0.playSelection() }) }
        return items + [
            item("プロパティ") {
                $0.settings.isPropertiesShown = true
                $0.settings.showsDefaults = false
            },
            .separator,
            resetItem,
            item("音素タイミングとエンベロープをリセット", isEnabled: content.canResetPhonemes) { $0.change { $0.resetPhonemes() } },
        ]
    }

    private var emptyMenu: [NoteMenuItem] {
        [pasteItem, item("すべて選択", isEnabled: !document.score.notes.isEmpty) { $0.selectAll() }]
    }

    private var pitchPointMenu: [NoteMenuItem] {
        let shape = content.selectedPitchPoint?.shape
        var items = [NoteMenuItem(title: "カーブ形状", kind: .submenu([PitchPoint.Shape.sineInOut, .linear, .sineIn, .sineOut].map { new in
            var choice = item(new.title) { $0.change { $0.setPitchShape(new) } }
            choice.isOn = new == shape
            return choice
        }))]
        if pitchPoint?.point == 0 {
            let snaps = content.snapsPitch ?? true
            var snap = item("前の音符にスナップ") { $0.change { $0.setSnapsPitch(!snaps) } }
            snap.isOn = snaps
            items.append(snap)
        }
        return items + [item("点を削除", isEnabled: content.canDeletePitchPoint) { $0.delete() }, .separator, resetItem]
    }

    private var pasteItem: NoteMenuItem { item("再生位置に貼り付け", isEnabled: !clipboard.isEmpty) { $0.paste() } }
    private var resetItem: NoteMenuItem { item("ピッチベンドをリセット") { $0.change { $0.resetPitchBends() } } }

    private func item(_ title: String, isEnabled: Bool = true, action: @escaping (EditorModel) -> Void) -> NoteMenuItem {
        NoteMenuItem(title: title, kind: .action { [weak self] in self.map(action) }, isEnabled: isEnabled)
    }
}
#endif
