#if canImport(SwiftUI)
import AutauCore
import SwiftUI

/// Next to the selected notes or pitch points: why one cannot be sung, and what can be done with them. A Mac has a menu
/// for the latter (`NoteMenu`).
struct NoteBar: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundColor(.orange).padding(.horizontal, 8).padding(.top, 4)
                    #if os(macOS)
                    .padding(.bottom, 4)
                    #endif
            }
            #if !os(macOS)
            HStack(spacing: 0) {
                if model.settings.tool == .pitchPoint { pitchButtons } else { noteButtons }
            }
            #endif
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 10).fill(.regularMaterial).shadow(color: .black.opacity(0.25), radius: 4, y: 1))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.4), lineWidth: 0.5))
        .fixedSize()
    }

    #if !os(macOS)
    @ViewBuilder
    private var noteButtons: some View {
        Button { model.editLyrics() } label: { Text("歌詞を編集").padding(.horizontal, 8).frame(height: 40).contentShape(Rectangle()) }
        button("コピー", "doc.on.doc") { model.copy() }
        button("切り取り", "scissors") { model.cut() }
        button("分割", "square.split.2x1") { model.split() }
            .disabled(!model.content.canSplitSelection(at: model.cursorTick, step: model.settings.gridStep))
            .help("再生位置が音符の中にあるときはそこで、ないときは真ん中で分けます。")
        button("削除", "trash") { model.delete() }.disabled(!model.canDelete)
        Menu {
            if model.player != nil { Button("選択した音符を再生") { model.playSelection() } }
            Button("プロパティ") {
                model.settings.isPropertiesShown = true
                model.settings.showsDefaults = false
            }
            Button("ピッチベンドをリセット") { model.change { $0.resetPitchBends() } }
            Button("音素タイミングとエンベロープをリセット") { model.change { $0.resetPhonemes() } }
                .disabled(!model.content.canResetPhonemes)
        } label: {
            Image(systemName: "ellipsis").frame(width: 40, height: 40).contentShape(Rectangle())
        }
        .accessibilityLabel("そのほかの操作")
    }

    @ViewBuilder
    private var pitchButtons: some View {
        Button { model.change { $0.deletePitchPoint() } } label: { Text("点を削除").padding(.horizontal, 8).frame(height: 40).contentShape(Rectangle()) }
            .disabled(!model.content.canDeletePitchPoint)
        Button { model.change { $0.resetPitchBends() } } label: { Text("ピッチベンドをリセット").padding(.horizontal, 8).frame(height: 40).contentShape(Rectangle()) }
            .help("選んだ音符のピッチポイントを、最初の形に戻します。")
    }

    private func button(_ title: String, _ image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: image).frame(width: 40, height: 40).contentShape(Rectangle()) }
            .accessibilityLabel(title)
            .help(title)
    }
    #endif
}
#endif
