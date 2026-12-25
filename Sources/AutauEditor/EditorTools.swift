#if canImport(SwiftUI)
import AutauCore
import SwiftUI

/// What is needed for editing notes, under the toolbar.
struct EditorTools: View {
    @ObservedObject var model: EditorModel
    /// Whether keys are for typing elsewhere.
    var isTyping: Bool
    @State private var isShowingVoice = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Picker("道具", selection: $model.settings.tool) {
                    ForEach(EditorTool.allCases, id: \.self) { tool in
                        Label(tool.title, systemImage: tool.image).tag(tool)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                menu("マス目", selection: $model.settings.step, values: GridStep.allCases, title: \.title)
                menu("書く長さ", selection: $model.settings.noteLength, values: Self.lengths.map(\.ticks)) { ticks in
                    Self.lengths.first { $0.ticks == ticks }?.title ?? ""
                }
                Divider().frame(height: 20)
                button("歌詞", "character.cursor.ibeam") { model.beginLyric(at: model.selection.first!) }
                    .disabled(model.selection.isEmpty)
                button("声とビブラート", "waveform.path") { isShowingVoice = true }
                    .popover(isPresented: $isShowingVoice) { VoiceView(model: model) }
                button("すべて選択", "checkmark.rectangle.stack") { model.selectAll() }
                    .keyboardShortcut(shortcut("a"))
                    .disabled(model.document.score.notes.isEmpty)
                button("コピー", "doc.on.doc") { model.copy() }
                    .keyboardShortcut(shortcut("c"))
                    .disabled(model.selection.isEmpty)
                button("再生位置に貼り付け", "doc.on.clipboard") { model.paste() }
                    .keyboardShortcut(shortcut("v"))
                    .disabled(model.clipboard.isEmpty)
                button("削除", "trash") { model.change { $0.deleteSelection() } }
                    .keyboardShortcut(shortcut(.delete, modifiers: []))
                    .disabled(model.selection.isEmpty)
            }
            .buttonStyle(.bordered)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    private static let lengths: [(ticks: Int, title: String)] = [
        (1920, "全音符"), (960, "2 分"), (720, "付点 4 分"), (480, "4 分"), (360, "付点 8 分"), (240, "8 分"), (120, "16 分"), (60, "32 分"),
    ]

    /// Not while a lyric is typed, where these keys edit the text.
    private func shortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> KeyboardShortcut? {
        isTyping || model.lyricIndex != nil ? nil : KeyboardShortcut(key, modifiers: modifiers)
    }

    private func button(_ title: String, _ image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: image) }
            .accessibilityLabel(title)
            .help(title)
    }

    private func menu<Value: Hashable>(_ name: String, selection: Binding<Value>, values: [Value], title: @escaping (Value) -> String) -> some View {
        Menu {
            Picker(name, selection: selection) {
                ForEach(values, id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Text("\(name) \(title(selection.wrappedValue))")
        }
        .fixedSize()
        .accessibilityLabel("\(name): \(title(selection.wrappedValue))")
    }
}

private extension EditorTool {
    var title: String {
        switch self {
        case .select: "選択"
        case .draw: "鉛筆"
        case .range: "範囲"
        }
    }

    var image: String {
        switch self {
        case .select: "cursorarrow"
        case .draw: "pencil"
        case .range: "rectangle.dashed"
        }
    }
}

private extension GridStep {
    var title: String {
        switch self {
        case .quarter: "1/4"
        case .eighth: "1/8"
        case .eighthTriplet: "1/8 三連"
        case .sixteenth: "1/16"
        case .sixteenthTriplet: "1/16 三連"
        case .thirtySecond: "1/32"
        case .free: "なし"
        }
    }
}
#endif
