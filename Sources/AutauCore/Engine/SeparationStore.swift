import Foundation

/// Keeps the harmonic parts of recordings in a folder, as finding them takes much longer than reading them. Safe to use
/// from several threads. Files that are damaged or gone only cost the time to find the part again.
public final class SeparationStore: Sendable {
    /// Goes up when the same recording comes to have another result.
    private static let version = 1
    private static let fileExtension = "harmonics"

    private let folder: URL
    private let limit: Int
    private let lock = NSLock()

    /// - Parameters:
    ///   - folder: only for this, and for one network.
    ///   - limit: bytes to keep; a second of a recording takes 176 kB.
    public init(folder: URL, limit: Int = 1 << 30) {
        self.folder = folder
        self.limit = limit
    }

    /// The part that is kept for these samples, or else what `make` finds.
    /// - Parameter kind: for a file name; tells results of different ways apart.
    func harmonic(of samples: [Float], kind: String = "", make: () throws -> [Float]) rethrows -> [Float] {
        let file = folder.appendingPathComponent("\(Self.version)-\(samples.count)-\(String(Self.hash(samples), radix: 16))\(kind)")
            .appendingPathExtension(Self.fileExtension)
        if let kept = Self.read(file, count: samples.count) {
            // What was used last goes last.
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            return kept
        }
        let made = try make()
        // Without room for it, it is found again the next time.
        try? write(made, to: file)
        return made
    }

    /// The samples, and their hash to tell whether they are all there.
    private static func read(_ file: URL, count: Int) -> [Float]? {
        guard let data = try? Data(contentsOf: file), data.count == count * 4 + 8 else { return nil }
        return data.withUnsafeBytes { bytes in
            let samples = (0..<count).map { Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) }
            let sum = UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: count * 4, as: UInt64.self))
            return sum == hash(samples) ? samples : nil
        }
    }

    private func write(_ samples: [Float], to file: URL) throws {
        var data = Data(capacity: samples.count * 4 + 8)
        for sample in samples {
            withUnsafeBytes(of: sample.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        }
        withUnsafeBytes(of: Self.hash(samples).littleEndian) { data.append(contentsOf: $0) }
        try lock.withLock {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            trim()
        }
    }

    /// Drops what was not used for the longest time.
    private func trim() {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        let kept = files.filter { $0.pathExtension == Self.fileExtension }.compactMap { file in
            (try? file.resourceValues(forKeys: keys)).map { (file: file, bytes: $0.fileSize ?? 0, used: $0.contentModificationDate ?? .distantPast) }
        }
        var bytes = 0
        for entry in kept.sorted(by: { $0.used > $1.used }) {
            bytes += entry.bytes
            if bytes > limit { try? FileManager.default.removeItem(at: entry.file) }
        }
    }

    /// FNV-1a, a sample at a time.
    private static func hash(_ samples: [Float]) -> UInt64 {
        samples.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1.bitPattern)) &* 0x100_0000_01B3 }
    }
}
