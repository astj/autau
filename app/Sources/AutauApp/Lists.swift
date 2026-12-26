import AutauCore
import AutauEditor
import Networks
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
                    Button { workspace.closeSheet { workspace.add(Score(name: "新しい曲")) } } label: { Label("新しい曲", systemImage: "plus") }
                    Button { isPicking = true } label: { Label("曲を開く（UST / USTX / MIDI）", systemImage: "square.and.arrow.down") }
                }
                Section("曲") {
                    ForEach(workspace.songs) { song in row(song) }
                }
            }
            .navigationTitle("曲")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { workspace.sheet = nil } } }
            .fileImporter(isPresented: $isPicking, allowedContentTypes: EditorModel.songTypes) { result in
                if case .success(let url) = result { workspace.closeSheet { workspace.model.openSong(url) } }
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
            Button { workspace.closeSheet { workspace.open(song.url) } } label: {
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
}

struct VoicebankList: View {
    @ObservedObject var workspace: Workspace
    @State private var isPicking = false
    @State private var deleted: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { isPicking = true } label: { Label("音源をインストール", systemImage: "square.and.arrow.down") }
                    Button { workspace.installTestVoicebank() } label: { Label("テスト音源を作る", systemImage: "waveform.badge.plus") }
                } footer: {
                    Text("UTAU の音源（OpenUtau のシンガー）の、zip ファイルか、oto.ini のあるフォルダを選びます。"
                        + (BundledNetworks.all.separator == nil ? "" : "音源の「…」から、WORLDLINE-R1.1 で使う音をまとめて準備できます。" + (BundledNetworks.all.hifisampler == nil ? "" : "hifisampler で tension などを変えた音にも使われます。")))
                }
                .disabled(workspace.activity != nil)
                if let activity = workspace.activity {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(activity).monospacedDigit()
                        if workspace.preparation != nil {
                            Spacer()
                            Button("中止") { workspace.cancelPreparation() }
                        }
                    }
                }
                Section("音源") {
                    ForEach(workspace.voicebanks) { voicebank in
                        HStack {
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
                            Menu {
                                preparation(of: voicebank)
                                Button("削除", role: .destructive) { deleted = voicebank.url }
                            } label: {
                                Image(systemName: "ellipsis.circle").padding(6)
                            }
                            .accessibilityLabel("\(voicebank.name) の操作")
                        }
                        .buttonStyle(.borderless)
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
                Text("「\(url.lastPathComponent)」を使う曲は、音源を選び直すまで鳴りません。DAW のプロジェクトの中で使っている曲も同じです。")
            }
        }
    }

    @ViewBuilder private func preparation(of voicebank: SongLibrary.Item) -> some View {
        if BundledNetworks.all.separator != nil {
            Button { workspace.prepare(voicebank.url) } label: { Label("WORLDLINE-R1.1 の準備", systemImage: "hourglass") }
                .disabled(workspace.activity != nil)
        }
    }

    private func isSelected(_ voicebank: SongLibrary.Item) -> Bool {
        workspace.model.document.voicebankPath.map { URL(fileURLWithPath: $0).lastPathComponent } == voicebank.url.lastPathComponent
    }
}
