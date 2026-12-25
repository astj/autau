#if canImport(CoreAudioKit)
import AutauEditor
import SwiftUI
import UniformTypeIdentifiers

/// The editor in a host, with what the app has to choose from.
struct UnitView: View {
    private enum Sheet: Identifiable {
        case songs, voicebanks
        var id: Self { self }
    }

    @ObservedObject var model: EditorModel
    var library: SongLibrary?
    @State private var sheet: Sheet?
    @State private var isPicking = false

    var body: some View {
        EditorView(model: model, actions: EditorActions(
            showVoicebanks: library.map { _ in { sheet = .voicebanks } },
            showSongs: library.map { _ in { sheet = .songs } }
        ))
        .sheet(item: $sheet) { sheet in
            NavigationStack { list(sheet) }.frame(minWidth: 380, minHeight: 320)
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: EditorModel.songTypes) { result in
            if case .success(let url) = result { model.openSong(url) }
        }
    }

    @ViewBuilder
    private func list(_ sheet: Sheet) -> some View {
        List {
            switch sheet {
            case .songs:
                Section {
                    Button {
                        self.sheet = nil
                        // One thing is shown at a time.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { isPicking = true }
                    } label: { Label("UST / USTX / MIDI を読み込む", systemImage: "square.and.arrow.down") }
                }
                items("autau アプリの曲", library?.listSongs() ?? [], empty: "まだありません。autau アプリを一度開くと、そこで作った曲がここに出ます。", open: open)
            case .voicebanks:
                items("autau アプリの音源", library?.listVoicebanks() ?? [], empty: "まだありません。autau アプリを開いて音源を取り込むと、ここに出ます。") {
                    model.openVoicebank($0, isPicked: false)
                }
            }
        }
        .navigationTitle(sheet == .songs ? "曲" : "音源")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { self.sheet = nil } } }
    }

    /// With its voicebank, but where the host has the start of a song.
    private func open(_ url: URL) {
        do {
            guard var document = try library?.open(url) else { return }
            document.startBeat = model.document.startBeat
            model.open(document)
            model.message = ""
        } catch {
            model.message = "\(url.deletingPathExtension().lastPathComponent) を開けません: \(error)"
        }
    }

    private func items(_ title: String, _ items: [SongLibrary.Item], empty: String, open: @escaping (URL) -> Void) -> some View {
        Section {
            if items.isEmpty { Text(empty).foregroundColor(.secondary) }
            ForEach(items) { item in
                Button(item.name) {
                    sheet = nil
                    open(item.url)
                }
            }
        } header: {
            // Not in capitals, which would make another name of it.
            Text(title).textCase(nil)
        }
    }
}
#endif
