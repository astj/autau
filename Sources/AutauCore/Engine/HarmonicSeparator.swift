// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Analysis/Hnsep.cs
import CSeparation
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
        /// They are not finite, or longer than an hour.
        case badSamples
        /// The process would be stopped for what the network takes.
        case notEnoughMemory
    }

    static let fftSize = 2048
    public static let bins = fftSize / 2 + 1
    private static let hopSize = 512
    /// The network takes multiples of this many frames.
    private static let frameStep = 32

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
        // What CSeparation asks for.
        precondition(longestPiece >= 132 * Self.hopSize)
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
        guard let separation = SeparationCreate(samples, Int32(clamping: samples.count), Int32(clamping: longestPiece)) else { throw Failure.badSamples }
        defer { SeparationFree(separation) }
        let pieces = (0..<SeparationPieceCount(separation)).map { (index: $0, frames: Int(SeparationFrameCount(separation, $0))) }
        guard let longest = pieces.map(\.frames).max() else { return [] }
        // One turn for what is besides the network, too: that is some 40 MB for each thread. And one for all pieces, since
        // `separation` keeps a part of it from one piece to the next.
        try memory.run(taking: Self.memory(forFrames: longest), orThrow: Failure.notEnoughMemory) {
            for (piece, frames) in pieces {
                guard let values = SeparationSpectrum(separation, piece) else { throw Failure.notEnoughMemory }
                let spectrum = Array(UnsafeBufferPointer(start: values, count: 2 * Self.bins * frames))
                let mask = try network.mask(for: spectrum, frames: frames)
                guard SeparationApplyMask(separation, piece, mask, Int32(clamping: mask.count)) == 1 else { throw Failure.badMask }
            }
        }
        return Array(UnsafeBufferPointer(start: SeparationHarmonic(separation), count: samples.count))
    }
}

extension HarmonicSeparator: Equatable {
    public static func == (a: HarmonicSeparator, b: HarmonicSeparator) -> Bool { a === b }
}
