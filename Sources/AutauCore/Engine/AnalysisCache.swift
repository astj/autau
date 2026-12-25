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

    /// Spectral envelopes, `Worldline.bins` values per frame; half the size of what the engine works with.
    final class Analysis: Sendable {
        let spectrum: [Float]
        let aperiodicity: [Float]
        let harmonicSpectrum: [Float]

        init(_ features: Worldline.Features) {
            spectrum = features.spectrum.map { Float($0) }
            aperiodicity = features.aperiodicity.map { Float($0) }
            harmonicSpectrum = features.harmonicSpectrum.map { Float($0) }
        }

        var bytes: Int { (spectrum.count + aperiodicity.count + harmonicSpectrum.count) * MemoryLayout<Float>.size }
    }

    private let entries: LimitedCache<Key, Analysis>

    /// - Parameter limit: bytes to keep; 1 MB is a little over a second of audio, with WORLDLINE-R.
    init(limit: Int) { entries = LimitedCache(limit: limit) }

    func analysis(for key: Key, make: () -> Worldline.Features) -> Analysis {
        entries.value(for: key, bytes: \.bytes) { Analysis(make()) }
    }
}
