import AutauCore
import AutauEditor
import AutauTestKit
import Combine
import Foundation
import Networks
import UIKit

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
    /// What can be stopped of it.
    @Published private(set) var preparation: Task<Void, Never>? {
        // It takes minutes, and stops when the screen goes dark.
        didSet { UIApplication.shared.isIdleTimerDisabled = preparation != nil }
    }
    @Published var error: String?
    @Published var export: WaveDocument?
    /// By how many decibels the exported song was turned down.
    private(set) var exportReduction = 0.0
    /// The file of the song; nil for a sample, which is not kept.
    @Published private(set) var current: URL?

    private let instrument = Instrument(networks: BundledNetworks.all)
    /// For the Audio Unit.
    private let shared = SharedLibrary()
    private var saved: Instrument.Document?
    private var saving: AnyCancellable?
    /// Goes up with each song that is opened.
    private var songNumber = 0
    private var installs: [Install] = []
    private static let currentKey = "currentSong"

    /// With `-song <name>` the app opens one of `SampleSongs` and keeps nothing.
    init() {
        model = EditorModel(instrument: instrument, player: Player(instrument: instrument))
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        library = try? SongLibrary(folder: documents)
        if let name = UserDefaults.standard.string(forKey: "song"), openSample(name) { return }
        refresh()
        openLast()
        model.openScore = { [weak self] score, singing in self?.add(score, singing: singing) }
        saving = model.$document.debounce(for: .seconds(1), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.save() }
    }

    func refresh() {
        songs = library?.listSongs() ?? []
        voicebanks = library?.listVoicebanks() ?? []
        share()
    }

    private func share(voicebanks: Bool = true) {
        guard let library, let shared else { return }
        shared.update(from: library, voicebanks: voicebanks) { [weak self] error in
            guard let error else { return }
            Task { @MainActor in self?.model.message = "プラグインに曲と音源を渡せません: \(error.localizedDescription)" }
        }
    }

    /// What comes next may show something of its own, which has to wait until the sheet is gone.
    func closeSheet(then body: @escaping () -> Void) {
        guard sheet != nil else { return body() }
        sheet = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { body() }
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
        guard let library, save() else { return }
        attempt("\(url.deletingPathExtension().lastPathComponent) を開けません") {
            let document = try library.open(url)
            setCurrent(url)
            songNumber += 1
            saved = document
            model.open(document)
        }
    }

    /// Makes a song that is sung like the one before.
    func add(_ score: Score, singing: SongFile.Singing = .init()) {
        guard let library, save() else { return }
        var document = instrument.document
        document.score = score
        document.take(singing)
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
            if let next = songs.first { open(next.url) }
            // Also when that one cannot be read: what is shown always has a file.
            if current == nil { add(Score(name: "新しい曲")) }
        }
    }

    private func setCurrent(_ url: URL) {
        current = url
        UserDefaults.standard.set(url.lastPathComponent, forKey: Self.currentKey)
    }

    /// Returns whether another song can take the place of this one.
    @discardableResult
    func save() -> Bool {
        let document = instrument.document
        guard let library, let current, document != saved else { return true }
        attempt("保存できません") {
            try library.save(document, to: current)
            saved = document
            share(voicebanks: false)
        }
        return saved == document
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

    private struct Install {
        var activity: String
        /// The song that is to have the voicebank.
        var songNumber: Int
        var work: @Sendable (URL) throws -> [URL]
    }

    /// One after another, and after an export.
    private func install(_ activity: String, _ work: @escaping @Sendable (URL) throws -> [URL]) {
        installs.append(Install(activity: activity, songNumber: songNumber, work: work))
        installNext()
    }

    private func installNext() {
        guard let folder = library?.voicebanks, activity == nil, !installs.isEmpty else { return }
        let install = installs.removeFirst()
        activity = install.activity
        let old = instrument.document.voicebankPath
        Task {
            let result = await Task.detached { Result { try install.work(folder) } }.value
            activity = nil
            refresh()
            switch result {
            case .success(let new):
                let names = new.map { "「\($0.lastPathComponent)」" }.joined()
                // Meanwhile another song may have been opened, or another voicebank chosen.
                let isWanted = songNumber == install.songNumber && instrument.document.voicebankPath == old
                if isWanted { select(new[0]) }
                model.message = isWanted && new.count == 1 ? "" : "\(names)を取り込みました。"
            case .failure(let error): self.error = "音源を取り込めません: \(Self.describe(error))"
            }
            installNext()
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

    /// Separates all recordings of a voicebank for WORLDLINE-R1.1, so that nobody has to wait for them later, and the
    /// Audio Unit does not need the memory.
    func prepare(_ url: URL) {
        guard let separator = BundledNetworks.all.separator, activity == nil else { return }
        let title = "WORLDLINE-R1.1 の準備をしています…"
        activity = title
        preparation = Task {
            do {
                let files = try await Task.detached { Set(try Voicebank(directory: url).otos.map(\.file)).sorted { $0.path < $1.path } }.value
                var failures = 0
                for (index, file) in files.enumerated() where !Task.isCancelled {
                    activity = "\(title) \(index + 1) / \(files.count)"
                    // One that cannot be read is told of when a song uses it.
                    let isDone = await Task.detached(priority: .utility) { (try? separator.prepare(file)) != nil }.value
                    failures += isDone ? 0 : 1
                }
                if failures > 0 { error = "\(files.count) 個の音のうち \(failures) 個を準備できませんでした。" }
            } catch {
                self.error = "準備できません: \(Self.describe(error))"
            }
            preparation = nil
            activity = nil
            installNext()
        }
    }

    func cancelPreparation() { preparation?.cancel() }

    // MARK: Export

    func exportWave() {
        guard activity == nil else { return }
        activity = "書き出す音を作っています…"
        Task {
            let session = instrument.session
            let instrument = instrument
            let document = instrument.document
            let (mixdown, data, reduction) = await Task.detached {
                instrument.waitUntilFinished()
                let mixdown = session.mixdown()
                let (file, reduction) = mixdown.audio.withoutClipping()
                return (mixdown, file.data(), reduction)
            }.value
            activity = nil
            if !mixdown.isFinished || mixdown.score != document.score || instrument.document.voicebankPath != document.voicebankPath {
                error = "書き出しの途中で曲か音源が変わったため、書き出していません。"
            } else if !mixdown.errors.isEmpty {
                error = "\(mixdown.errors.count) フレーズを合成できなかったため、書き出していません。"
            } else if mixdown.audio.samples.isEmpty {
                error = "歌える音がないため、書き出していません。音源と歌詞を確かめてください。"
            } else {
                exportReduction = reduction
                closeSheet { self.export = WaveDocument(data: data) }
            }
            installNext()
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
            document.score = try SongFile.load(contentsOf: file).parts[0]
            model.open(document)
        } catch {
            self.error = "\(error)"
        }
        return true
    }
}
