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
    private let condition = NSCondition()
    private var entries: [Key: Entry] = [:]
    /// What some thread is making.
    private var pending: Set<Key> = []
    private var bytes = 0
    private var useCount = 0

    /// - Parameter limit: bytes to keep.
    init(limit: Int) { self.limit = limit }

    /// Threads that want the same value wait for the first of them to make it. `make` must not ask for it again.
    func value(for key: Key, bytes size: (Value) -> Int, make: () throws -> Value) rethrows -> Value {
        let found = condition.withLock {
            while pending.contains(key) { condition.wait() }
            let found = use(key)
            if found == nil { pending.insert(key) }
            return found
        }
        if let found {
            return found
        }
        // When it did not work, the next one tries again.
        defer {
            condition.withLock {
                pending.remove(key)
                condition.broadcast()
            }
        }
        let value = try make()
        let entrySize = size(value)
        // It would push out everything else, and then not stay itself.
        guard entrySize <= limit else { return value }
        condition.withLock {
            let entry = Entry(value: value, bytes: entrySize, lastUse: useCount)
            entries[key] = entry
            bytes += entry.bytes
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
