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
    }
}
