import Foundation

/// One alias of a voicebank: which part of which file, and how it sits on a note. Times are in milliseconds.
public struct Oto: Hashable, Sendable {
    public var alias: String
    /// The alias without the prefix and suffix of its subbank.
    public var phonetic: String
    public var file: URL
    /// Where the sound starts in the file.
    public var offset: Double
    /// Length of the part, from `offset`, that is not stretched.
    public var consonant: Double
    /// Unused length at the end of the file; when negative, minus the length used from `offset`.
    public var cutoff: Double
    /// How long before the note the sound starts.
    public var preutter: Double
    /// Length shared with the sound before it.
    public var overlap: Double
    /// The voice colors it belongs to; "" is the main one.
    public internal(set) var colors: Set<String> = [""]
}

/// A set of aliases, told apart by prefix and suffix, for a range of pitches or a voice color.
public struct Subbank: Hashable, Sendable {
    /// Empty for the main bank.
    public var color: String
    public var prefix: String
    public var suffix: String
    public var tones: Set<Int>
}
