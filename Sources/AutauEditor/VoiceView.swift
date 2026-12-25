#if canImport(SwiftUI)
import AutauCore
import SwiftUI

/// How the selected notes are sung or, with none selected, the whole song.
struct VoiceView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        let content = model.content
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(content.selection.isEmpty ? "声（曲全体）" : "声（選択中の \(content.selection.count) 音）").font(.headline)
                ForEach(Self.expressions, id: \.expression) { item in
                    ValueRow(title: item.title, range: item.expression.range, value: content.value(of: item.expression),
                             reset: content.isSet(item.expression) ? { model.change { $0.set(nil, for: item.expression) } } : nil) { value in
                        model.change { $0.set(value, for: item.expression) }
                    }
                }
                Divider()
                if let vibrato = content.vibrato {
                    Toggle(isOn: Binding(get: { vibrato.length > 0 }, set: { isOn in model.change { $0.setVibrato(isOn: isOn) } })) {
                        Text("ビブラート").font(.headline)
                    }
                    if vibrato.length > 0 {
                        ForEach(VibratoValue.allCases, id: \.self) { kind in
                            ValueRow(title: kind.title, range: kind.range, value: kind.value(in: vibrato)) { value in
                                model.change { $0.setVibrato(value, for: kind) }
                            }
                        }
                    }
                } else {
                    Text("音符を選ぶと、その音符だけの声とビブラートを決められます。").font(.callout).foregroundColor(.secondary)
                }
            }
            .padding()
        }
        .frame(width: 440)
        .frame(minHeight: 280, idealHeight: content.vibrato.map { $0.length > 0 ? 620 : 400 } ?? 400)
    }

    private static let expressions: [(expression: NoteExpression, title: String)] = [
        (.volume, "音量"), (.velocity, "子音の速さ"), (.gender, "ジェンダー"), (.breath, "息"), (.lowpass, "こもり"), (.modulation, "元の揺れ"),
    ]
}

private extension VibratoValue {
    var title: String {
        switch self {
        case .length: "長さ (%)"
        case .depth: "深さ (セント)"
        case .period: "周期 (ミリ秒)"
        case .fadeIn: "入り (%)"
        case .fadeOut: "抜け (%)"
        }
    }
}

/// A slider that changes the song when it is let go, so that each drag is one step to undo.
private struct ValueRow: View {
    var title: String
    var range: ClosedRange<Float>
    var value: Float
    var reset: (() -> Void)?
    var set: (Float) -> Void
    @State private var isHeld = false
    /// While the slider is held.
    @State private var held: Float?

    var body: some View {
        HStack(spacing: 10) {
            Text(title).frame(width: 110, alignment: .leading)
            Slider(value: Binding(get: { held ?? value }, set: { move(to: $0.rounded()) }), in: range) {
                Text(title)
            } onEditingChanged: { isEditing in
                isHeld = isEditing
                guard !isEditing, let new = held else { return }
                held = nil
                if new != value { set(new) }
            }
            .labelsHidden()
            Text(String(format: "%.0f", held ?? value)).monospacedDigit().frame(width: 40, alignment: .trailing)
            Button { reset?() } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(title)を元に戻す")
                .opacity(reset == nil ? 0 : 1)
                .disabled(reset == nil)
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
