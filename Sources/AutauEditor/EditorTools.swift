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
                tools
                switch model.settings.tool {
                case .select, .draw, .range: noteSettings
                case .pitchPoint: pitchPointSettings
                case .drawPitch: pitchPenSettings
                }
                Divider().frame(height: 20)
                button("歌詞", "character.cursor.ibeam") { model.beginLyric(at: model.selection.first!) }
                    .disabled(model.selection.isEmpty)
                button("音符のプロパティ", "waveform.path") { isShowingVoice = true }
                    .popover(isPresented: $isShowingVoice) { VoiceView(model: model) }
                Toggle(isOn: $model.settings.isLaneShown) { Image(systemName: "chart.xyaxis.line") }
                    .toggleStyle(.button)
                    .accessibilityLabel("音素とカーブ")
                    .help("音素のタイミングと、dynamics などのカーブを、ピアノロールの下に出します。")
                button("すべて選択", "checkmark.rectangle.stack") { model.selectAll() }
                    .keyboardShortcut(shortcut("a"))
                    .disabled(model.document.score.notes.isEmpty)
                button("コピー", "doc.on.doc") { model.copy() }
                    .keyboardShortcut(shortcut("c"))
                    .disabled(model.selection.isEmpty)
                button("再生位置に貼り付け", "doc.on.clipboard") { model.paste() }
                    .keyboardShortcut(shortcut("v"))
                    .disabled(model.clipboard.isEmpty)
                // With a pitch point selected, not the note that it belongs to.
                button("削除", "trash") { model.change { $0.pitchPoint == nil ? $0.deleteSelection() : $0.deletePitchPoint() } }
                    .keyboardShortcut(shortcut(.delete, modifiers: []))
                    .disabled(model.pitchPoint == nil ? model.selection.isEmpty : !model.content.canDeletePitchPoint)
            }
            .buttonStyle(.bordered)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    /// Each as wide as its name, where a picker would make all as wide as the longest.
    private var tools: some View {
        HStack(spacing: 2) {
            ForEach(EditorTool.allCases, id: \.self) { tool in
                let isSelected = model.settings.tool == tool
                Button { model.settings.tool = tool } label: {
                    Text(tool.shortTitle)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .foregroundColor(isSelected ? .white : .primary)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Color.accentColor : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tool.title)
                .accessibilityLabel(tool.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.15)))
        .fixedSize()
    }

    @ViewBuilder
    private var noteSettings: some View {
        menu("Quantize", "音符の位置と長さをそろえる細かさ", selection: $model.settings.step, values: GridStep.allCases, title: \.title)
        menu("Length", "ペンツールで書く音符の長さ", selection: $model.settings.noteLength, values: Self.lengths.map(\.ticks)) { ticks in
            Self.lengths.first { $0.ticks == ticks }?.title ?? ""
        }
    }

    @ViewBuilder
    private var pitchPointSettings: some View {
        let content = model.content
        ToolHelp(title: EditorTool.pitchPoint.title, text: """
            赤い線の上の丸がピッチポイントです。ドラッグすると動きます。
            丸と丸の間をタップすると、ポイントが増えます。
            最後のポイントは、音符の高さのまま左右にだけ動きます。右へ広げると、その間にポイントを足せます。
            """)
        menu("カーブ形状", "選んだポイントから次のポイントまでの、線の曲がり方",
             selection: Binding(get: { content.selectedPitchPoint?.shape ?? .sineInOut }, set: { shape in model.change { $0.setPitchShape(shape) } }),
             values: [.sineInOut, .linear, .sineIn, .sineOut], title: \.title)
            .disabled(content.selectedPitchPoint == nil)
        button("点を削除", "minus.circle") { model.change { $0.deletePitchPoint() } }
            .disabled(!content.canDeletePitchPoint)
        toggle("前の音符にスナップ", "音符のピッチを、前の音符の高さから始めます。",
               isOn: Binding(get: { content.snapsPitch ?? true }, set: { snaps in model.change { $0.setSnapsPitch(snaps) } }))
            .disabled(content.snapsPitch == nil)
        Button("ピッチベンドをリセット") { model.change { $0.resetPitchBends() } }
            .help("選んだ音符のピッチポイントを、最初の形に戻します。")
            .disabled(content.selection.isEmpty)
    }

    @ViewBuilder
    private var pitchPenSettings: some View {
        ToolHelp(title: EditorTool.drawPitch.title, text: """
            なぞったとおりにピッチを描きます。描いた分は、音符のピッチに足す曲線（PITD）になります。
            「リセット」に切り替えてなぞると、そこに描いた分が消えます。
            音符を動かしても、描いた曲線は元の場所に残ります。
            2 本指で、スクロールと拡大ができます。
            ピッチ上書きモードがオフのときは、描いた線を中心にビブラートがかかります。オンのときは、描いた線のとおりになります。
            """)
        Picker("ピッチ描画ツールの動作", selection: $model.settings.pitchPen) {
            Text("描画").tag(PitchPen.draw)
            Text("リセット").tag(PitchPen.reset)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        toggle("ピッチ上書きモード", "ビブラートも含めて、描いた線のとおりのピッチにします。", isOn: $model.settings.overwritesPitch)
    }

    private func toggle(_ title: String, _ explanation: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .toggleStyle(.button)
            .fixedSize()
            .help(explanation)
            .accessibilityHint(explanation)
    }

    private static let lengths: [(ticks: Int, title: String)] = [
        (1920, "全音符"), (960, "2分音符"), (720, "付点4分音符"), (480, "4分音符"), (360, "付点8分音符"), (240, "8分音符"), (120, "16分音符"), (60, "32分音符"),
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

    private func menu<Value: Hashable>(_ name: String, _ explanation: String, selection: Binding<Value>, values: [Value],
                                       title: @escaping (Value) -> String) -> some View {
        Menu {
            // An iPad shows no help for what is touched.
            Text(explanation)
            Picker(name, selection: selection) {
                ForEach(values, id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Text("\(name) \(title(selection.wrappedValue))")
        }
        .fixedSize()
        .help(explanation)
        .accessibilityLabel("\(name): \(title(selection.wrappedValue))")
        .accessibilityHint(explanation)
    }
}

private extension EditorTool {
    var title: String {
        switch self {
        case .select: "選択ツール"
        case .draw: "ペンツール"
        case .range: "範囲選択"
        case .pitchPoint: "ピッチポイントツール"
        case .drawPitch: "ピッチ描画ツール"
        }
    }

    /// Among other tools.
    var shortTitle: String { title.replacingOccurrences(of: "ツール", with: "") }
}

/// How a tool works, for where nothing shows on hovering.
struct ToolHelp: View {
    var title: String
    var text: String
    @State private var isShown = false

    var body: some View {
        Button { isShown = true } label: { Image(systemName: "questionmark.circle") }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(title)の説明")
            .help(text)
            .popover(isPresented: $isShown) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.headline)
                    Text(text).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 380, alignment: .leading)
                .padding()
            }
    }
}

private extension PitchPoint.Shape {
    var title: String {
        switch self {
        case .sineInOut: "イーズイン/アウト"
        case .linear: "直線"
        case .sineIn: "イーズイン"
        case .sineOut: "イーズアウト"
        }
    }
}

private extension GridStep {
    var title: String {
        switch self {
        case .quarter: "4分音符"
        case .eighth: "8分音符"
        case .eighthTriplet: "8分3連"
        case .sixteenth: "16分音符"
        case .sixteenthTriplet: "16分3連"
        case .thirtySecond: "32分音符"
        case .free: "なし"
        }
    }
}
#endif
