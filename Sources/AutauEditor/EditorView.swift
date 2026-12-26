#if canImport(SwiftUI)
import AutauCore
import SwiftUI
import UniformTypeIdentifiers

/// What an app that keeps songs itself does in place of picking files.
public struct EditorActions {
    var showVoicebanks: (() -> Void)?
    var showSongs: (() -> Void)?
    var export: (() -> Void)?

    public init(showVoicebanks: (() -> Void)? = nil, showSongs: (() -> Void)? = nil, export: (() -> Void)? = nil) {
        self.showVoicebanks = showVoicebanks
        self.showSongs = showSongs
        self.export = export
    }
}

/// The window: a piano roll with what belongs to it. The same in a host and in an app of its own.
public struct EditorView: View {
    private enum Picker { case voicebank, song }

    @ObservedObject private var model: EditorModel
    private let actions: EditorActions
    @State private var layout = PianoRollLayout()
    @State private var isPicking = false
    @State private var picker = Picker.song
    @State private var isShowingSettings = false
    @State private var size = CGSize.zero

    public init(model: EditorModel, actions: EditorActions = EditorActions()) {
        self.model = model
        self.actions = actions
    }

    public var body: some View {
        VStack(spacing: 0) {
            // The same views in either, so that what they have open stays when the keyboard makes it low.
            (isLow ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))) {
                toolbar
                    .labelStyle(ToolbarLabelStyle(isIconOnly: isLow))
                    .fixedSize(horizontal: isLow, vertical: false)
                    .padding(.horizontal, 12)
                    .padding(.vertical, isLow ? 4 : 8)
                Divider().frame(maxHeight: isLow ? 36 : nil)
                EditorTools(model: model, isTyping: isShowingSettings)
            }
            Divider()
            PianoRollView(model: model, layout: $layout)
                .overlay {
                    if let unread = model.status.unread {
                        unreadSong(unread)
                    } else if model.document.score.notes.isEmpty, model.settings.tool != .draw {
                        emptySong
                    }
                }
            Divider()
            statusBar
                .padding(.horizontal, 12)
                .padding(.vertical, isLow ? 2 : 5)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        #if os(macOS)
        // On an iPad the keyboard leaves less.
        .frame(minWidth: 560, minHeight: 360)
        #endif
        .task {
            while !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .sheet(isPresented: Binding(get: { !model.parts.isEmpty }, set: { if !$0 { model.parts = [] } })) { PartsView(model: model) }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: pickedTypes) { result in
            guard case .success(let url) = result else { return }
            switch picker {
            case .voicebank: model.openVoicebank(url)
            case .song: model.openSong(url)
            }
        }
    }

    /// In a low part of a host's window, where two rows of tools would leave little for the notes.
    private var isLow: Bool { size.height < 380 && size.width >= 760 }

    private var pickedTypes: [UTType] {
        switch picker {
        case .voicebank: [.folder]
        case .song: EditorModel.songTypes
        }
    }

    private func pick(_ picker: Picker) {
        self.picker = picker
        isPicking = true
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            if model.player != nil {
                Button { model.togglePlaying() } label: {
                    Image(systemName: model.status.isPlaying ? "stop.fill" : "play.fill").frame(width: 20)
                }
                // Not while typing, where the space bar converts to kanji.
                .keyboardShortcut(shortcut(.space, modifiers: []))
                .disabled(model.document.score.notes.isEmpty)
                .accessibilityLabel(model.status.isPlaying ? "停止" : "再生")
            }
            Button { actions.showVoicebanks?() ?? pick(.voicebank) } label: {
                Label(model.status.voicebank, systemImage: "waveform").lineLimit(1)
            }
            .accessibilityLabel("音源を選ぶ: \(model.status.voicebank)")
            Button { actions.showSongs?() ?? pick(.song) } label: {
                Label(songTitle, systemImage: "music.note").lineLimit(1)
            }
            .accessibilityLabel("曲: \(songTitle)")
            if model.instrument.renderers.count > 1 || model.status.missingRenderer != nil { rendererMenu }
            if let export = actions.export {
                button("wav を書き出す", "square.and.arrow.up", action: export).disabled(model.document.score.notes.isEmpty)
            }
            Spacer(minLength: 0)
            button("元に戻す", "arrow.uturn.backward") { model.undo() }.keyboardShortcut(shortcut("z")).disabled(!model.status.canUndo)
            button("やり直す", "arrow.uturn.forward") { model.redo() }.keyboardShortcut(shortcut("z", modifiers: [.command, .shift])).disabled(!model.status.canRedo)
            button("縮小", "minus.magnifyingglass") { layout.pointsPerQuarter /= 1.5 }
            button("拡大", "plus.magnifyingglass") { layout.pointsPerQuarter *= 1.5 }
            button("設定", "slider.horizontal.3") { isShowingSettings = true }
                .popover(isPresented: $isShowingSettings) { SettingsView(model: model) }
        }
        .buttonStyle(.bordered)
    }

    /// As in the head of a track in OpenUtau.
    private var rendererMenu: some View {
        Menu {
            // EditorView has a Picker of its own.
            SwiftUI.Picker("レンダラー", selection: Binding(get: { model.status.renderer }, set: { model.setRenderer($0) })) {
                ForEach(model.instrument.renderers, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.inline)
            if model.status.renderer == .classic {
                // Pickers in menus show neither their name nor the title of a section around them.
                // Alone, it is there to give up one that is missing.
                if model.instrument.resamplers.count > 1 || model.status.missingResampler != nil {
                    Section("Resampler") {
                        ForEach(model.instrument.resamplers, id: \.self) { resampler in
                            Toggle(resampler.rawValue, isOn: Binding(get: { model.status.resampler == resampler }, set: { _ in model.setResampler(resampler) }))
                        }
                    }
                }
                Section("Wavtool") {
                    ForEach(Renderer.Wavtool.allCases, id: \.self) { wavtool in
                        Toggle(wavtool.rawValue, isOn: Binding(get: { model.status.wavtool == wavtool }, set: { _ in model.setWavtool(wavtool) }))
                    }
                }
            }
            if let explanation { Text(explanation) }
        } label: {
            // The names differ at their ends.
            Label(model.status.renderer.rawValue, systemImage: "gearshape").lineLimit(1).truncationMode(.head)
        }
        .accessibilityLabel("レンダラー: \(model.status.renderer.rawValue)")
        .help("レンダラー（合成方法）を選びます。")
    }

    /// For what the names do not tell. The menu has no room for all of it.
    private var explanation: String? {
        if model.status.renderer == .classic {
            model.instrument.resamplers.contains(.hifisampler) ? "hifisampler は、合成に時間がかかります。" : nil
        } else {
            model.instrument.renderers.contains(.worldlineR11) ? "R1.1 は、初めて使う音の準備に時間がかかります。" : nil
        }
    }

    /// Not while text is typed, where these keys are for the text.
    private func shortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> KeyboardShortcut? {
        isShowingSettings || model.lyricIndex != nil ? nil : KeyboardShortcut(key, modifiers: modifiers)
    }

    private func button(_ title: String, _ image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: image) }
            .accessibilityLabel(title)
            .help(title)
    }

    private var songTitle: String {
        model.document.score.name.isEmpty ? (model.document.score.notes.isEmpty ? "曲を開く" : "無題") : model.document.score.name
    }

    private var emptySong: some View {
        VStack(spacing: 10) {
            Text("曲がありません").font(.headline)
            Button("ペンツールで書く") { model.settings.tool = .draw }
            Button("UST / USTX / MIDI を開く…") { pick(.song) }
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    /// Leaves touches to the piano roll, where a new song may be begun.
    private func unreadSong(_ unread: Instrument.UnreadState) -> some View {
        VStack(spacing: 8) {
            Label("保存されていた曲を開けません", systemImage: "exclamationmark.triangle").font(.headline)
            Text(unread.isTooNew ? "新しい版の autau で保存された曲です。autau を更新してから開き直してください。" : "データが壊れているようです。")
            Text("このまま保存しても、元のデータは残ります。ここで曲や音源を変えると、元のデータは新しい内容に置き換わります。")
                .foregroundColor(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(16)
        .frame(maxWidth: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(8)
        .allowsHitTesting(false)
    }

    private var statusBar: some View {
        HStack(spacing: 14) {
            if model.player == nil {
                Text(model.status.isPlaying ? "再生中" : "停止中")
                if model.status.isPositionMissing {
                    Text("DAW から再生位置が届かないため、鳴らせません。").foregroundColor(.orange)
                }
            }
            TimelineView(.animation(minimumInterval: 0.1, paused: !model.status.isPlaying && model.player != nil)) { _ in
                Text(Self.time(model.playhead)).monospacedDigit()
            }
            if model.status.unread != nil {
                Text("保存されていた曲を開けません").foregroundColor(.orange)
            } else if model.status.isVoicebankMissing {
                Text("音源を選ぶと鳴らせます")
            } else if model.status.finishedCount < model.status.phraseCount {
                ProgressView(value: Double(model.status.finishedCount), total: Double(model.status.phraseCount)).frame(width: 80)
                Text("合成中 \(model.status.finishedCount) / \(model.status.phraseCount) フレーズ").monospacedDigit()
            } else {
                Text("合成済み \(model.status.phraseCount) フレーズ").monospacedDigit()
                if model.player == nil, !model.status.isPlaying, !model.status.isPositionMissing, model.status.phraseCount > 0 {
                    Text("DAW を再生すると歌います（鍵盤や MIDI では鳴りません）")
                }
            }
            if let missing = model.status.missingRenderer {
                Text("\(missing) はここでは使えないため、\(model.status.renderer.rawValue) で鳴らします。").foregroundColor(.orange)
            }
            if let missing = model.status.missingResampler {
                Text("Resampler の \(missing) はここでは使えないため、\(model.status.resampler.rawValue) で鳴らします。").foregroundColor(.orange)
            }
            if let missing = model.status.missingWavtool {
                Text("Wavtool の \(missing) はここでは使えないため、\(model.status.wavtool.rawValue) で鳴らします。").foregroundColor(.orange)
            }
            if !model.status.problems.isEmpty {
                Label("歌えない音 \(model.status.problems.count)", systemImage: "exclamationmark.triangle").foregroundColor(.orange)
            }
            if model.status.isTempoWrong {
                Text("DAW と曲のテンポが違うため、位置がずれます。").foregroundColor(.orange)
            }
            if let error = model.status.error {
                Text(error).foregroundColor(.red)
            } else if !model.message.isEmpty {
                Text(model.message)
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .font(.caption)
        .foregroundColor(.secondary)
    }

    private static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, abs(seconds) < 1e6 else { return "–" }
        let tenths = Int((abs(seconds) * 10).rounded(.down))
        return String(format: "%@%d:%02d.%d", seconds <= -0.1 ? "-" : "", tenths / 600, tenths / 10 % 60, tenths % 10)
    }
}

private struct ToolbarLabelStyle: LabelStyle {
    var isIconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            if !isIconOnly { configuration.title }
        }
    }
}

/// Asks which part of a file to sing: there is one voice.
private struct PartsView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("歌わせるパートを選んでください").font(.headline)
                Spacer()
                Button("やめる") { model.parts = [] }
            }
            .padding()
            // Rows are still drawn when there are no parts any more, while this goes away.
            List(Array(model.parts.enumerated()), id: \.offset) { index, part in
                Button { model.openPart(at: index) } label: {
                    HStack {
                        Text(part.name)
                        Spacer()
                        Text(Self.summary(of: part)).foregroundColor(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(minWidth: 380, minHeight: 280)
    }

    private static func summary(of part: Score) -> String {
        let lyrics = part.notes.prefix(8).map(\.lyric).joined()
        return "\(part.notes.count) 音　\(lyrics)"
    }
}

/// What is not needed all the time.
private struct SettingsView: View {
    @ObservedObject var model: EditorModel
    @State private var lyrics = ""
    @State private var startBeat = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("テンポ").font(.headline)
            ForEach(model.document.score.tempos, id: \.position) { tempo in
                TempoRow(model: model, tempo: tempo)
            }
            Button("再生位置でテンポを変える") {
                let tick = model.cursorTick
                let bpm = model.document.score.tempos.last { $0.position <= tick }?.bpm ?? 120
                model.edit { $0.setTempo(bpm, at: tick) }
            }
            .disabled(model.document.score.tempos.contains { $0.position == model.cursorTick })
            Divider()
            Text("歌詞の一括編集").font(.headline)
            HStack {
                TextField("\(model.selection.isEmpty ? "先頭" : "選択中")の音符から順に（例: かえるのうたが）", text: $lyrics)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { setLyrics() }
                Button("入れる") { setLyrics() }.disabled(lyrics.isEmpty)
            }
            Toggle("歌詞をエイリアスとしてそのまま使う", isOn: Binding(
                get: { model.document.usesLyricsAsAliases },
                set: { model.instrument.setUsesLyricsAsAliases($0); model.refresh() }
            ))
            if model.player == nil {
                HStack {
                    Text("曲の開始位置")
                    TextField("拍", text: $startBeat)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                        .onSubmit { setStartBeat() }
                    Text("拍（4 分音符）")
                }
            }
        }
        .padding()
        .frame(width: 400)
        .onAppear { startBeat = String(model.document.startBeat) }
    }

    private func setLyrics() {
        let first = model.selection.first ?? 0
        model.edit { $0.setLyrics(lyrics, from: first) }
        lyrics = ""
    }

    private func setStartBeat() {
        if let beat = Double(startBeat), beat.isFinite {
            model.instrument.setStartBeat(beat)
            model.refresh()
        } else {
            startBeat = String(model.document.startBeat)
        }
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
            Text(tempo.position == 0 ? "曲の始め" : Self.place(tempo.position)).frame(width: 110, alignment: .leading)
            TextField("テンポ", text: Binding(get: { typed ?? Self.text(tempo.bpm) }, set: { typed = $0 }))
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .focused($isTyping)
                .onSubmit { set() }
                .onChange(of: isTyping) { if !$0 { set() } }
                .onDisappear { set() }
            if tempo.position > 0 {
                Button { model.edit { $0.removeTempo(at: tempo.position) } } label: { Image(systemName: "trash") }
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

    /// Bar and beat, from 1.
    private static func place(_ tick: Int) -> String {
        let bar = PianoRollLayout.quartersPerBar * TimeAxis.ticksPerQuarter
        return "\(tick / bar + 1) 小節 \(String(format: "%.4g", Double(tick % bar) / Double(TimeAxis.ticksPerQuarter) + 1)) 拍"
    }
}
#endif
