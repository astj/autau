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
    @State private var isShowingTempos = false
    @State private var size = CGSize.zero
    @State private var rollHeight: CGFloat = 0

    public init(model: EditorModel, actions: EditorActions = EditorActions()) {
        self.model = model
        self.actions = actions
    }

    public var body: some View {
        VStack(spacing: 0) {
            // The same views in either, so that what they have open stays when the keyboard makes it low.
            (isLow ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))) {
                // Scrolls where both share a row, which may be too short for them.
                ScrollView(.horizontal, showsIndicators: false) {
                    toolbar
                        .labelStyle(ToolbarLabelStyle(isIconOnly: isLow))
                        .padding(.horizontal, 12)
                        .frame(width: isLow ? nil : size.width)
                        .frame(maxHeight: .infinity)
                }
                .scrollDisabled(!isLow)
                .frame(height: isLow ? 40 : 50)
                Divider().frame(maxHeight: isLow ? 36 : nil)
                EditorTools(model: model, isNarrow: isLow || size.width < 900, isLow: isLow,
                            hasRoomForPhonemes: RollPanels.hasRoomForPhonemes(rollHeight, settings: model.settings),
                            hasRoomForExpressions: RollPanels.hasRoomForExpressions(rollHeight))
            }
            Divider()
            (hasPropertiesBelow ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))) {
                PianoRollView(model: model, layout: $layout)
                    .overlay {
                        if let unread = model.status.unread {
                            unreadSong(unread)
                        } else if model.document.score.notes.isEmpty, model.settings.tool != .draw {
                            emptySong
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rollHeight = $0 }
                // Not where the keyboard leaves no room for both, unless it is for a value here.
                if model.settings.isPropertiesShown, !hasPropertiesBelow || size.height >= 500 || model.isTyping {
                    Divider()
                    VoiceView(model: model)
                        .frame(maxWidth: hasPropertiesBelow ? .infinity : 300, maxHeight: hasPropertiesBelow ? size.height * 0.45 : .infinity)
                }
            }
            Divider()
            statusBar
                .padding(.horizontal, 12)
                .frame(height: isLow ? 20 : 26)
        }
        .background { EditorKeys(model: model, layout: $layout) }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { new in
            // Two octaves should fit.
            if size == .zero, new.height < 480 { layout.rowHeight = 20 }
            size = new
        }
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
        .sheet(isPresented: $model.isEditingLyrics) { LyricsView(model: model) }
        // Not on the strip of phonemes, which goes away for the keyboard.
        .modifier(AliasAlert(model: model))
        .fileImporter(isPresented: $isPicking, allowedContentTypes: pickedTypes) { result in
            guard case .success(let url) = result else { return }
            switch picker {
            case .voicebank: model.openVoicebank(url)
            case .song: model.openSong(url)
            }
        }
    }

    /// Beside the piano roll there would be too little left for it.
    private var hasPropertiesBelow: Bool { size.width < 760 }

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
        HStack(spacing: 8) {
            if model.player != nil {
                button("曲の始めへ", "backward.end.fill") { model.moveCursor(to: 0) }
                button("1 小節戻る", "backward.fill") { model.moveCursor(toNextBar: false) }
                button(model.status.isPlaying ? "停止" : "再生", model.status.isPlaying ? "stop.fill" : "play.fill") { model.togglePlaying() }
                    .disabled(model.document.score.notes.isEmpty)
                button("1 小節進む", "forward.fill") { model.moveCursor(toNextBar: true) }
                toggle("ループ再生", "repeat", "ルーラーを長押ししてからなぞると、繰り返す範囲を決められます。決めていないときは曲全体です。",
                       isOn: Binding(get: { model.isLooping }, set: { model.setLooping($0) }))
                toggle("メトロノーム", "metronome", "再生中に、4 分音符ごとに鳴らします。", isOn: $model.isMetronomeOn)
            }
            position
            songMenu
            Button { actions.showVoicebanks?() ?? pick(.voicebank) } label: {
                Label(model.status.voicebank, systemImage: "waveform").lineLimit(1)
            }
            .accessibilityLabel("音源を選ぶ: \(model.status.voicebank)")
            // Where all have no room, the names that the user gave go first.
            Group {
                phonemizerMenu
                if model.instrument.renderers.count > 1 || model.status.missingRenderer != nil { rendererMenu }
            }
            .labelStyle(ToolbarLabelStyle(isIconOnly: size.width < 900 || isLow))
            Spacer(minLength: 0)
            button("元に戻す", "arrow.uturn.backward") { model.undo() }.disabled(!model.status.canUndo)
            button("やり直す", "arrow.uturn.forward") { model.redo() }.disabled(!model.status.canRedo)
            #if os(macOS)
            // For a mouse, which cannot pinch.
            button("縮小", "minus.magnifyingglass") { layout.pointsPerQuarter /= 1.5 }
            button("拡大", "plus.magnifyingglass") { layout.pointsPerQuarter *= 1.5 }
            #endif
            if let export = actions.export {
                button("wav を書き出す", "square.and.arrow.up", action: export).disabled(model.document.score.notes.isEmpty)
            }
            button("設定", "gearshape") { isShowingSettings = true }
                .popover(isPresented: $isShowingSettings) { SettingsView(model: model) }
        }
        .buttonStyle(.bordered)
    }

    private var songMenu: some View {
        Menu {
            Section(songTitle) {
                if let showSongs = actions.showSongs { Button("曲の一覧…", action: showSongs) }
                Button("曲を開く…（UST / USTX / MIDI）") { pick(.song) }
                Button(model.file.map { "\($0.url.lastPathComponent) を読み込み直す" } ?? "ファイルから読み込み直す") { model.reloadFile() }
                    .disabled(model.file == nil)
            }
        } label: {
            Image(systemName: "doc")
        }
        .fixedSize()
        .accessibilityLabel("曲: \(songTitle)")
        .help("曲を開きます。今の曲は「\(songTitle)」です。")
    }

    private var position: some View {
        Button { isShowingTempos = true } label: {
            TimelineView(.animation(minimumInterval: 0.1, paused: !model.status.isPlaying && model.player != nil)) { _ in
                let seconds = model.playhead, tick = model.timeAxis.tick(atMilliseconds: seconds * 1000)
                let bpm = model.document.score.tempos.last { $0.position <= tick }?.bpm ?? model.document.score.tempos.first?.bpm ?? 120
                HStack(spacing: 8) {
                    Text(Self.time(seconds)).frame(minWidth: 50, alignment: .trailing)
                    // The names of the song and the voicebank need the room more. The ruler has the tempo too.
                    if size.width >= 900 { Text("♩=" + String(format: "%.2f", bpm)).foregroundColor(.secondary) }
                }
                .monospacedDigit()
                .fixedSize()
            }
        }
        .popover(isPresented: $isShowingTempos) { TempoList(model: model) }
        .accessibilityLabel("再生位置とテンポ")
        .help("テンポを変えます。")
    }

    private func toggle(_ title: String, _ image: String, _ explanation: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Image(systemName: image) }
            .toggleStyle(.button)
            .accessibilityLabel(title)
            .accessibilityHint(explanation)
            .help("\(title)。\(explanation)")
    }

    /// What makes aliases of lyrics.
    private var phonemizerMenu: some View {
        let isDefault = model.document.usesLyricsAsAliases, kind = model.status.choices.kind
        return Menu {
            SwiftUI.Picker("Phonemizer", selection: Binding(get: { isDefault }, set: { model.setUsesLyricsAsAliases($0) })) {
                Text(kind.isEmpty ? "自動" : "自動（この音源: \(kind)）").tag(false)
                Text("Default（歌詞をエイリアスとしてそのまま使う）").tag(true)
            }
            .pickerStyle(.inline)
            Text("自動は、音源の録音に合わせて、日本語の歌詞からエイリアスを選びます。")
        } label: {
            Label(isDefault ? "Default" : kind.isEmpty ? "自動" : "自動: \(kind)", systemImage: "character.book.closed.ja").lineLimit(1)
        }
        .accessibilityLabel("Phonemizer: \(isDefault ? "Default" : "自動 \(kind)")")
        .help("Phonemizer（歌詞から音素を作る方法）を選びます。")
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
            Label(model.status.renderer.rawValue, systemImage: "cpu").lineLimit(1).truncationMode(.head)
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

    private func button(_ title: String, _ image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: image) }
            .accessibilityLabel(title)
            .help(title)
    }

    private var songTitle: String {
        model.document.score.name.isEmpty ? "無題" : model.document.score.name
    }

    private var emptySong: some View {
        VStack(spacing: 10) {
            Text("音符がありません").font(.headline)
            Button("ペンツールで書く") { model.settings.tool = .draw }
            Button("曲を開く（UST / USTX / MIDI）") { pick(.song) }
            if model.status.isVoicebankMissing, let showVoicebanks = actions.showVoicebanks {
                Button("音源をインストール", action: showVoicebanks)
            }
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

    private var isSlow: Bool { model.status.renderer == .classic && model.status.resampler == .hifisampler }

    private var statusBar: some View {
        HStack(spacing: 14) {
            if model.player == nil {
                Text(model.status.isPlaying ? "再生中" : "停止中")
                if model.status.isPositionMissing {
                    Text("DAW から再生位置が届かないため、鳴らせません。").foregroundColor(.orange)
                }
            }
            if model.status.unread != nil {
                Text("保存されていた曲を開けません").foregroundColor(.orange)
            } else if model.status.isVoicebankMissing {
                Text("音源を選ぶと鳴らせます")
            } else if model.status.finishedCount < model.status.phraseCount {
                ProgressView(value: Double(model.status.finishedCount), total: Double(model.status.phraseCount)).frame(width: 80)
                Text("レンダリング中 \(model.status.finishedCount) / \(model.status.phraseCount) フレーズ" + (isSlow ? "（hifisampler の初回は時間がかかります）" : "")).monospacedDigit()
            } else if model.player == nil, !model.status.isPlaying, !model.status.isPositionMissing, model.status.phraseCount > 0 {
                Text("DAW を再生すると歌います（鍵盤や MIDI では鳴りません）")
            }
            #if os(macOS)
            // Elsewhere it is in the bar next to the note.
            if let problem = model.problem { Text(problem).foregroundColor(.orange) }
            #endif
            if let missing = model.status.missingRenderer {
                Text("\(missing) はここでは使えないため、\(model.status.renderer.rawValue) で鳴らします。").foregroundColor(.orange)
            }
            if let missing = model.status.missingResampler {
                Text("Resampler の \(missing) はここでは使えないため、\(model.status.resampler.rawValue) で鳴らします。").foregroundColor(.orange)
            }
            if let missing = model.status.missingWavtool {
                Text("Wavtool の \(missing) はここでは使えないため、\(model.status.wavtool.rawValue) で鳴らします。").foregroundColor(.orange)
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

private struct AliasAlert: ViewModifier {
    @ObservedObject var model: EditorModel
    @State private var alias = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: model.aliasPlace) { alias = $0?.alias ?? alias }
            .alert("エイリアスの手動指定", isPresented: Binding(get: { model.aliasPlace != nil }, set: { if !$0 { model.endAlias(nil) } })) {
                TextField("エイリアス", text: $alias)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                Button("決定") { model.endAlias(alias) }
                Button("キャンセル", role: .cancel) { model.endAlias(nil) }
            } message: {
                Text("音源の oto.ini にある名前で決めます。空にすると、歌詞から決まるエイリアスに戻ります。")
            }
    }
}

/// The lyrics of several notes at once.
private struct LyricsView: View {
    @ObservedObject var model: EditorModel
    @State private var text = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        let notes = model.notesForLyrics, syllables = model.syllables(from: text), count = syllables.count
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button("キャンセル") { model.isEditingLyrics = false }
                Spacer()
                Text("歌詞を編集").font(.headline)
                Spacer()
                Button("決定") {
                    model.isEditingLyrics = false
                    model.setLyrics(text)
                }
                .disabled(count == 0)
            }
            Text(model.selection.isEmpty ? "曲全体の \(notes.count) 音" : "選択中の \(notes.count) 音").foregroundColor(.secondary)
            Text("今の歌詞: " + notes.prefix(200).map { model.document.score.notes[$0].lyric }.joined(separator: " "))
                .font(.callout).lineLimit(3)
            TextField("前から順に入れる歌詞（例: かえるのうたが）", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...8)
                .focused($isTyping)
            if syllables != Score.syllables(of: text) {
                Text("ローマ字をかなにします: " + syllables.prefix(200).joined(separator: " ")).font(.callout).lineLimit(2)
            }
            Text(count > notes.count ? "\(count) 文字のうち、先の \(notes.count) 文字を入れます。" : "\(count) 文字。残りの \(notes.count - count) 音はそのままです。")
                .font(.caption).foregroundColor(.secondary)
            Spacer(minLength: 0)
        }
        .padding()
        .frame(minWidth: 420, minHeight: 260)
        .onAppear { isTyping = true }
    }
}

