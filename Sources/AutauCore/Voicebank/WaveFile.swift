import Foundation

public enum WaveFileError: Error, Equatable {
    case notWave
    case unsupportedFormat(tag: Int, bits: Int)
    case unsupportedSampleRate(Int)
}

/// Mono audio in and out of RIFF WAVE files.
public struct WaveFile: Sendable {
    public var samples: [Float]
    public var sampleRate: Int

    public init(samples: [Float], sampleRate: Int = 44100) {
        self.samples = samples
        self.sampleRate = sampleRate
    }

    /// Reads the first channel.
    public init(contentsOf url: URL) throws { try self.init(Data(contentsOf: url)) }

    public init(_ data: Data) throws {
        let bytes = [UInt8](data)
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        guard bytes.count >= 12, bytes[0..<4].elementsEqual("RIFF".utf8), bytes[8..<12].elementsEqual("WAVE".utf8) else {
            throw WaveFileError.notWave
        }
        var format: (tag: Int, channels: Int, rate: Int, align: Int, bits: Int)?
        var position = 12
        while position + 8 <= bytes.count {
            let id = bytes[position..<position + 4]
            let body = position + 8
            // Some editors leave a wrong size in the last chunk.
            let size = min(u32(position + 4), bytes.count - body)
            if id.elementsEqual("fmt ".utf8), size >= 16 {
                format = (u16(body), u16(body + 2), u32(body + 4), u16(body + 12), u16(body + 14))
                if format!.tag == 0xFFFE, size >= 26 {
                    format!.tag = u16(body + 24)
                }
            } else if id.elementsEqual("data".utf8), let format {
                let width = format.bits / 8
                guard format.channels > 0, format.rate > 0, format.align >= width * format.channels, width > 0 else { throw WaveFileError.notWave }
                let read: (Int) -> Float
                switch (format.tag, format.bits) {
                case (1, 8): read = { Float(bytes[$0]) / 128 - 1 }
                case (1, 16): read = { Float(Int16(truncatingIfNeeded: u16($0))) / 32768 }
                case (1, 24): read = { Float(Int32(truncatingIfNeeded: (u16($0) << 8) | (Int(bytes[$0 + 2]) << 24)) >> 8) / 8_388_608 }
                case (1, 32): read = { Float(Int32(truncatingIfNeeded: u32($0))) / 2_147_483_648 }
                case (3, 32): read = { Float(bitPattern: UInt32(u32($0))) }
                case (3, 64): read = { Float(Double(bitPattern: UInt64(u32($0)) | UInt64(u32($0 + 4)) << 32)) }
                default: throw WaveFileError.unsupportedFormat(tag: format.tag, bits: format.bits)
                }
                guard (1000...400_000).contains(format.rate) else { throw WaveFileError.unsupportedSampleRate(format.rate) }
                samples = (0..<size / format.align).map {
                    let sample = read(body + $0 * format.align)
                    return sample.isFinite ? sample.clamped(to: -16...16) : 0
                }
                sampleRate = format.rate
                return
            }
            position = body + size + size % 2
        }
        throw WaveFileError.notWave
    }

    public enum SampleFormat: Sendable { case int16, float32 }

    public func data(as format: SampleFormat = .int16) -> Data {
        let width = format == .int16 ? 2 : 4
        var bytes: [UInt8] = []
        bytes.reserveCapacity(44 + samples.count * width)
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) } }
        bytes += "RIFF".utf8
        append(UInt32(36 + samples.count * width))
        bytes += "WAVEfmt ".utf8
        append(UInt32(16))
        append(UInt16(format == .int16 ? 1 : 3))
        append(UInt16(1))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * width))
        append(UInt16(width))
        append(UInt16(width * 8))
        bytes += "data".utf8
        append(UInt32(samples.count * width))
        for sample in samples {
            switch format {
            case .int16: append(Int16(sample.isNaN ? 0 : sample.clamped(to: -1...1) * 32767))
            case .float32: append(sample.bitPattern)
            }
        }
        return Data(bytes)
    }

    /// As a whole no louder than a file of integers can hold, and by how many decibels it was turned down for that.
    public func withoutClipping() -> (file: WaveFile, reduction: Double) {
        let peak = samples.lazy.filter(\.isFinite).map(abs).max() ?? 0
        guard peak > 1 else { return (self, 0) }
        return (WaveFile(samples: samples.map { $0 / peak }, sampleRate: sampleRate), 20 * log10(Double(peak)))
    }

    /// Band-limited conversion (Hann-windowed sinc). Voicebanks are nearly all 44.1 kHz already.
    public func resampled(to rate: Int) -> WaveFile {
        if rate == sampleRate || samples.isEmpty {
            return WaveFile(samples: samples, sampleRate: rate)
        }
        // Output samples fall between input samples in only so many ways, each with its own row of weights.
        var (divisor, remainder) = (rate, sampleRate % rate)
        while remainder != 0 {
            (divisor, remainder) = (remainder, divisor % remainder)
        }
        let phases = rate / divisor
        let cutoff = min(1, Double(rate) / Double(sampleRate))
        let halfWidth = 32 / cutoff
        let reach = Int(halfWidth.rounded(.up))
        let width = 2 * reach + 1
        let weights = (0..<phases * width).map { i -> Float in
            let x = Double(i % width - reach) - Double(i / width) / Double(phases)
            guard abs(x) < halfWidth else { return 0 }
            let sinc = x == 0 ? 1 : sin(.pi * x * cutoff) / (.pi * x * cutoff)
            return Float(sinc * cutoff * (0.5 + 0.5 * cos(.pi * x / halfWidth)))
        }
        let count = samples.count
        let output = samples.withUnsafeBufferPointer { samples in
            weights.withUnsafeBufferPointer { weights in
                (0..<count * rate / sampleRate).map { i -> Float in
                    let (center, offset) = (i * sampleRate).quotientAndRemainder(dividingBy: rate)
                    let row = offset / divisor * width - (center - reach)
                    var sum: Float = 0
                    for j in max(0, center - reach)...min(count - 1, center + reach) {
                        sum += samples[j] * weights[row + j]
                    }
                    return sum
                }
            }
        }
        return WaveFile(samples: output, sampleRate: rate)
    }
}
