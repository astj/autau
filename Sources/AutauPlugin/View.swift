#if os(macOS)
import AppKit
import AudioToolbox
import AutauCore
import CAppleAudio
import CAudioUnit
import CRenderKernel
import SwiftUI
import UniformTypeIdentifiers

/// What the host asks for the view.
@objc(AutauViewFactory)
final class ViewFactory: NSObject, AUCocoaUIBase {
    static let className = "AutauViewFactory"

    func interfaceVersion() -> UInt32 { 0 }

    func uiView(forAudioUnit unit: AudioUnit, with size: NSSize) -> NSView? {
        var core: UnsafeMutableRawPointer?
        var size = UInt32(MemoryLayout<UnsafeMutableRawPointer?>.size)
        let error = AudioUnitGetProperty(unit, AudioUnitPropertyID(kAutauProperty_Core), kAudioUnitScope_Global, 0, &core, &size)
        guard error == noErr, let core else { return nil }
        let instrument = Unmanaged<Instrument>.fromOpaque(core).takeUnretainedValue()
        // Hosts call this on the main thread.
        return MainActor.assumeIsolated {
            let view = NSHostingView(rootView: InstrumentView(instrument: instrument))
            view.frame = NSRect(x: 0, y: 0, width: 560, height: 360)
            return view
        }
    }
}

/// The first window: picks what to play and shows how it goes. The editor will take its place.
struct InstrumentView: View {
    let instrument: Instrument
    @State private var startBeat = ""
    @State private var lyrics = ""
    @State private var message = ""

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            content(instrument.document, session: instrument.session.status, kernel: instrument.session.kernel.status)
        }
        .padding()
        .frame(minWidth: 560, minHeight: 360, alignment: .topLeading)
        .onAppear { startBeat = String(instrument.document.startBeat) }
    }

    private func content(_ document: Instrument.Document, session: RenderSession.Status, kernel: ark_status) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("音源")
                Text(voicebankName(document)).lineLimit(2)
                Button("選ぶ…") { chooseVoicebank() }
            }
            GridRow {
                Text("曲")
                Text(document.score.notes.isEmpty ? "なし" : "\(document.score.name)（\(document.score.notes.count) 音）").lineLimit(2)
                Button("UST / MIDI を開く…") { chooseSong() }
            }
            GridRow {
                Text("歌詞を入れる")
                TextField("先頭の音符から順に（例: かえるのうたが）", text: $lyrics)
                    .onSubmit { setLyrics() }
                Button("入れる") { setLyrics() }
            }
            GridRow {
                Text("編集")
                HStack {
                    Button("元に戻す") { instrument.undo() }.disabled(!instrument.canUndo)
                    Button("やり直す") { instrument.redo() }.disabled(!instrument.canRedo)
                }
                .gridCellColumns(2)
            }
            GridRow {
                Text("曲の開始位置")
                TextField("拍", text: $startBeat)
                    .frame(width: 80)
                    .onSubmit { setStartBeat() }
                Text("拍（4 分音符）")
            }
            GridRow {
                Text("歌詞")
                Toggle("エイリアスとしてそのまま使う", isOn: Binding(
                    get: { document.usesLyricsAsAliases },
                    set: { instrument.setUsesLyricsAsAliases($0) }
                ))
                .gridCellColumns(2)
            }
            GridRow {
                Text("合成")
                Text(progress(session)).gridCellColumns(2)
            }
            GridRow {
                Text("再生")
                Text(kernel.is_playing ? String(format: "%.1f 秒", kernel.seconds) : "停止中").gridCellColumns(2)
            }
            if kernel.is_tempo_wrong {
                Text("Logic と曲のテンポが違うため、位置がずれます。").foregroundColor(.orange)
            }
            if !message.isEmpty {
                Text(message).foregroundColor(.red)
            }
        }
    }

    private func voicebankName(_ document: Instrument.Document) -> String {
        switch instrument.voicebank {
        case .none: "なし"
        case .loading: "読み込み中…"
        case .loaded(let voicebank): voicebank.name
        case .failed(let error): "\(document.voicebankPath ?? "") を読めません: \(error)"
        }
    }

    private func progress(_ status: RenderSession.Status) -> String {
        var parts = ["\(status.finishedCount) / \(status.phraseCount) フレーズ"]
        if !status.problems.isEmpty { parts.append("歌えない音 \(status.problems.count)") }
        if let error = status.errors.first { parts.append("失敗 \(status.errors.count)（\(error)）") }
        return parts.joined(separator: "、")
    }

    private func chooseVoicebank() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "oto.ini のある音源フォルダを選んでください。"
        panel.begin { response in
            if response == .OK, let url = panel.url { instrument.setVoicebank(path: url.path) }
        }
    }

    private func chooseSong() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = SongFile.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let parts = try SongFile.load(contentsOf: url)
                instrument.setScore(parts[0])
                message = parts.count == 1 ? "" : "\(parts.count) パートのうち、最初の「\(parts[0].name)」を読み込みました。"
            } catch {
                message = "\(url.lastPathComponent) を読めません: \(error)"
            }
        }
    }

    private func setLyrics() {
        instrument.editScore { $0.setLyrics(lyrics) }
    }

    private func setStartBeat() {
        if let beat = Double(startBeat), beat.isFinite {
            instrument.setStartBeat(beat)
        } else {
            startBeat = String(instrument.document.startBeat)
        }
    }
}
#endif
