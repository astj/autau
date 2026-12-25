import Foundation

/// Decompresses DEFLATE data, as in zip files. Written from RFC 1951.
enum Inflate {
    enum Failure: Error { case damaged }

    /// - Parameter size: of the result, which has to be right.
    static func inflate(_ input: Data, size: Int) throws -> [UInt8] {
        // `size` comes from the file too. DEFLATE makes no more than 1032 bytes of one.
        guard size >= 0, size <= input.count * 1032 + 1032 else { throw Failure.damaged }
        return try input.withUnsafeBytes { input in
            try [UInt8](unsafeUninitializedCapacity: size) { output, count in
                var decoder = Decoder(input: input, output: output, size: size)
                try decoder.run()
                guard decoder.written == size else { throw Failure.damaged }
                count = size
            }
        }
    }

    /// Finds a symbol by the next bits of the input.
    private struct Table {
        /// For each value of the next `bits` bits, the symbol times 16 plus the length of its code; 0 for no code.
        let entries: [UInt16]
        let bits: Int

        init(lengths: ArraySlice<UInt8>) throws {
            let longest = Int(lengths.max() ?? 0)
            var counts = [Int](repeating: 0, count: 16)
            for length in lengths where length > 0 { counts[Int(length)] += 1 }
            var next = [Int](repeating: 0, count: 17)
            for length in 1...15 { next[length + 1] = (next[length] + counts[length]) << 1 }
            var entries = [UInt16](repeating: 0, count: 1 << longest)
            for (symbol, length) in lengths.enumerated() where length > 0 {
                let length = Int(length)
                let code = next[length]
                next[length] += 1
                guard code < 1 << length else { throw Failure.damaged }
                // Codes come with their first bit lowest.
                let reversed = Int(UInt16(code).bitReversed >> (16 - length))
                for index in stride(from: reversed, to: entries.count, by: 1 << length) {
                    entries[index] = UInt16(symbol << 4 | length)
                }
            }
            self.entries = entries
            bits = longest
        }
    }

    private static let lengthBases = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthBits = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distanceBases = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097,
                                        6145, 8193, 12289, 16385, 24577]
    private static let distanceBits = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    private struct Decoder {
        let input: UnsafeRawBufferPointer
        let output: UnsafeMutableBufferPointer<UInt8>
        let size: Int
        var written = 0
        private var position = 0
        private var buffer: UInt64 = 0
        private var buffered = 0

        init(input: UnsafeRawBufferPointer, output: UnsafeMutableBufferPointer<UInt8>, size: Int) {
            self.input = input
            self.output = output
            self.size = size
        }

        private mutating func fill() {
            while buffered <= 48, position < input.count {
                buffer |= UInt64(input[position]) << UInt64(buffered)
                position += 1
                buffered += 8
            }
        }

        private mutating func take(_ count: Int) throws -> Int {
            if buffered < count { fill() }
            guard buffered >= count else { throw Failure.damaged }
            let value = Int(buffer & (1 << UInt64(count) - 1))
            buffer >>= UInt64(count)
            buffered -= count
            return value
        }

        private mutating func symbol(_ table: Table) throws -> Int {
            if buffered < 15 { fill() }
            // Beyond the end of the input there are zeros, whose symbol is not taken.
            let entry = table.entries[Int(buffer & (1 << UInt64(table.bits) - 1))]
            let length = Int(entry & 15)
            guard length > 0, length <= buffered else { throw Failure.damaged }
            buffer >>= UInt64(length)
            buffered -= length
            return Int(entry >> 4)
        }

        mutating func run() throws {
            var isLast = false
            while !isLast {
                isLast = try take(1) == 1
                switch try take(2) {
                case 0: try copyStored()
                case 1:
                    let literals = [UInt8](repeating: 8, count: 144) + [UInt8](repeating: 9, count: 112)
                        + [UInt8](repeating: 7, count: 24) + [UInt8](repeating: 8, count: 8)
                    try decode(literals: Table(lengths: literals[...]), distances: Table(lengths: [UInt8](repeating: 5, count: 30)[...]))
                case 2:
                    let (literals, distances) = try readTables()
                    try decode(literals: literals, distances: distances)
                default: throw Failure.damaged
                }
            }
        }

        private mutating func copyStored() throws {
            _ = try take(buffered % 8)
            let count = try take(16)
            guard try take(16) == count ^ 0xFFFF, count <= size - written else { throw Failure.damaged }
            for _ in 0..<count {
                output[written] = UInt8(try take(8))
                written += 1
            }
        }

        private mutating func readTables() throws -> (Table, Table) {
            let literalCount = try take(5) + 257, distanceCount = try take(5) + 1, codeCount = try take(4) + 4
            var codeLengths = [UInt8](repeating: 0, count: 19)
            for index in codeLengthOrder.prefix(codeCount) { codeLengths[index] = UInt8(try take(3)) }
            let codes = try Table(lengths: codeLengths[...])
            var lengths: [UInt8] = []
            while lengths.count < literalCount + distanceCount {
                switch try symbol(codes) {
                case let length where length < 16: lengths.append(UInt8(length))
                case 16:
                    guard let last = lengths.last else { throw Failure.damaged }
                    lengths += [UInt8](repeating: last, count: try take(2) + 3)
                case 17: lengths += [UInt8](repeating: 0, count: try take(3) + 3)
                default: lengths += [UInt8](repeating: 0, count: try take(7) + 11)
                }
            }
            guard lengths.count == literalCount + distanceCount else { throw Failure.damaged }
            return (try Table(lengths: lengths[..<literalCount]), try Table(lengths: lengths[literalCount...]))
        }

        private mutating func decode(literals: Table, distances: Table) throws {
            while true {
                let symbol = try symbol(literals)
                if symbol < 256 {
                    guard written < size else { throw Failure.damaged }
                    output[written] = UInt8(symbol)
                    written += 1
                } else if symbol == 256 {
                    return
                } else {
                    guard symbol - 257 < lengthBases.count else { throw Failure.damaged }
                    let length = lengthBases[symbol - 257] + (try take(lengthBits[symbol - 257]))
                    let code = try self.symbol(distances)
                    guard code < distanceBases.count else { throw Failure.damaged }
                    let distance = distanceBases[code] + (try take(distanceBits[code]))
                    guard distance <= written, length <= size - written else { throw Failure.damaged }
                    for _ in 0..<length {
                        output[written] = output[written - distance]
                        written += 1
                    }
                }
            }
        }
    }
}

private extension UInt16 {
    var bitReversed: UInt16 {
        var value = self
        value = (value & 0x5555) << 1 | (value >> 1) & 0x5555
        value = (value & 0x3333) << 2 | (value >> 2) & 0x3333
        value = (value & 0x0F0F) << 4 | (value >> 4) & 0x0F0F
        return value.byteSwapped
    }
}
