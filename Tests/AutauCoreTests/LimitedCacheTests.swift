import Foundation
import Testing
@testable import AutauCore

struct LimitedCacheTests {
    @Test func dropsWhatWasNotUsedForLongest() {
        let cache = LimitedCache<String, Int>(limit: 10)
        var made: [String] = []
        func value(_ key: String, _ size: Int) -> Int {
            cache.value(for: key, bytes: { $0 }) {
                made.append(key)
                return size
            }
        }
        for key in ["a", "b", "a", "c", "a", "b"] { #expect(value(key, 4) == 4) }
        // "c" took the place of "b", and "b" that of "c".
        #expect(made == ["a", "b", "c", "b"])
        // What is larger than the limit is made each time.
        #expect(value("d", 11) == 11 && value("d", 11) == 11)
        #expect(made == ["a", "b", "c", "b", "d", "d"])
        // It does not cost the others their place.
        #expect(value("a", 4) == 4 && value("b", 4) == 4 && made.count == 6)
    }

    @Test func threadsWaitForTheFirst() {
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            func next() -> Int { lock.withLock { count += 1; return count } }
        }
        struct Failure: Error {}
        let cache = LimitedCache<Int, Int>(limit: 100)
        let made = Counter(), failed = Counter()
        DispatchQueue.concurrentPerform(iterations: 16) { i in
            let value = cache.value(for: i % 2, bytes: { _ in 1 }) {
                Thread.sleep(forTimeInterval: 0.05)
                return made.next()
            }
            #expect(value == 1 || value == 2)
            // None is left waiting for one that failed.
            #expect(throws: Failure.self) {
                try cache.value(for: 2, bytes: { _ in 1 }) {
                    _ = failed.next()
                    throw Failure()
                }
            }
        }
        #expect(made.next() == 3)
        #expect(failed.next() == 17)
    }
}
