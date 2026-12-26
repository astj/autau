#if canImport(SwiftUI)
import AutauCore
import SwiftUI

/// All tempos of the song.
struct TempoList: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("テンポ").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.document.score.tempos, id: \.position) { TempoRow(model: model, tempo: $0) }
                }
            }
            .frame(height: min(260, CGFloat(model.document.score.tempos.count) * 44))
            Button("再生位置にテンポ変更を追加") { model.addTempo(at: model.cursorTick) }
                .disabled(model.document.score.tempos.contains { $0.position == model.cursorTick })
        }
        .padding()
        .frame(width: 330)
    }
}

/// What can be done at a place of the ruler.
struct RulerMenu: View {
    @ObservedObject var model: EditorModel
    var tick: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let tempo = model.document.score.tempos.first(where: { $0.position == tick }) {
                Text("テンポ").font(.headline)
                TempoRow(model: model, tempo: tempo)
            } else {
                Button("テンポ変更を追加") { model.addTempo(at: tick) }
            }
            if model.loop != nil {
                Button("ループ範囲を解除") { model.setLoop(nil) }
            }
        }
        .padding()
    }
}

private struct TempoRow: View {
    @ObservedObject var model: EditorModel
    var tempo: TempoChange
    /// What is being typed. Submitting and losing the focus both take it, so the first of them clears it.
    @State private var typed: String?
    @FocusState private var isTyping: Bool

    var body: some View {
        HStack {
            Text(tempo.position == 0 ? "曲の始め" : PianoRollLayout.place(ofTick: tempo.position)).frame(width: 110, alignment: .leading)
            TextField("テンポ", text: Binding(get: { typed ?? Self.text(tempo.bpm) }, set: { typed = $0 }), prompt: Text(Self.text(tempo.bpm)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .focused($isTyping)
                .onSubmit { set() }
                .onChange(of: isTyping) { isTyping in
                    model.isTyping = isTyping
                    // Emptied to begin with, as a tap puts the cursor anywhere between the digits.
                    if isTyping { typed = "" } else { set() }
                }
                .onDisappear {
                    model.isTyping = false
                    set()
                }
            if tempo.position > 0 {
                Button { model.edit { $0.removeTempo(at: tempo.position) } } label: { Image(systemName: "trash").frame(minWidth: 32, minHeight: 32) }
                    .accessibilityLabel("このテンポを消す")
            }
        }
    }

    private static func text(_ bpm: Double) -> String { String(format: "%.2f", bpm) }

    private func set() {
        guard let typed else { return }
        self.typed = nil
        guard let bpm = Double(typed), let old = model.document.score.tempos.first(where: { $0.position == tempo.position }),
              typed != Self.text(old.bpm) else { return }
        model.edit { $0.setTempo(bpm, at: tempo.position) }
    }
}
#endif
