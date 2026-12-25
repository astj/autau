import Foundation

/// Puts voicebanks into a folder of their own, from the zip files and folders they come in.
public enum VoicebankInstaller {
    public enum Failure: Error { case noVoicebank }

    private static let incomingPrefix = ".incoming-"

    /// Removes what is left of installs that were cut off. Not while one goes on.
    public static func removeLeftovers(in library: URL) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? [] where name.hasPrefix(incomingPrefix) {
            try? FileManager.default.removeItem(at: library.appendingPathComponent(name))
        }
    }

    /// Returns the new folders, inside `library`: one, unless the source holds several voicebanks. Leaves nothing behind
    /// when it fails.
    public static func install(_ source: URL, into library: URL) throws -> [URL] {
        let files = FileManager.default
        // In the same place, so that moving it is quick.
        let incoming = library.appendingPathComponent(incomingPrefix + UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: incoming) }
        let isFolder = (try source.resourceValues(forKeys: [.isDirectoryKey])).isDirectory ?? false
        if isFolder {
            try files.createDirectory(at: library, withIntermediateDirectories: true)
            try files.copyItem(at: source, to: incoming)
        } else {
            try files.createDirectory(at: incoming, withIntermediateDirectories: true)
            try ZipArchive(Data(contentsOf: source, options: .mappedIfSafe)).extract(to: incoming)
        }
        let roots = roots(in: incoming).filter { root in (try? Voicebank(directory: root)).map { !$0.otos.isEmpty } ?? false }
        if roots.isEmpty { throw Failure.noVoicebank }
        var places: [URL] = []
        do {
            for root in roots {
                let name = root == incoming ? (isFolder ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent) : root.lastPathComponent
                let place = library.appendingUniqueName(name)
                try files.moveItem(at: root, to: place)
                places.append(place)
            }
        } catch {
            for place in places { try? files.removeItem(at: place) }
            throw error
        }
        return places
    }

    /// The folders of the voicebanks themselves: archives often have one or two around them.
    static func roots(in folder: URL) -> [URL] {
        func has(_ names: Set<String>, in folder: URL) -> Bool { contents(of: folder).contains { names.contains($0.lastPathComponent.lowercased()) } }
        let descriptions: Set = ["character.txt", "character.yaml"]
        var level = [folder]
        // Those that say what they are, closest to the top.
        for _ in 0..<4 {
            if level.contains(where: { has(descriptions, in: $0) }) {
                return level.filter { has(descriptions.union(["oto.ini"]), in: $0) }
            }
            // What is further down belongs to this one.
            if level.contains(where: { has(["oto.ini"], in: $0) }) { break }
            level = level.flatMap { contents(of: $0).filter(\.isFolder) }
        }
        // Else where there is more than a folder in a folder.
        var root = folder
        while true {
            let inside = contents(of: root)
            guard inside.filter(\.isFolder).count == 1, !inside.contains(where: { ["ini", "wav"].contains($0.pathExtension.lowercased()) }) else { return [root] }
            root = inside.first(where: \.isFolder)!
        }
    }

    private static func contents(of folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

extension URL {
    fileprivate var isFolder: Bool { (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false }

    /// A place in this folder that is still free, with a number after the name where it has to be.
    public func appendingUniqueName(_ name: String, extension suffix: String = "") -> URL {
        var name = String(name.map { "/:\\\0".contains($0) || $0.isNewline ? "_" : $0 }.prefix(80)).trimmed
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "名称未設定" }
        let suffix = suffix.isEmpty ? "" : "." + suffix
        var url = appendingPathComponent(name + suffix)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = appendingPathComponent("\(name) \(number)\(suffix)")
            number += 1
        }
        return url
    }
}
