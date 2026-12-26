#if canImport(SwiftUI)
import AutauCore
import SwiftUI

/// How the selected notes are sung or, with none selected, the whole song.
///
/// The names are those of UTAU and OpenUtau, so that what is written about them helps here too.
/// What they mean is in the explanations.
struct VoiceView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        let content = model.content
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(content.selection.isEmpty ? "音符のプロパティ（曲全体）" : "音符のプロパティ（選択中の \(content.selection.count) 音）").font(.headline)
                Text("名前をタップすると、説明が出ます。").font(.caption).foregroundColor(.secondary)
                let choices = model.status.choices
                if !choices.colors.isEmpty {
                    ColorRow(colors: choices.colors, color: content.voiceColor,
                             reset: content.isVoiceColorSet ? { model.change { $0.setVoiceColor(nil) } } : nil) { color in
                        model.change { $0.setVoiceColor(color) }
                    }
                }
                ForEach(Self.expressions.filter { model.status.renderer.expressions.contains($0.expression) || choices.expressions[$0.expression] != nil },
                        id: \.expression) { item in
                    ValueRow(label: item.label, range: choices.expressions[item.expression] ?? item.expression.range, value: content.value(of: item.expression),
                             reset: content.isSet(item.expression) ? { model.change { $0.set(nil, for: item.expression) } } : nil) { value in
                        model.change { $0.set(value, for: item.expression) }
                    }
                }
                DirectRow(isOn: content.value(of: .direct) > 0, reset: content.isSet(.direct) ? { model.change { $0.set(nil, for: .direct) } } : nil) { isOn in
                    model.change { $0.set(isOn ? 1 : 0, for: .direct) }
                }
                Divider()
                if let vibrato = content.vibrato {
                    Toggle(isOn: Binding(get: { vibrato.length > 0 }, set: { isOn in model.change { $0.setVibrato(isOn: isOn) } })) {
                        Text("ビブラート").font(.headline)
                    }
                    if vibrato.length > 0 {
                        ForEach(VibratoValue.allCases, id: \.self) { kind in
                            ValueRow(label: kind.label, range: kind.range, value: kind.value(in: vibrato)) { value in
                                model.change { $0.setVibrato(value, for: kind) }
                            }
                        }
                    }
                } else {
                    Text("音符を選ぶと、その音符だけの値とビブラートを決められます。").font(.callout).foregroundColor(.secondary)
                }
            }
            .padding()
        }
        .frame(width: 500)
        .frame(minHeight: 280, idealHeight: content.vibrato.map { $0.length > 0 ? 800 : 460 } ?? 460)
    }

    private static let expressions: [(expression: NoteExpression, label: ValueLabel)] = [
        (.toneShift, .init("tone shift", "SHFT / 半音", "音の高さごとに録音がある音源で、何半音ずらした高さの録音を使うか。歌う高さは変わりません。")),
        (.alternate, .init("alternate", "ALT", "「か2」のように番号の付いた録音がある音源で、何番を使うか。0 で番号のないものを使います。")),
        (.volume, .init("音量", "VOL", "音符の音の大きさ。100 が標準です。")),
        (.velocity, .init("子音速度", "VEL", "子音の速さ。100 が標準で、大きいほど子音が短く、小さいほど長くなります。")),
        (.attack, .init("attack", "ATK", "音の出だしの大きさ。100 が標準で、大きいほど出だしが強く、小さいほど弱くなります。")),
        (.decay, .init("decay", "DEC", "音の終わりに向けて、どれだけ小さくしていくか。0 で小さくしません。")),
        (.modulation, .init("モジュレーション", "MOD", "録音した声がもともと持つ音程の揺れを、どれだけ残すか。0 で揺れをなくし、100 でそのまま残します。")),
        (.gender, .init("gender", "GEN / g フラグ", "声の太さ。＋で太く低い声、−で細く高い声の感じになります。音の高さは変わりません。")),
        (.breath, .init("breath", "BRE / B フラグ", "息の成分の量。50 で録音のまま、大きいほど息が多く、小さいほど少なくなります。")),
        (.tension, .init("tension", "TEN / Mt フラグ", "声の張り。＋で張った強い声、−で力を抜いた声の感じになります。")),
        (.breathiness, .init("breathiness", "BREA / Mb フラグ", "息の成分の量。0 で録音のまま、＋で息が多く、−で少なくなります。")),
        (.voicing, .init("voicing", "VOI / Mv フラグ", "声帯の響きの量。100 で録音のまま、小さいほどささやき声に近づきます。")),
    ]
}

