import Foundation

/// Analyses of parts of samples. They do not depend on pitch or length, so notes with the same alias share them,
/// and changing a note rarely needs a new one.
final class AnalysisCache: Sendable {
    struct Key: Hashable {
        var file: URL
        /// Frames of the file.
        var from: Int
        var to: Int
        var gain: Float
    }

    private let entries: LimitedCache<Key, [Float]>

    /// - Parameter limit: bytes to keep; 1 MB is a little over a second of audio, with WORLDLINE-R.
    init(limit: Int) { entries = LimitedCache(limit: limit) }

    /// What `PhraseAnalyze` makes of the range: spectral envelopes, half the size of what the engine works with.
    func analysis(for key: Key, make: () throws -> [Float]) rethrows -> [Float] {
        try entries.value(for: key, bytes: { $0.count * MemoryLayout<Float>.size }, make: make)
    }
}
