import Foundation

/// How much memory one instance keeps for each kind of thing that it could make again.
enum CacheLimit {
    #if os(iOS)
    /// The system ends the extensions of an iPad that take too much, with all instances in them.
    static let bytes = 48 << 20
    #else
    static let bytes = 128 << 20
    #endif
}

/// Keeps what was used last. Safe to use from several threads.
final class LimitedCache<Key: Hashable, Value>: @unchecked Sendable {
    private struct Entry {
        var value: Value
        var bytes: Int
        var lastUse: Int
    }

    private let limit: Int
    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    private var bytes = 0
    private var useCount = 0

    /// - Parameter limit: bytes to keep.
    init(limit: Int) { self.limit = limit }

    /// Several threads may make the same value at the same time; the results have to be equal.
    func value(for key: Key, bytes size: (Value) -> Int, make: () throws -> Value) rethrows -> Value {
        if let found = lock.withLock({ use(key) }) {
            return found
        }
        let value = try make()
        lock.withLock {
            if entries[key] == nil {
                let entry = Entry(value: value, bytes: size(value), lastUse: useCount)
                entries[key] = entry
                bytes += entry.bytes
            }
            while bytes > limit, let oldest = entries.min(by: { $0.value.lastUse < $1.value.lastUse }) {
                entries[oldest.key] = nil
                bytes -= oldest.value.bytes
            }
        }
        return value
    }

    private func use(_ key: Key) -> Value? {
        useCount += 1
        entries[key]?.lastUse = useCount
        return entries[key]?.value
    }
}
