#if canImport(SwiftUI)
import AutauCore
import SwiftUI

/// The keys of a keyboard. As in OpenUtau, where it has the same.
struct EditorKeys: View {
    @ObservedObject var model: EditorModel
    @Binding var layout: PianoRollLayout

    var body: some View {
        ZStack {
            Group {
                key("元に戻す", "z", .command) { model.undo() }.disabled(!model.status.canUndo)
                key("やり直す", "z", [.command, .shift]) { model.redo() }.disabled(!model.status.canRedo)
                key("すべて選択", "a", .command) { model.selectAll() }
                key("コピー", "c", .command) { model.copy() }.disabled(model.selection.isEmpty)
                key("切り取り", "x", .command) { model.cut() }.disabled(model.selection.isEmpty)
                key("貼り付け", "v", .command) { model.paste() }.disabled(model.clipboard.isEmpty)
                key("削除", .delete) { model.delete() }.disabled(!model.canDelete)
            }
            // In a host, keys without ⌘ are its own.
            if model.player != nil {
                Group {
                    key(model.status.isPlaying ? "停止" : "再生", .space) { model.togglePlaying() }
                    key("選択した音符を再生", .space, .option) { model.playSelection() }
                    key("曲の始めへ", .home) { model.moveCursor(to: 0) }
                    key("再生位置を戻す", "[") { model.moveCursor(bySteps: -1) }
                    key("再生位置を進める", "]") { model.moveCursor(bySteps: 1) }
                }
                Group {
                    key("選択ツール", "1") { model.settings.tool = .select }
                    key("ペンツール", "2") { model.settings.tool = .draw }
                    key("ピッチポイントツール", "5") { model.settings.tool = .pitchPoint }
                    key("ピッチ描画ツール", "1", .shift) { model.settings.tool = .drawPitch }
                }
                Group {
                    key("前の音符", .leftArrow) { model.select { $0.selectNeighbour(isNext: false, extends: false) } }
                    key("次の音符", .rightArrow) { model.select { $0.selectNeighbour(isNext: true, extends: false) } }
                    key("選択を前へ広げる", .leftArrow, .shift) { model.select { $0.selectNeighbour(isNext: false, extends: true) } }
                    key("選択を後ろへ広げる", .rightArrow, .shift) { model.select { $0.selectNeighbour(isNext: true, extends: true) } }
                    key("歌詞を編集", .return) { model.editLyrics() }
                    key("選択した音符へ移動", "f") { model.revealSelection() }
                }
                Group {
                    key("半音上げる", .upArrow) { model.select { $0.transpose(by: 1) } }
                    key("半音下げる", .downArrow) { model.select { $0.transpose(by: -1) } }
                    key("1 オクターブ上げる", .upArrow, .command) { model.select { $0.transpose(by: 12) } }
                    key("1 オクターブ下げる", .downArrow, .command) { model.select { $0.transpose(by: -12) } }
                    key("前へ動かす", .leftArrow, .command) { model.select { $0.moveSelection(by: -1, step: step) } }
                    key("後ろへ動かす", .rightArrow, .command) { model.select { $0.moveSelection(by: 1, step: step) } }
                    key("短くする", .leftArrow, .option) { model.change { $0.resizeSelection(by: -1, step: step) } }
                    key("長くする", .rightArrow, .option) { model.change { $0.resizeSelection(by: 1, step: step) } }
                }
                .disabled(model.selection.isEmpty)
                Group {
                    key("音素", "o") { model.settings.arePhonemesShown.toggle() }
                    key("表情", "l") { model.settings.areExpressionsShown.toggle() }
                    key("プロパティ", "\\") { model.settings.isPropertiesShown.toggle() }
                    key("ピッチ曲線", "i") { model.settings.isPitchShown.toggle() }
                    key("ビブラート", "u") { model.settings.isVibratoShown.toggle() }
                    key("ガイド音", "y") { model.isGuideOn.toggle() }
                    key("スナップ", "p") { model.settings.isSnapOn.toggle() }
                    key("横に拡大", "e") { layout.pointsPerQuarter *= 1.25 }
                    key("横に縮小", "q") { layout.pointsPerQuarter /= 1.25 }
                }
            }
        }
        // While text is typed, they are for the text.
        .disabled(model.isTyping || model.lyricIndex != nil || model.aliasPlace != nil || model.isEditingLyrics || !model.parts.isEmpty)
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var step: GridStep { model.settings.gridStep }

    private func key(_ title: String, _ key: KeyEquivalent, _ modifiers: EventModifiers = [], action: @escaping () -> Void) -> some View {
        Button(title, action: action).keyboardShortcut(key, modifiers: modifiers)
    }
}
#endif
