import AutauCore
import AutauEditor
import SwiftUI
import UniformTypeIdentifiers

struct SongList: View {
    @ObservedObject var workspace: Workspace
    @State private var isPicking = false
    @State private var renamed: URL?
    @State private var name = ""
    @State private var deleted: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { close { workspace.add(Score(name: "新しい曲")) } } label: { Label("新しい曲", systemImage: "plus") }
                    Button { isPicking = true } label: { Label("UST / MIDI を読み込む", systemImage: "square.and.arrow.down") }
                }
                Section("曲") {
                    ForEach(workspace.songs) { song in row(song) }
                }
            }
            .navigationTitle("曲")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { workspace.sheet = nil } } }
            .fileImporter(isPresented: $isPicking, allowedContentTypes: SongFile.extensions.compactMap { UTType(filenameExtension: $0) }) { result in
                if case .success(let url) = result { close { workspace.model.openSong(url) } }
            }
            .alert("曲の名前", isPresented: Binding(get: { renamed != nil }, set: { if !$0 { renamed = nil } }), presenting: renamed) { url in
                TextField("名前", text: $name)
                Button("変える") { workspace.rename(url, to: name) }
                Button("キャンセル", role: .cancel) {}
            }
            .alert("この曲を削除しますか？", isPresented: Binding(get: { deleted != nil }, set: { if !$0 { deleted = nil } }), presenting: deleted) { url in
                Button("削除", role: .destructive) { workspace.deleteSong(url) }
                Button("キャンセル", role: .cancel) {}
            } message: { url in
                Text("「\(url.deletingPathExtension().lastPathComponent)」は元に戻せません。")
            }
        }
    }

    private func row(_ song: SongLibrary.Item) -> some View {
        HStack {
            Button { close { workspace.open(song.url) } } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(song.name).foregroundColor(.primary)
                        Text(song.modified, format: .dateTime).font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    if song.url.lastPathComponent == workspace.current?.lastPathComponent { Image(systemName: "checkmark") }
                }
                .contentShape(Rectangle())
            }
            Menu {
                Button("名前を変える") {
                    name = song.name
                    renamed = song.url
                }
                Button("複製") { workspace.duplicate(song.url) }
                Button("削除", role: .destructive) { deleted = song.url }
            } label: {
                Image(systemName: "ellipsis.circle").padding(6)
            }
            .accessibilityLabel("\(song.name) の操作")
        }
        .buttonStyle(.borderless)
    }

    /// What comes next may show something of its own, which waits for this sheet to be gone.
    private func close(_ body: @escaping () -> Void) {
        workspace.sheet = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { body() }
    }
}

struct VoicebankList: View {
    @ObservedObject var workspace: Workspace
    @State private var isPicking = false
    @State private var deleted: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { isPicking = true } label: { Label("音源を取り込む", systemImage: "square.and.arrow.down") }
                    Button { workspace.installTestVoicebank() } label: { Label("テスト音源を作る", systemImage: "waveform.badge.plus") }
                } footer: {
                    Text("zip ファイルか、oto.ini のあるフォルダを選びます。")
                }
                .disabled(workspace.activity != nil)
                if let activity = workspace.activity {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(activity)
                    }
                }
                Section("音源") {
                    ForEach(workspace.voicebanks) { voicebank in
                        Button {
                            workspace.select(voicebank.url)
                            workspace.sheet = nil
                        } label: {
                            HStack {
                                Text(voicebank.name).foregroundColor(.primary)
                                Spacer()
                                if isSelected(voicebank) { Image(systemName: "checkmark") }
                            }
                            .contentShape(Rectangle())
                        }
                        .swipeActions { Button("削除") { deleted = voicebank.url }.tint(.red) }
                    }
                }
            }
            .navigationTitle("音源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { workspace.sheet = nil } } }
            .fileImporter(isPresented: $isPicking, allowedContentTypes: [.zip, .folder]) { result in
                if case .success(let url) = result { workspace.importVoicebank(url) }
            }
            .alert("エラー", isPresented: Binding(get: { workspace.error != nil }, set: { if !$0 { workspace.error = nil } })) {
            } message: {
                Text(workspace.error ?? "")
            }
            .alert("この音源を削除しますか？", isPresented: Binding(get: { deleted != nil }, set: { if !$0 { deleted = nil } }), presenting: deleted) { url in
                Button("削除", role: .destructive) { workspace.deleteVoicebank(url) }
                Button("キャンセル", role: .cancel) {}
            } message: { url in
                Text("「\(url.lastPathComponent)」を使う曲は、音源を選び直すまで鳴りません。")
            }
        }
    }

    private func isSelected(_ voicebank: SongLibrary.Item) -> Bool {
        workspace.model.document.voicebankPath.map { URL(fileURLWithPath: $0).lastPathComponent } == voicebank.url.lastPathComponent
    }
}
