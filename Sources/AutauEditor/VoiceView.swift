#if canImport(SwiftUI)
import AutauCore
import SwiftUI

/// How the selected notes are sung, or those that have nothing of their own.
///
/// The names are those of UTAU and OpenUtau, so that what is written about them helps here too.
/// What they mean is in the explanations.
struct VoiceView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        let content = model.content
        let target = model.settings.showsDefaults ? VoiceTarget.song : .selection
        VStack(spacing: 0) {
            HStack {
                Text("プロパティ").font(.headline)
                Spacer()
                Button { model.settings.isPropertiesShown = false } label: { Image(systemName: "xmark").frame(width: 32, height: 32).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("プロパティを閉じる")
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.top, 4)
            // Only this chooses, whatever is selected or not, so that no change goes where it was not meant to.
            Picker("対象", selection: $model.settings.showsDefaults) {
                Text("選択中の音符").tag(false)
                Text("曲のデフォルト値").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if target == .selection, content.selection.isEmpty {
                        Text("音符を選ぶと、その音符の値が出ます。").font(.callout).foregroundColor(.secondary)
                    } else {
                        Text(target == .song ? "自分の値を持たない、すべての音符に使われます。" : "\(content.selection.count) 音を選択中").font(.caption).foregroundColor(.secondary)
                    }
                    Group {
                        expressions(content, target)
                        if target == .selection { vibrato(content) }
                    }
                    .disabled(target == .selection && content.selection.isEmpty)
                }
                .padding(14)
            }
        }
        // Those of another target, or of other notes, are not to get what was being typed.
        .id(target == .song)
        .onDisappear { model.isTyping = false }
    }

    @ViewBuilder
    private func expressions(_ content: EditorContent, _ target: VoiceTarget) -> some View {
        let choices = model.status.choices
        if !choices.colors.isEmpty {
            ColorRow(colors: choices.colors, color: content.voiceColor(for: target),
                     reset: content.isVoiceColorSet(for: target) ? { model.change { $0.setVoiceColor(nil, of: target) } } : nil) { color in
                model.change { $0.setVoiceColor(color, of: target) }
            }
        }
        ForEach(Self.expressions, id: \.expression) { item in
            let expression = item.expression
            let isSupported = model.status.renderer.expressions.contains(expression) || choices.expressions[expression] != nil
            let isSet = content.isSet(expression, for: target)
            // What is there but not heard is shown too, so that it can be found.
            if isSupported || (isSet && Instrument.RendererName.allCases.contains { $0.expressions.contains(expression) }) {
                ValueRow(model: model, label: item.label, range: choices.expressions[expression] ?? expression.range,
                         value: content.value(of: expression, for: target), hasCurve: isSupported && hasCurve(expression, content, target), isSupported: isSupported,
                         reset: isSet ? { model.change { $0.set(nil, for: expression, of: target) } } : nil) { value in
                    model.change { $0.set(value, for: expression, of: target) }
                }
            }
        }
        DirectRow(isOn: content.value(of: .direct, for: target) > 0,
                  reset: content.isSet(.direct, for: target) ? { model.change { $0.set(nil, for: .direct, of: target) } } : nil) { isOn in
            model.change { $0.set(isOn ? 1 : 0, for: .direct, of: target) }
        }
    }

    private func hasCurve(_ expression: NoteExpression, _ content: EditorContent, _ target: VoiceTarget) -> Bool {
        content.hasCurve(for: expression, target: target)
    }

    @ViewBuilder
    private func vibrato(_ content: EditorContent) -> some View {
        Divider()
        let vibrato = content.vibrato ?? Vibrato()
        Toggle(isOn: Binding(get: { vibrato.length > 0 }, set: { isOn in model.change { $0.setVibrato(isOn: isOn) } })) {
            Text("ビブラート").font(.headline)
        }
        if vibrato.length > 0 {
            ForEach(VibratoValue.allCases, id: \.self) { kind in
                ValueRow(model: model, label: kind.label, range: kind.range, value: kind.value(in: vibrato)) { value in
                    model.change { $0.setVibrato(value, for: kind) }
                }
            }
        }
    }

    private static let expressions: [(expression: NoteExpression, label: ValueLabel)] = [
        (.toneShift, .init("SHFT", "tone shift", "半音", "音の高さごとに録音がある音源で、何半音ずらした高さの録音を使うか。歌う高さは変わりません。")),
        (.alternate, .init("ALT", "alternate", "", "「か2」のように番号の付いた録音がある音源で、何番を使うか。0 で番号のないものを使います。")),
        (.volume, .init("VOL", "音量", "", "音符の音の大きさ。100 が標準です。")),
        (.velocity, .init("VEL", "子音速度", "", "子音の速さ。100 が標準で、大きいほど子音が短く、小さいほど長くなります。")),
        (.attack, .init("ATK", "attack", "", "音の出だしの大きさ。100 が標準で、大きいほど出だしが強く、小さいほど弱くなります。")),
        (.decay, .init("DEC", "decay", "", "音の終わりに向けて、どれだけ小さくしていくか。0 で小さくしません。")),
        (.modulation, .init("MOD", "モジュレーション", "", "録音した声がもともと持つ音程の揺れを、どれだけ残すか。0 で揺れをなくし、100 でそのまま残します。")),
        (.gender, .init("GEN", "gender", "g フラグ", "声の太さ。＋で太く低い声、−で細く高い声の感じになります。音の高さは変わりません。")),
        (.breath, .init("BRE", "breath", "B フラグ", "息の成分の量。50 で録音のまま、大きいほど息が多く、小さいほど少なくなります。")),
        (.tension, .init("TEN", "tension", "Mt フラグ", "声の張り。＋で張った強い声、−で力を抜いた声の感じになります。")),
        (.breathiness, .init("BREA", "breathiness", "Mb フラグ", "息の成分の量。0 で録音のまま、＋で息が多く、−で少なくなります。")),
        (.voicing, .init("VOI", "voicing", "Mv フラグ", "声帯の響きの量。100 で録音のまま、小さいほどささやき声に近づきます。")),
    ]
}

