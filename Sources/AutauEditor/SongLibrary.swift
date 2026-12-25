import AutauCore
import Foundation

/// The songs and voicebanks of an app that keeps them itself, as files in one folder. Hosts save songs in their projects.
public struct SongLibrary: Sendable {
    public static let songExtension = "autau"
    private static let voicebankFolder = "Voicebanks"

    public let songs: URL
    public let voicebanks: URL

    public init(folder: URL) throws {
        songs = folder.appendingPathComponent("Songs", isDirectory: true)
        voicebanks = folder.appendingPathComponent(Self.voicebankFolder, isDirectory: true)
        for folder in [songs, voicebanks] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        VoicebankInstaller.removeLeftovers(in: voicebanks)
    }

    /// One that somebody else keeps.
    init(readingFrom folder: URL) {
        songs = folder.appendingPathComponent("Songs", isDirectory: true)
        voicebanks = folder.appendingPathComponent(Self.voicebankFolder, isDirectory: true)
    }

    public struct Item: Identifiable, Hashable, Sendable {
        public var url: URL
        public var modified: Date
        public var id: URL { url }
        /// Only songs have an extension; what follows a point in the name of a folder belongs to it, as in "Ver.2.00".
        public var name: String {
            url.pathExtension == SongLibrary.songExtension ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
        }
    }

    /// The last changed one first.
    public func listSongs() -> [Item] {
        list(songs).filter { $0.url.pathExtension == Self.songExtension }.sorted { ($1.modified, $0.name) < ($0.modified, $1.name) }
    }

    public func listVoicebanks() -> [Item] {
        list(voicebanks).filter { (try? $0.url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false }
            .map { Item(url: $0.url, modified: $0.modified) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func list(_ folder: URL) -> [Item] {
        let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                                                                options: .skipsHiddenFiles)
        return (urls ?? []).map { url in
            Item(url: url, modified: (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
        }
    }

    // MARK: Songs

    public func save(_ document: Instrument.Document, to url: URL) throws {
        try Instrument.savedState(of: document).write(to: url, options: .atomic)
    }

    /// Makes a file for a new song, named after it.
    public func add(_ document: Instrument.Document) throws -> URL {
        let name = document.score.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = songs.appendingUniqueName(name.isEmpty ? "新しい曲" : name, extension: Self.songExtension)
        try save(document, to: url)
        return url
    }

    /// The song has the name of its file, which may have been changed elsewhere.
    public func open(_ url: URL) throws -> Instrument.Document {
        var document = try Instrument.document(fromSavedState: Data(contentsOf: url))
        document.score.name = url.deletingPathExtension().lastPathComponent
        document.voicebankPath = document.voicebankPath.map(resolved)
        return document
    }

    public func rename(_ url: URL, to name: String) throws -> URL {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != url.deletingPathExtension().lastPathComponent else { return url }
        let new = url.deletingLastPathComponent().appendingUniqueName(name, extension: url.pathExtension)
        try FileManager.default.moveItem(at: url, to: new)
        return new
    }

    public func duplicate(_ url: URL) throws -> URL {
        let copy = url.deletingLastPathComponent().appendingUniqueName(url.deletingPathExtension().lastPathComponent, extension: url.pathExtension)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    /// Where a voicebank is that was in a library: in this one if it has it. The folder of an app moves when it is updated,
    /// and what the app saved is also opened in its extension, which has a library of its own.
    public func resolved(_ voicebank: String) -> String {
        guard let range = voicebank.range(of: "/\(Self.voicebankFolder)/", options: .backwards) else { return voicebank }
        let own = voicebanks.appendingPathComponent(String(voicebank[range.upperBound...])).path
        return FileManager.default.fileExists(atPath: own) ? own : voicebank
    }
}
