import Foundation

/// Songs in any of the formats that can be read.
public enum SongFile {
    public static let extensions = ["ust", "mid", "midi"]

    public enum Failure: Error { case noNotes }

    /// The parts of a song, at least one, each with a name.
    public static func load(contentsOf url: URL) throws -> [Score] {
        guard ["mid", "midi"].contains(url.pathExtension.lowercased()) else { return [try UST.load(contentsOf: url)] }
        var scores = try MIDIFile.parse(Data(contentsOf: url))
        if scores.isEmpty {
            throw Failure.noNotes
        }
        for i in scores.indices where scores[i].name.trimmed.isEmpty {
            scores[i].name = url.deletingPathExtension().lastPathComponent
        }
        return scores
    }
}