private struct ValueLabel {
    /// May be empty.
    var abbreviation: String
    var name: String
    /// Its unit, or what else it is called.
    var note: String
    var explanation: String

    init(_ abbreviation: String, _ name: String, _ note: String, _ explanation: String) {
        self.abbreviation = abbreviation
        self.name = name
        self.note = note
        self.explanation = explanation
    }
}

extension VibratoValue {
    var title: String { label.name }
    var unit: String { label.note }

    fileprivate var label: ValueLabel {
        switch self {
        case .length: .init("", "長さ", "%", "ビブラートをかける長さ。音符の長さに対する割合で、音符の終わり側にかかります。")
        case .period: .init("", "周期", "ms", "1 回の揺れにかかる時間。小さいほど速く揺れます。")
        case .depth: .init("", "深さ", "cent", "揺れの幅。中心からの高さで、100 cent が半音です。")
        case .fadeIn: .init("", "フェードイン", "%", "UTAU の「入」。揺れが始まってから、決めた深さに達するまで。ビブラートの長さに対する割合です。")
        case .fadeOut: .init("", "フェードアウト", "%", "UTAU の「出」。揺れが小さくなり始めてから、終わるまで。ビブラートの長さに対する割合です。")
        case .shift: .init("", "位相", "%", "揺れを波のどこから始めるか。1 周期に対する割合です。")
        case .drift: .init("", "高さ", "%", "揺れの中心を上下にずらす量。深さに対する割合です。")
        case .volumeLink: .init("", "音量の連動", "%", "揺れに合わせて音量を小さくする量。0 で音量は変わりません。")
        }
    }
}

