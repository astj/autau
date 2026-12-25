import AutauCore
import AutauEditor
import AutauTestKit
import Combine
import Foundation

/// The song that is open and where it is kept. Changes are saved as they are made.
@MainActor
final class Workspace: ObservableObject {
    enum Sheet: Identifiable {
        case songs, voicebanks
        var id: Self { self }
    }

    let model: EditorModel
    let library: SongLibrary?
    @Published var sheet: Sheet?
    @Published private(set) var songs: [SongLibrary.Item] = []
    @Published private(set) var voicebanks: [SongLibrary.Item] = []
    /// What takes a while, for showing.
    @Published private(set) var activity: String?
    @Published var error: String?
    @Published var export: WaveDocument?
    /// The file of the song; nil for a sample, which is not kept.
    @Published private(set) var current: URL?

    private let instrument = Instrument()
    private var saved: Instrument.Document?
    private var saving: AnyCancellable?
    private static let currentKey = "currentSong"

    /// With `-song <name>` the app opens one of `SampleSongs` and keeps nothing.
    init() {
        model = EditorModel(instrument: instrument, player: Player(instrument: instrument))
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        library = try? SongLibrary(folder: documents)
        if let name = UserDefaults.standard.string(forKey: "song"), openSample(name) { return }
        refresh()
        openLast()
        model.openScore = { [weak self] score in self?.add(score) }
        saving = model.$document.debounce(for: .seconds(1), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.save() }
    }

    func refresh() {
        songs = library?.listSongs() ?? []
        voicebanks = library?.listVoicebanks() ?? []
    }

    // MARK: Songs

    private func openLast() {
        let last = UserDefaults.standard.string(forKey: Self.currentKey)
        if let song = songs.first(where: { $0.url.lastPathComponent == last }) ?? songs.first {
            open(song.url)
        }
        if current == nil {
            add(Score(name: "新しい曲"))
        }
        if voicebanks.isEmpty {
            installTestVoicebank()
        }
    }

    func open(_ url: URL) {
        guard let library else { return }
        save()
        attempt("\(url.deletingPathExtension().lastPathComponent) を開けません") {
            let document = try library.open(url)
            setCurrent(url)
            saved = document
            model.open(document)
        }
    }

    /// Makes a song that is sung like the one before.
    func add(_ score: Score) {
        guard let library else { return }
        save()
        var document = instrument.document
        document.score = score
        document.startBeat = 0
        attempt("曲を作れません") { open(try library.add(document)) }
        refresh()
    }

    func rename(_ url: URL, to name: String) {
        guard let library else { return }
        save()
        attempt("名前を変えられません") {
            let new = try library.rename(url, to: name)
            if url.lastPathComponent == current?.lastPathComponent {
                setCurrent(new)
                instrument.rename(new.deletingPathExtension().lastPathComponent)
                model.refresh()
            }
        }
        refresh()
    }

    func duplicate(_ url: URL) {
        guard let library else { return }
        save()
        attempt("複製できません") { _ = try library.duplicate(url) }
        refresh()
    }

    func deleteSong(_ url: URL) {
        let isCurrent = url.lastPathComponent == current?.lastPathComponent
        attempt("削除できません") {
            try FileManager.default.removeItem(at: url)
            if isCurrent { current = nil }
        }
        refresh()
        if isCurrent, current == nil {
            if let next = songs.first { open(next.url) } else { add(Score(name: "新しい曲")) }
        }
    }

    private func setCurrent(_ url: URL) {
        current = url
        UserDefaults.standard.set(url.lastPathComponent, forKey: Self.currentKey)
    }

    func save() {
        let document = instrument.document
        guard let library, let current, document != saved else { return }
        attempt("保存できません") {
            try library.save(document, to: current)
            saved = document
        }
    }

    // MARK: Voicebanks

    func select(_ voicebank: URL) {
        model.openVoicebank(voicebank, isPicked: false)
    }

    /// A folder or a zip file, from anywhere.
    func importVoicebank(_ url: URL) {
        install("\(url.lastPathComponent) を取り込んでいます…") { library in
            let isPicked = url.startAccessingSecurityScopedResource()
            defer { if isPicked { url.stopAccessingSecurityScopedResource() } }
            return try VoicebankInstaller.install(url, into: library)
        }
    }

    /// A made-up voice, to try things with.
    func installTestVoicebank() {
        install("テスト音源を作っています…") { library in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("合成テスト音源")
            defer { try? FileManager.default.removeItem(at: folder) }
            try SyntheticVoicebank.write(to: folder)
            return try VoicebankInstaller.install(folder, into: library)
        }
    }

    private func install(_ activity: String, _ work: @escaping @Sendable (URL) throws -> URL) {
        guard let folder = library?.voicebanks, self.activity == nil else { return }
        self.activity = activity
        Task {
            let result = await Task.detached { Result { try work(folder) } }.value
            self.activity = nil
            refresh()
            switch result {
            case .success(let voicebank): select(voicebank)
            case .failure(let error): self.error = "音源を取り込めません: \(Self.describe(error))"
            }
        }
    }

    func deleteVoicebank(_ url: URL) {
        attempt("削除できません") { try FileManager.default.removeItem(at: url) }
        if instrument.document.voicebankPath.map({ URL(fileURLWithPath: $0).lastPathComponent }) == url.lastPathComponent {
            // Says that it is gone.
            select(url)
        }
        refresh()
    }

    // MARK: Export

    func exportWave() {
        guard activity == nil else { return }
        activity = "書き出す音を作っています…"
        Task {
            let session = instrument.session
            let instrument = instrument
            let (data, failures) = await Task.detached {
                instrument.waitUntilFinished()
                return (session.mixdown().data(), session.status.errors.count)
            }.value
            activity = nil
            if failures > 0 {
                error = "\(failures) フレーズを合成できなかったため、書き出していません。"
            } else {
                export = WaveDocument(data: data)
            }
        }
    }

    // MARK: Failures

    private func attempt(_ what: String, _ body: () throws -> Void) {
        do {
            try body()
        } catch {
            self.error = "\(what): \(Self.describe(error))"
        }
    }

    private static func describe(_ error: any Error) -> String {
        switch error {
        case VoicebankInstaller.Failure.noVoicebank: "音源（oto.ini と wav）が見つかりません。"
        case ZipError.notZip: "zip ファイルではありません。"
        case ZipError.encrypted: "パスワード付きの zip は読めません。"
        case ZipError.tooLarge: "zip が大きすぎます。"
        case ZipError.damaged(let name): "zip が壊れています。\(name)"
        case ZipError.unsupported(let name): "対応していない圧縮方式です。\(name)"
        case Instrument.RestoreError.tooNew: "新しい版の autau で保存された曲です。"
        case is DecodingError: "ファイルの中身を読めません。"
        default: error.localizedDescription
        }
    }

    // MARK: Samples

    private func openSample(_ name: String) -> Bool {
        guard let song = (SampleSongs.all + SampleSongs.random).first(where: { $0.name == name }) else { return false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("autau-sample")
        do {
            let voicebank = folder.appendingPathComponent(song.voicebank.rawValue)
            let file = folder.appendingPathComponent(song.name + ".ust")
            try song.voicebank.write(to: voicebank)
            try song.data.write(to: file)
            var document = Instrument.Document()
            document.voicebankPath = voicebank.path
            document.usesLyricsAsAliases = !song.isJapanese
            document.score = try SongFile.load(contentsOf: file)[0]
            model.open(document)
        } catch {
            self.error = "\(error)"
        }
        return true
    }
}
