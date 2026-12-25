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

        init(_ features: Worldline.Features) {
            spectrum = features.spectrum.map { Float($0) }
            aperiodicity = features.aperiodicity.map { Float($0) }
        }

        var bytes: Int { (spectrum.count + aperiodicity.count) * MemoryLayout<Float>.size }
    }

    private let cache: RenderCache<Key, Analysis>

    /// - Parameter limit: bytes to keep; 1 MB is a little over a second of audio.
    init(limit: Int) {
        cache = RenderCache(limit: limit) { _, analysis in analysis.bytes }
    }

    func analysis(for key: Key, make: () -> Worldline.Features) -> Analysis {
        cache.value(for: key) { Analysis(make()) }
    }
}

/// Byte-limited LRU. Never hold the lock during analysis or synthesis. Concurrent
/// misses can compute the same value, but only one copy counts towards the limit.
final class RenderCache<Key: Hashable & Sendable, Value: Sendable>: @unchecked Sendable {
    private let limit: Int
    private let cost: @Sendable (Key, Value) -> Int
    private let lock = NSLock()
    private var entries: [Key: (value: Value, bytes: Int, lastUse: Int)] = [:]
    private var bytes = 0
    private var useCount = 0

    init(limit: Int, cost: @escaping @Sendable (Key, Value) -> Int) {
        self.limit = limit
        self.cost = cost
    }

    func value(for key: Key, make: () throws -> Value) rethrows -> Value {
        let found = lock.withLock {
            useCount += 1
            entries[key]?.lastUse = useCount
            return entries[key]?.value
        }
        if let found { return found }
        let value = try make()
        let size = cost(key, value)
        guard size <= limit else { return value }
        lock.withLock {
            guard entries[key] == nil else { return }
            while bytes + size > limit, let oldest = entries.min(by: { $0.value.lastUse < $1.value.lastUse }) {
                entries[oldest.key] = nil
                bytes -= oldest.value.bytes
            }
            useCount += 1
            entries[key] = (value, size, useCount)
            bytes += size
        }
        return value
    }
}
