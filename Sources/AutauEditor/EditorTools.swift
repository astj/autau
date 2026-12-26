#if canImport(SwiftUI)
import AutauCore
import SwiftUI

/// What is needed for editing notes, under the toolbar. Only the middle depends on the tool, so that nothing else moves.
struct EditorTools: View {
    @ObservedObject var model: EditorModel
    /// Whether there is no room for the names of the panels.
    var isNarrow: Bool
    /// Whether the toolbar is in the same row.
    var isLow: Bool
    /// Whether the panels under the piano roll have room.
    var hasRoomForPhonemes: Bool
    var hasRoomForExpressions: Bool

    var body: some View {
        HStack(spacing: 8) {
            tools
            grid
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    switch model.settings.tool {
                    case .select:
                        // With a mouse, dragging and the keys do the same.
                        #if !os(macOS)
                        toggle("複数選択", "オンの間は、タップで音符を選択に足し引きし、なぞった範囲の音符を選びます。オフのときも、何もない所を長押ししてからなぞると範囲を選べます。",
                               isOn: $model.settings.selectsSeveral)
                        #endif
                    case .draw: length
                    case .pitchPoint: pitchPointSettings
                    case .drawPitch: pitchPenSettings
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(maxWidth: isLow ? 110 : .infinity)
            editMenu
            HStack(spacing: 4) {
                panel("音素", "character.textbox", "音素のタイミングを、ピアノロールの下に出します。", isOn: $model.settings.arePhonemesShown)
                    .disabled(!hasRoomForPhonemes)
                panel("表情", "chart.xyaxis.line", "dynamics などのカーブを、ピアノロールの下に出します。", isOn: $model.settings.areExpressionsShown)
                    .disabled(!hasRoomForExpressions)
                panel("プロパティ", "slider.horizontal.3", "音符ごとの値と、曲のデフォルト値を出します。", isOn: $model.settings.isPropertiesShown)
            }
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 12)
        .frame(height: isLow ? 40 : 46)
        .fixedSize(horizontal: isLow, vertical: false)
    }

    private func panel(_ title: String, _ image: String, _ explanation: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            if isNarrow { Image(systemName: image) } else { Text(title) }
        }
        .toggleStyle(.button)
        .fixedSize()
        .help(explanation)
        .accessibilityLabel(title)
        .accessibilityHint(explanation)
    }

    private var editMenu: some View {
        Menu {
            Button("歌詞を編集") { model.editLyrics() }.disabled(model.document.score.notes.isEmpty)
            Divider()
            Button("切り取り") { model.cut() }.disabled(model.selection.isEmpty)
            Button("コピー") { model.copy() }.disabled(model.selection.isEmpty)
            Button("再生位置に貼り付け") { model.paste() }.disabled(model.clipboard.isEmpty)
            Button("すべて選択") { model.selectAll() }.disabled(model.document.score.notes.isEmpty)
            Divider()
            Button("削除", role: .destructive) { model.delete() }.disabled(!model.canDelete)
        } label: {
            if isNarrow { Image(systemName: "pencil.and.list.clipboard") } else { Text("編集") }
        }
        .fixedSize()
        .accessibilityLabel("編集")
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
                .help(tool.explanation.map { "\(tool.title)。\($0)" } ?? tool.title)
                .accessibilityLabel(tool.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.15)))
        .fixedSize()
    }

    private var grid: some View {
        Menu {
            Toggle("スナップ", isOn: $model.settings.isSnapOn)
            // An iPad shows no help for what is touched.
            Section("音符の位置と長さをそろえる細かさ") {
                Picker("グリッド幅", selection: $model.settings.grid) {
                    Text("自動　拡大率に合わせる").tag(GridStep?.none)
                    ForEach(GridStep.allCases.filter { $0 != .free }, id: \.self) { Text("\($0.fraction)　\($0.title)").tag(GridStep?.some($0)) }
                }
                .pickerStyle(.inline)
            }
        } label: {
            let width = model.settings.grid.map(\.fraction) ?? "自動 \(model.settings.gridStep.fraction)"
            Text(width).strikethrough(!model.settings.isSnapOn).monospacedDigit()
        }
        .fixedSize()
        .help("グリッド幅。音符の位置と長さをそろえる細かさ")
        .accessibilityLabel("グリッド幅: \(model.settings.gridStep.title)\(model.settings.isSnapOn ? "" : "、スナップなし")")
    }

    private var length: some View {
        menu("Length", "タップで書く音符の長さ。なぞると、なぞった長さになります。", selection: $model.settings.noteLength, values: [nil] + Self.lengths.map(\.ticks)) { ticks in
            Self.lengths.first { $0.ticks == ticks }?.title ?? "グリッド幅と同じ"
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
        toggle("前の音符にスナップ", "音符のピッチを、前の音符の高さから始めます。",
               isOn: Binding(get: { content.snapsPitch ?? true }, set: { snaps in model.change { $0.setSnapsPitch(snaps) } }))
            .disabled(content.snapsPitch == nil)
    }

    @ViewBuilder
    private var pitchPenSettings: some View {
        ToolHelp(title: EditorTool.drawPitch.title, text: """
            なぞったとおりにピッチを描きます。描いた分は、音符のピッチに足す曲線（PITD）になります。
            「リセット」に切り替えてなぞると、そこに描いた分が消えます。\(PitchPen.keyHelp)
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
        case .pitchPoint: "ピッチポイントツール"
        case .drawPitch: "ピッチ描画ツール"
        }
    }

    var explanation: String? {
        #if os(macOS)
        if self == .select { return "ドラッグで囲んだ音符を選びます。Shift を押しながらクリックすると、そこまでの音符をまとめて選び、⌘ を押しながらクリックすると、1 つずつ足し引きします。" }
        #endif
        return nil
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
            .popover(isPresented: $isShown) { Explanation(title: title, text: text) }
    }
}

struct Explanation: View {
    var title: String
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 380, alignment: .leading)
        .padding()
    }
}

extension PitchPen {
    /// Goes on in the same line.
    static var keyHelp: String {
        #if os(macOS)
        "⌘ を押している間は、描画とリセットが入れ替わります。"
        #else
        ""
        #endif
    }
}

extension PitchPoint.Shape {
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

    /// Of a whole note.
    var fraction: String { "1/\(4 * TimeAxis.ticksPerQuarter / rawValue)" }
}
#endif