/// What belongs to the editor and not to the song.
private struct SettingsView: View {
    @ObservedObject var model: EditorModel
    @State private var startBeat = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("ガイド音", isOn: $model.isGuideOn)
            Text("音符を書いたり動かしたりしたときに、その高さの音を鳴らします。鍵盤は、オフのときも鳴ります。").font(.caption).foregroundColor(.secondary)
            Toggle("ピッチ曲線を表示", isOn: $model.settings.isPitchShown)
            Toggle("ビブラートのつまみを表示", isOn: $model.settings.isVibratoShown)
            Toggle("ローマ字の歌詞をかなに変換", isOn: $model.isRomajiConverted)
            Text("日本語入力を使えないときに、「ka」と打って「か」を入れられます。").font(.caption).foregroundColor(.secondary)
            if model.player == nil {
                Divider()
                HStack {
                    Text("曲の開始位置")
                    TextField("拍", text: $startBeat)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                        .focused($isTyping)
                        .onSubmit { setStartBeat() }
                        .onChange(of: isTyping) { model.isTyping = $0 }
                    Text("拍（4 分音符）")
                }
            }
        }
        .padding()
        .frame(width: 340)
        .onAppear { startBeat = String(model.document.startBeat) }
        .onDisappear { model.isTyping = false }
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
#endif
