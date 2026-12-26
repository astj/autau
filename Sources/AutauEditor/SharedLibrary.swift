import AutauCore
import Foundation

/// A copy of an app's songs and voicebanks where its Audio Unit extension can read them, as neither sees the folder of
/// the other. Only the app writes there, so there is one place where things are changed.
public final class SharedLibrary: Sendable {
    /// The app group of both.
    public static let group = "group.space.astj.autau"

    private let folder: URL
    private let work = DispatchQueue(label: "autau.share", qos: .utility)

    public init(folder: URL) { self.folder = folder }

    #if canImport(Darwin)
    /// nil without the entitlement for the group, like the next one.
    public convenience init?() {
        guard let folder = Self.container else { return nil }
        self.init(folder: folder.appendingPathComponent("Library/autau", isDirectory: true))
    }

    /// For what both can do without. Unlike the rest, the extension writes there too.
    public static var caches: URL? { container?.appendingPathComponent("Library/Caches", isDirectory: true) }

    private static var container: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) }
    #endif

    /// For the extension.
    public var library: SongLibrary { SongLibrary(readingFrom: folder) }

    /// Makes the copy like the original, in the background, and calls back with what went wrong.
    public func update(from original: SongLibrary, voicebanks: Bool = true, completion: @escaping @Sendable ((any Error)?) -> Void = { _ in }) {
        work.async { [self] in
            do {
                try mirror(original.songs, to: library.songs)
                if voicebanks { try mirror(original.voicebanks, to: library.voicebanks) }
                completion(nil)
            } catch {
                completion(error)
            }
        }
    }

    public func waitUntilFinished() { work.sync {} }

    /// Copies share their space with the original where the file system can do that, as on an iPad.
    private func mirror(_ original: URL, to copy: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: copy, withIntermediateDirectories: true)
        let wanted = Set(try files.contentsOfDirectory(atPath: original.path).filter { !$0.hasPrefix(".") })
        // Also what is left of a copy that was cut off.
        for name in try files.contentsOfDirectory(atPath: copy.path) where !wanted.contains(name) {
            try files.removeItem(at: copy.appendingPathComponent(name))
        }
        for name in wanted.sorted() {
            let from = original.appendingPathComponent(name), to = copy.appendingPathComponent(name)
            guard Self.contents(of: from) != Self.contents(of: to) else { continue }
            // Appears under its name when it is complete.
            let incoming = copy.appendingPathComponent(".\(UUID().uuidString)")
            try files.copyItem(at: from, to: incoming)
            try? files.removeItem(at: to)
            try files.moveItem(at: incoming, to: to)
        }
    }

    private struct File: Equatable {
        var size: Int?
        var modified: Date?
    }

    /// By path; nil when there is nothing.
    private static func contents(of url: URL) -> [String: File]? {
        let files = FileManager.default
        func file(_ path: String) -> File? {
            guard let attributes = try? files.attributesOfItem(atPath: path) else { return nil }
            guard attributes[.type] as? FileAttributeType != .typeDirectory else { return File() }
            return File(size: (attributes[.size] as? NSNumber)?.intValue, modified: attributes[.modificationDate] as? Date)
        }
        guard let own = file(url.path) else { return nil }
        var contents = ["": own]
        for case let path as String in files.enumerator(atPath: url.path) ?? .init() {
            contents[path] = file(url.path + "/" + path)
        }
        return contents
    }
}
