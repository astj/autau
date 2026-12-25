import Foundation

/// Puts voicebanks into a folder of their own, from the zip files and folders they come in.
public enum VoicebankInstaller {
    public enum Failure: Error { case noVoicebank }

    /// Returns the new folder, inside `library`. Leaves nothing behind when it fails.
    public static func install(_ source: URL, into library: URL) throws -> URL {
        let files = FileManager.default
        // In the same place, so that moving it is quick.
        let incoming = library.appendingPathComponent(".incoming-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: incoming) }
        let isFolder = (try source.resourceValues(forKeys: [.isDirectoryKey])).isDirectory ?? false
        if isFolder {
            try files.createDirectory(at: library, withIntermediateDirectories: true)
            try files.copyItem(at: source, to: incoming)
        } else {
            try files.createDirectory(at: incoming, withIntermediateDirectories: true)
            try ZipArchive(Data(contentsOf: source, options: .mappedIfSafe)).extract(to: incoming)
        }
        let root = root(in: incoming)
        guard let voicebank = try? Voicebank(directory: root), !voicebank.otos.isEmpty else { throw Failure.noVoicebank }
        let name = root == incoming ? (isFolder ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent) : root.lastPathComponent
        let place = library.appendingUniqueName(name)
        try files.moveItem(at: root, to: place)
        return place
    }

    /// The folder of the voicebank itself: archives often have one or two around it.
    static func root(in folder: URL) -> URL {
        var level = [folder]
        // The one that says what it is, closest to the top.
        for _ in 0..<4 {
            if let found = level.first(where: { folder in
                contents(of: folder).contains { ["character.txt", "character.yaml"].contains($0.lastPathComponent.lowercased()) }
            }) {
                return found
            }
            level = level.flatMap { contents(of: $0).filter(\.isFolder) }
        }
        // Else where there is more than a folder in a folder.
        var root = folder
        while true {
            let inside = contents(of: root)
            guard inside.filter(\.isFolder).count == 1, !inside.contains(where: { ["ini", "wav"].contains($0.pathExtension.lowercased()) }) else { return root }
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
