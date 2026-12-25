#if canImport(SwiftUI)
import AutauCore
import SwiftUI
import UniformTypeIdentifiers

/// The window: a piano roll with what belongs to it. The same in a host and in an app of its own.
public struct EditorView: View {
    private enum Picker { case voicebank, song }

    @ObservedObject private var model: EditorModel
    @State private var layout = PianoRollLayout()
    @State private var isPicking = false
    @State private var picker = Picker.song
    @State private var isShowingSettings = false

    public init(model: EditorModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            toolbar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            Divider()
            EditorTools(model: model, isTyping: isShowingSettings)
            Divider()
            PianoRollView(model: model, layout: $layout)
                .overlay { if model.document.score.notes.isEmpty, model.settings.tool != .draw { emptySong } }
            Divider()
            statusBar
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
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
        .fileImporter(isPresented: $isPicking, allowedContentTypes: pickedTypes) { result in
            guard case .success(let url) = result else { return }
            switch picker {
            case .voicebank: model.openVoicebank(url)
            case .song: model.openSong(url)
            }
        }
    }

    private var pickedTypes: [UTType] {
        switch picker {
        case .voicebank: [.folder]
        case .song: SongFile.extensions.compactMap { UTType(filenameExtension: $0) }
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
                .keyboardShortcut(isShowingSettings || model.lyricIndex != nil ? nil : KeyboardShortcut(.space, modifiers: []))
                .disabled(model.document.score.notes.isEmpty)
                .accessibilityLabel(model.status.isPlaying ? "停止" : "再生")
            }
            Button { pick(.voicebank) } label: {
                Label(model.status.voicebank, systemImage: "waveform").lineLimit(1)
            }
            .accessibilityLabel("音源を選ぶ: \(model.status.voicebank)")
            Button { pick(.song) } label: {
                Label(model.document.score.notes.isEmpty ? "曲を開く" : model.document.score.name, systemImage: "music.note").lineLimit(1)
            }
            .accessibilityLabel("UST か MIDI を開く")
            Spacer(minLength: 0)
            button("元に戻す", "arrow.uturn.backward") { model.undo() }.keyboardShortcut("z").disabled(!model.status.canUndo)
            button("やり直す", "arrow.uturn.forward") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.status.canRedo)
            button("縮小", "minus.magnifyingglass") { layout.pointsPerQuarter /= 1.5 }
            button("拡大", "plus.magnifyingglass") { layout.pointsPerQuarter *= 1.5 }
            button("設定", "slider.horizontal.3") { isShowingSettings = true }
                .popover(isPresented: $isShowingSettings) { SettingsView(model: model) }
        }
        .buttonStyle(.bordered)
    }

    private func button(_ title: String, _ image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: image) }
            .accessibilityLabel(title)
            .help(title)
    }

    private var emptySong: some View {
        VStack(spacing: 10) {
            Text("曲がありません").font(.headline)
            Button("鉛筆で書く") { model.settings.tool = .draw }
            Button("UST / MIDI を開く…") { pick(.song) }
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var statusBar: some View {
        HStack(spacing: 14) {
            if model.player == nil {
                Text(model.status.isPlaying ? "再生中" : "停止中")
            }
            TimelineView(.animation(minimumInterval: 0.1, paused: !model.status.isPlaying && model.player != nil)) { _ in
                Text(Self.time(model.playhead)).monospacedDigit()
            }
            if model.status.isVoicebankMissing {
                Text("音源を選ぶと鳴らせます")
            } else if model.status.finishedCount < model.status.phraseCount {
                ProgressView(value: Double(model.status.finishedCount), total: Double(model.status.phraseCount)).frame(width: 80)
                Text("合成中 \(model.status.finishedCount) / \(model.status.phraseCount) フレーズ").monospacedDigit()
            } else {
                Text("合成済み \(model.status.phraseCount) フレーズ").monospacedDigit()
            }
            if !model.status.problems.isEmpty {
                Label("歌えない音 \(model.status.problems.count)", systemImage: "exclamationmark.triangle").foregroundColor(.orange)
            }
            if model.status.isTempoWrong {
                Text("Logic と曲のテンポが違うため、位置がずれます。").foregroundColor(.orange)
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

/// What is not needed all the time.
private struct SettingsView: View {
    @ObservedObject var model: EditorModel
    @State private var lyrics = ""
    @State private var startBeat = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("歌詞をまとめて入れる").font(.headline)
            HStack {
                TextField("先頭の音符から順に（例: かえるのうたが）", text: $lyrics)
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
        model.edit { $0.setLyrics(lyrics) }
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
