import Foundation

/// Analyses of parts of samples. They do not depend on pitch or length, so notes with the same alias share them,
/// and changing a note rarely needs a new one.
final class AnalysisCache: @unchecked Sendable {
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

    private let limit: Int
    private let lock = NSLock()
    private var entries: [Key: (analysis: Analysis, lastUse: Int)] = [:]
    private var bytes = 0
    private var useCount = 0

    /// - Parameter limit: bytes to keep; 1 MB is a little over a second of audio, with WORLDLINE-R.
    init(limit: Int) { self.limit = limit }

    /// Several threads may work on the same one at the same time; the results are equal.
    func analysis(for key: Key, make: () -> Worldline.Features) -> Analysis {
        if let found = lock.withLock({ use(key) }) {
            return found
        }
        let analysis = Analysis(make())
        lock.withLock {
            if entries[key] == nil {
                entries[key] = (analysis, useCount)
                bytes += analysis.bytes
            }
            while bytes > limit, let oldest = entries.min(by: { $0.value.lastUse < $1.value.lastUse }) {
                entries[oldest.key] = nil
                bytes -= oldest.value.analysis.bytes
            }
        }
        return analysis
    }

    private func use(_ key: Key) -> Analysis? {
        useCount += 1
        entries[key]?.lastUse = useCount
        return entries[key]?.analysis
    }
}
