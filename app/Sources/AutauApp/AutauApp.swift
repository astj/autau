import AutauEditor
import SwiftUI
import UniformTypeIdentifiers
#if PROBE
import COnnxProbe
#endif

@main
struct AutauApp: App {
    @StateObject private var workspace = Workspace()
    @Environment(\.scenePhase) private var phase

    #if PROBE
    init() {
        guard CommandLine.arguments.contains("-probe") else { return }
        // On the kind of thread that renders phrases, once the app is up.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 10) {
            exit(onnx_probe(Bundle.main.path(forResource: "model", ofType: "onnx") ?? ""))
        }
    }
    #endif

    var body: some Scene {
        WindowGroup {
            ContentView(workspace: workspace)
                .onChange(of: phase) { if $0 != .active { workspace.save() } }
                .onOpenURL { url in
                    if url.pathExtension.lowercased() == "zip" {
                        workspace.importVoicebank(url)
                    } else {
                        workspace.closeSheet { workspace.model.openSong(url) }
                    }
                }
        }
    }
}

struct WaveDocument: FileDocument {
    static let readableContentTypes = [UTType.wav]
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private struct ContentView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        EditorView(model: workspace.model, actions: EditorActions(
            showVoicebanks: workspace.library.map { _ in { show(.voicebanks) } },
            showSongs: workspace.library.map { _ in { show(.songs) } },
            export: { workspace.exportWave() }
        ))
        .overlay {
            if let activity = workspace.activity {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(activity)
                }
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .sheet(item: $workspace.sheet) { sheet in
            switch sheet {
            case .songs: SongList(workspace: workspace)
            case .voicebanks: VoicebankList(workspace: workspace)
            }
        }
        .fileExporter(isPresented: Binding(get: { workspace.export != nil }, set: { if !$0 { workspace.export = nil } }),
                      document: workspace.export, contentType: .wav, defaultFilename: workspace.model.document.score.name) { result in
            switch result {
            case .success(let url):
                let note = workspace.exportReduction > 0 ? String(format: "音が割れないよう、全体の音量を %.1f dB 下げてあります。", workspace.exportReduction) : ""
                workspace.model.message = "\(url.lastPathComponent) に書き出しました。\(note)"
            case .failure(let error): workspace.error = error.localizedDescription
            }
        }
        .alert("エラー", isPresented: Binding(get: { workspace.error != nil && workspace.sheet == nil }, set: { if !$0 { workspace.error = nil } })) {
        } message: {
            Text(workspace.error ?? "")
        }
    }

    private func show(_ sheet: Workspace.Sheet) {
        workspace.save()
        workspace.refresh()
        workspace.sheet = sheet
    }
}
