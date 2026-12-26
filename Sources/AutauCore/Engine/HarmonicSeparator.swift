// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Analysis/Hnsep.cs
import Foundation

/// Runs the network of hnsep, which tells the harmonics of a voice from its noise. Whoever has a way to run it brings
/// it along; there is none in here.
public protocol SeparationNetwork: Sendable {
    /// Returns what to multiply the spectrum with to get its harmonic part.
    ///
    /// Both have the real parts and then the imaginary ones, each as `HarmonicSeparator.bins` rows of `frames` values.
    /// `frames` is a multiple of 32. Never called from two threads at a time.
    func mask(for spectrum: [Float], frames: Int) throws -> [Float]
}

/// Finds the harmonic part of a recording of a voice. Safe to use from several threads, which then take turns: the
/// network needs a lot of memory.
public final class HarmonicSeparator: Sendable {
    public enum Failure: Error {
        /// The network did not return what it should.
        case badMask
        /// The process would be stopped for what the network takes.
        case notEnoughMemory
    }

    static let fftSize = 2048
    public static let bins = fftSize / 2 + 1
    private static let hopSize = 512
    /// The network takes multiples of this many frames.
    private static let frameStep = 32
    /// What a piece has besides its own samples, on both sides.
    private static let context = 44 * hopSize
    private static let window = (0..<fftSize).map { 0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(fftSize)) }

    private let network: any SeparationNetwork
    private let store: SeparationStore?
    private let longestPiece: Int
    private let memory: NetworkMemory

    /// - Parameters:
    ///   - store: for the results.
    ///   - availableMemory: how many bytes the process may still use; nil without a limit.
    public convenience init(network: any SeparationNetwork, store: SeparationStore? = nil,
                            availableMemory: @escaping @Sendable () -> Int? = ProcessMemory.available) {
        // 6.3 s, for which it takes some 500 MB. OpenUtau always takes the whole file at once, and so does this with the
        // usual ones. The network goes by all it hears, so pieces make a difference, mostly in consonants.
        self.init(network: network, store: store, longestPiece: Self.samples(inFrames: 17 * Self.frameStep), availableMemory: availableMemory)
    }

    /// - Parameter longestPiece: how many samples to give the network at a time; longer recordings are split.
    init(network: any SeparationNetwork, store: SeparationStore? = nil, longestPiece: Int,
         availableMemory: @escaping @Sendable () -> Int? = ProcessMemory.available) {
        precondition(longestPiece >= 3 * Self.context)
        self.network = network
        self.store = store
        self.longestPiece = longestPiece
        memory = NetworkMemory(weights: 110 << 20, available: availableMemory)
    }

    /// What the network takes, with its weights and something to spare for the rest of the program.
    static func memory(forFrames frames: Int) -> Int { (130 << 20) + frames * (800 << 10) }

    /// Where there is not enough memory for the usual pieces: 1.8 s.
    private static let shortPiece = samples(inFrames: 5 * frameStep)

    /// Finds the harmonic part of a file for the store, if it is not there.
    public func prepare(_ file: URL) throws {
        _ = try harmonic(of: SourceSample.decode(file))
    }

    /// The most samples that make for that many frames.
    private static func samples(inFrames frames: Int) -> Int { (frames - 1) * hopSize }

    /// As many samples as were given, at 44.1 kHz. The noise is what is left of them.
    func harmonic(of samples: [Float]) throws -> [Float] {
        do {
            return try kept("", samples) { try findHarmonic(of: samples, longestPiece: longestPiece) }
        } catch Failure.notEnoughMemory where min(samples.count, longestPiece) > Self.shortPiece {
            // Kept apart, for the better one to take its place as soon as there is one.
            return try kept("-short", samples) { try findHarmonic(of: samples, longestPiece: Self.shortPiece) }
        }
    }

    private func kept(_ kind: String, _ samples: [Float], make: () throws -> [Float]) throws -> [Float] {
        try store?.harmonic(of: samples, kind: kind, make: make) ?? make()
    }

    private func findHarmonic(of samples: [Float], longestPiece: Int) throws -> [Float] {
        guard samples.count > longestPiece else { return try separate(samples) }
        let step = (longestPiece - 2 * Self.context) / Self.hopSize * Self.hopSize
        var result: [Float] = []
        result.reserveCapacity(samples.count)
        while result.count < samples.count {
            let from = max(0, result.count - Self.context)
            let to = min(samples.count, result.count + step + Self.context)
            let piece = try separate(Array(samples[from..<to]))
            let end = to == samples.count ? to : result.count + step
            result += piece[result.count - from..<end - from]
        }
        return result
    }

    private func separate(_ samples: [Float]) throws -> [Float] {
        let padding = Self.padding(for: samples.count)
        let frames = 1 + (samples.count + padding) / Self.hopSize
        // Also for what is besides the network: that is some 40 MB for each thread.
        return try memory.run(taking: Self.memory(forFrames: frames), orThrow: Failure.notEnoughMemory) {
            try separate(samples, padding: padding, frames: frames)
        }
    }

    /// Silence around the samples fills up the last of the network's steps.
    private static func padding(for count: Int) -> Int {
        let segment = frameStep * hopSize
        let content = count + hopSize
        return segment * ((content - 1) / segment + 1) - content
    }

    private func separate(_ samples: [Float], padding: Int, frames: Int) throws -> [Float] {
        let (size, hop, bins, window) = (Self.fftSize, Self.hopSize, Self.bins, Self.window)
        let half = size / 2
        let left = padding / 2 / hop * hop
        let start = half + left
        var padded = [Double](repeating: 0, count: samples.count + padding + size)
        for i in samples.indices { padded[start + i] = Double(samples[i]) }

        let transform = FourierTransform(count: size)
        var real = [Double](repeating: 0, count: size)
        var imaginary = real
        var spectrum = [Float](repeating: 0, count: 2 * bins * frames)
        // The network sees it rounded, but it is what the mask is applied to.
        var exact = [Double](repeating: 0, count: 2 * bins * frames)
        for frame in 0..<frames {
            for i in 0..<size {
                real[i] = padded[frame * hop + i] * window[i]
                imaginary[i] = 0
            }
            transform.forward(&real, &imaginary)
            for k in 0..<bins {
                exact[k * frames + frame] = real[k]
                exact[(bins + k) * frames + frame] = imaginary[k]
            }
        }
        for i in spectrum.indices { spectrum[i] = Float(exact[i]) }

        let mask = try network.mask(for: spectrum, frames: frames)
        guard mask.count == spectrum.count, mask.allSatisfy(\.isFinite) else { throw Failure.badMask }

        var sum = [Double](repeating: 0, count: padded.count)
        var weight = sum
        for frame in 0..<frames {
            for k in 0..<bins {
                let (re, im) = (k * frames + frame, (bins + k) * frames + frame)
                let (a, b) = (Double(mask[re]), Double(mask[im]))
                real[k] = exact[re] * a - exact[im] * b
                imaginary[k] = exact[re] * b + exact[im] * a
            }
            // The rest follows from the output being real.
            imaginary[0] = 0
            imaginary[half] = 0
            for k in 1..<half {
                real[size - k] = real[k]
                imaginary[size - k] = -imaginary[k]
            }
            transform.inverse(&real, &imaginary)
            for i in 0..<size {
                sum[frame * hop + i] += real[i] * window[i]
                weight[frame * hop + i] += window[i] * window[i]
            }
        }
        return samples.indices.map { weight[start + $0] > 1e-11 ? Float(sum[start + $0] / weight[start + $0]) : 0 }
    }
}

extension HarmonicSeparator: Equatable {
    public static func == (a: HarmonicSeparator, b: HarmonicSeparator) -> Bool { a === b }
}