private struct ValueLabel {
    var name: String
    /// Its unit, or what else it is called.
    var note: String
    var explanation: String

    init(_ name: String, _ note: String, _ explanation: String) {
        self.name = name
        self.note = note
        self.explanation = explanation
    }
}

private extension VibratoValue {
    var label: ValueLabel {
        switch self {
        case .length: .init("長さ", "%", "ビブラートをかける長さ。音符の長さに対する割合で、音符の終わり側にかかります。")
        case .period: .init("周期", "ms", "1 回の揺れにかかる時間。小さいほど速く揺れます。")
        case .depth: .init("深さ", "cent", "揺れの幅。中心からの高さで、100 cent が半音です。")
        case .fadeIn: .init("入", "%", "揺れが始まってから、決めた深さに達するまで。ビブラートの長さに対する割合です。")
        case .fadeOut: .init("出", "%", "揺れが小さくなり始めてから、終わるまで。ビブラートの長さに対する割合です。")
        case .shift: .init("位相", "%", "揺れを波のどこから始めるか。1 周期に対する割合です。")
        case .drift: .init("高さ", "%", "揺れの中心を上下にずらす量。深さに対する割合です。")
        case .volumeLink: .init("音量の連動", "%", "揺れに合わせて音量を小さくする量。0 で音量は変わりません。")
        }
    }
}

/// The name of a value, which shows what it means when it is tapped.
private struct ExplainedRow<Content: View>: View {
    var label: ValueLabel
    var reset: (() -> Void)?
    @ViewBuilder var content: Content
    @State private var isExplained = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                // An iPad shows no help for what is touched.
                Button { isExplained.toggle() } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(label.name).foregroundColor(.primary)
                        Text(label.note).font(.caption2).foregroundColor(.secondary)
                    }
                    .frame(width: 140, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(label.explanation)
                .accessibilityLabel("\(label.name)の説明")
                content
                Button { reset?() } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(label.name)を元に戻す")
                    .opacity(reset == nil ? 0 : 1)
                    .disabled(reset == nil)
            }
            if isExplained {
                Text(label.explanation).font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct DirectRow: View {
    var isOn: Bool
    var reset: (() -> Void)?
    var set: (Bool) -> Void

    private static let label = ValueLabel("direct", "DIR", "録音を、音の高さも長さも変えずにそのまま鳴らします。息や効果音に使います。")

    var body: some View {
        ExplainedRow(label: Self.label, reset: reset) {
            Toggle(Self.label.name, isOn: Binding(get: { isOn }, set: { set($0) }))
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ColorRow: View {
    var colors: [String]
    var color: String
    var reset: (() -> Void)?
    var set: (String) -> Void

    private static let label = ValueLabel("voice color", "CLR", "「強」「囁」のように、声の表情ごとに録音がある音源で、どれを使うか。その表情にない音は、標準の録音で歌います。")

    var body: some View {
        ExplainedRow(label: Self.label, reset: reset) {
            Picker(Self.label.name, selection: Binding(get: { colors.contains(color) ? color : "" }, set: { set($0) })) {
                ForEach(colors, id: \.self) { Text($0.isEmpty ? "標準" : $0).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A slider that changes the song when it is let go, so that each drag is one step to undo.
private struct ValueRow: View {
    var label: ValueLabel
    var range: ClosedRange<Float>
    var value: Float
    var reset: (() -> Void)?
    var set: (Float) -> Void
    @State private var isHeld = false
    /// While the slider is held.
    @State private var held: Float?

    var body: some View {
        ExplainedRow(label: label, reset: reset) {
            Slider(value: Binding(get: { held ?? value }, set: { move(to: $0.rounded()) }), in: range) {
                Text(label.name)
            } onEditingChanged: { isEditing in
                isHeld = isEditing
                guard !isEditing, let new = held else { return }
                held = nil
                if new != value { set(new) }
            }
            .labelsHidden()
            .accessibilityHint(label.explanation)
            Text(String(format: "%.0f", held ?? value)).monospacedDigit().frame(width: 40, alignment: .trailing)
        }
    }

    /// Accessibility moves the slider without holding it.
    private func move(to new: Float) {
        if isHeld {
            held = new
        } else if new != value {
            set(new)
        }
    }
}
#endif
