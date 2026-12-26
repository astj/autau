import Foundation

/// Songs in any of the formats that can be read.
public enum SongFile {
    public static let extensions = ["ust", "ustx", "mid", "midi"]

    public enum Failure: Error { case noNotes }

    public struct Song: Sendable {
        /// At least one, each with a name.
        public var parts: [Score]
        public var omissions: Set<Omission> = []
        /// What sings each of the parts, where the file says so.
        public var singing: [Singing] = []

        public func singing(ofPart index: Int) -> Singing { singing.indices.contains(index) ? singing[index] : Singing() }
    }

    /// How a part is to be sung, by OpenUtau's names. nil for what a file leaves open.
    public struct Singing: Equatable, Sendable {
        public var renderer: String?
        public var resampler: String?
        public var wavtool: String?
        /// Whether lyrics are aliases of the voicebank as they are.
        public var usesLyricsAsAliases: Bool?

        public init(renderer: String? = nil, resampler: String? = nil, wavtool: String? = nil, usesLyricsAsAliases: Bool? = nil) {
            self.renderer = renderer
            self.resampler = resampler
            self.wavtool = wavtool
            self.usesLyricsAsAliases = usesLyricsAsAliases
        }
    }

    /// What a file sets that has no place in a score.
    public enum Omission: CaseIterable, Sendable {
        case otherCurves, voiceColor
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
