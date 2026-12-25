// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Classic/Frq.cs
import Foundation

/// The pitch of a sample as UTAU's `.frq` files store it, next to the sample.
struct FrequencyFile {
    /// In samples of 44.1 kHz.
    let hopSize: Int
    let f0: [Double]

    /// nil when there is no such file or it cannot be read.
    init?(forWav wav: URL) {
        let base = wav.deletingPathExtension().lastPathComponent
        let url = wav.deletingLastPathComponent().appendingPathComponent("\(base)_\(wav.pathExtension).frq")
        guard let data = try? Data(contentsOf: url) else { return nil }
        self.init(data)
    }

    init?(_ data: Data) {
        // "FREQ0003", hop: Int32, average: Double, 16 blank bytes, count: Int32, (f0, amplitude): Double pairs
        let bytes = [UInt8](data)
        let headerSize = 40
        guard bytes.count >= headerSize, bytes.starts(with: Array("FREQ0003".utf8)) else { return nil }
        func integer(at offset: Int, size: Int) -> UInt64 {
            (0..<size).reduce(0) { $0 | UInt64(bytes[offset + $1]) << (8 * UInt64($1)) }
        }
        let hop = Int(Int32(truncatingIfNeeded: integer(at: 8, size: 4)))
        let count = Int(Int32(truncatingIfNeeded: integer(at: 36, size: 4)))
        guard hop > 0, count > 0, bytes.count >= headerSize + count * 16 else { return nil }
        hopSize = hop
        f0 = (0..<count).map { Double(bitPattern: integer(at: headerSize + $0 * 16, size: 8)) }
    }
}