/// The name of a value, which shows what it means when it is tapped, with something beside it and below.
private struct ExplainedRow<Value: View, Content: View>: View {
    var label: ValueLabel
    var hasCurve = false
    var isSupported = true
    var reset: (() -> Void)?
    @ViewBuilder var value: Value
    @ViewBuilder var content: Content
    @State private var isExplained = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                // An iPad shows no help for what is touched.
                Button { isExplained.toggle() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if !label.abbreviation.isEmpty { Text(label.abbreviation).font(.system(size: 13, weight: .semibold)) }
                        Text(label.name).font(.system(size: 13))
                        Text(label.note).font(.caption2).foregroundColor(.secondary)
                    }
                    .lineLimit(1)
                    .foregroundColor(.primary)
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(label.explanation)
                .accessibilityLabel("\(label.abbreviation) \(label.name)の説明")
                if hasCurve {
                    Text("カーブあり").font(.caption2).foregroundColor(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .overlay(Capsule().stroke(Color.secondary.opacity(0.5), lineWidth: 0.5))
                }
                Spacer(minLength: 0)
                value
                Button { reset?() } label: { Image(systemName: "arrow.counterclockwise").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(label.name)を元に戻す")
                    .opacity(reset == nil ? 0 : 1)
                    .disabled(reset == nil)
            }
            content
            if isExplained {
                Text(label.explanation).font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !isSupported {
                Text("このレンダラーでは表情をサポートしていません。").font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct DirectRow: View {
    var isOn: Bool
    var reset: (() -> Void)?
    var set: (Bool) -> Void

    private static let label = ValueLabel("DIR", "direct", "", "録音を、音の高さも長さも変えずにそのまま鳴らします。息や効果音に使います。")

    var body: some View {
        ExplainedRow(label: Self.label, reset: reset) {
            Toggle(Self.label.name, isOn: Binding(get: { isOn }, set: { set($0) })).labelsHidden()
        } content: {
        }
    }
}

private struct ColorRow: View {
    var colors: [String]
    var color: String
    var reset: (() -> Void)?
    var set: (String) -> Void

    private static let label = ValueLabel("CLR", "voice color", "", "「強」「囁」のように、声の表情ごとに録音がある音源で、どれを使うか。その表情にない音は、標準の録音で歌います。")

    var body: some View {
        ExplainedRow(label: Self.label, reset: reset) {
            Picker(Self.label.name, selection: Binding(get: { colors.contains(color) ? color : "" }, set: { set($0) })) {
                ForEach(colors, id: \.self) { Text($0.isEmpty ? "標準" : $0).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        } content: {
        }
    }
}

/// A slider that changes the song when it is let go, so that each drag is one step to undo. The number can be typed too.
private struct ValueRow: View {
    var model: EditorModel
    var label: ValueLabel
    var range: ClosedRange<Float>
    var value: Float
    var hasCurve = false
    var isSupported = true
    var reset: (() -> Void)?
    var set: (Float) -> Void
    @State private var isHeld = false
    /// While the slider is held.
    @State private var held: Float?
    /// What is being typed. Submitting and losing the focus both take it, so the first of them clears it.
    @State private var typed: String?
    @FocusState private var isTyping: Bool

    var body: some View {
        ExplainedRow(label: label, hasCurve: hasCurve, isSupported: isSupported, reset: reset) {
            TextField(label.name, text: Binding(get: { typed ?? shown }, set: { typed = $0 }), prompt: Text(shown))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
                #endif
                .focused($isTyping)
                .onSubmit { submit() }
                .onChange(of: isTyping) { isTyping in
                    model.isTyping = isTyping
                    // Emptied to begin with, as a tap puts the cursor anywhere between the digits.
                    if isTyping { typed = "" } else { submit() }
                }
                .padding(.horizontal, 6)
                .frame(width: 54, height: 28)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.gray.opacity(isTyping ? 0.25 : 0.12)))
                .disabled(!isSupported)
                .opacity(isSupported ? 1 : 0.4)
        } content: {
            if isSupported {
                Slider(value: Binding(get: { held ?? min(max(value, range.lowerBound), range.upperBound) }, set: { move(to: $0.rounded()) }), in: range) {
                    Text(label.name)
                } onEditingChanged: { isEditing in
                    isHeld = isEditing
                    guard !isEditing, let new = held else { return }
                    held = nil
                    if new != value { set(new) }
                }
                .labelsHidden()
                .accessibilityHint(label.explanation)
            }
        }
    }

    private var shown: String { String(format: "%.0f", held ?? value) }

    /// Accessibility moves the slider without holding it.
    private func move(to new: Float) {
        if isHeld {
            held = new
        } else if new != value {
            set(new)
        }
    }

    private func submit() {
        guard let typed else { return }
        self.typed = nil
        guard let number = Float(typed.trimmingCharacters(in: .whitespaces).applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? typed),
              number.isFinite else { return }
        let new = min(max(number.rounded(), range.lowerBound), range.upperBound)
        if new != value { set(new) }
    }
}
#endif
