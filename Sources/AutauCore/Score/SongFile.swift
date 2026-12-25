import Foundation

/// Songs in any of the formats that can be read.
public enum SongFile {
    public static let extensions = ["ust", "ustx", "mid", "midi"]

    public enum Failure: Error { case noNotes }

    public struct Song: Sendable {
        /// At least one, each with a name.
        public var parts: [Score]
        public var omissions: Set<Omission> = []
    }

    /// What a file sets that has no place in a score.
    public enum Omission: CaseIterable, Sendable {
        case pitchCurve, otherCurves, voiceColor, phonemeTiming
    }

    public static func load(contentsOf url: URL) throws -> Song {
        var song = switch url.pathExtension.lowercased() {
        case "mid", "midi": Song(parts: try MIDIFile.parse(Data(contentsOf: url)))
        case "ustx": try USTX.parse(Data(contentsOf: url))
        default: Song(parts: [try UST.load(contentsOf: url)])
        }
        if song.parts.isEmpty {
            throw Failure.noNotes
        }
        for i in song.parts.indices where song.parts[i].name.trimmed.isEmpty {
            song.parts[i].name = url.deletingPathExtension().lastPathComponent
        }
        return song
    }
}
