import AutauCore
import Foundation

/// Gives the network of a vocoder notes of any length, one at a time.
final class Vocoder: Sendable {
    /// 3 s, for which it takes some 170 MB with its weights. OpenUtau always gives it whole notes, and so does this with the usual ones.
    static let longestPiece = 256
    /// Where there is not enough memory for the usual pieces.
    static let shortPiece = 64
    /// Frames that a piece has besides its own, on both sides.
    static let context = 16

    private let network: any VocoderNetwork
    private let longestPiece: Int
    private let lock = NSLock()
    private let availableMemory: @Sendable () -> Int?

    /// - Parameters:
    ///   - longestPiece: how many frames to give the network at a time; longer notes are split.
    ///   - availableMemory: how many bytes the process may still use; nil without a limit.
    init(network: any VocoderNetwork, longestPiece: Int = longestPiece, availableMemory: @escaping @Sendable () -> Int? = { nil }) {
        precondition(longestPiece > 2 * Self.context)
        self.network = network
        self.longestPiece = longestPiece
        self.availableMemory = availableMemory
    }

    /// What the network takes, with its weights and something to spare for the rest of the program.
    static func memory(forFrames frames: Int) -> Int { (140 << 20) + frames * (250 << 10) }

    /// Does something else that takes a lot of memory, and keeps the network from running meanwhile.
    func whileIdle<T>(_ body: () throws -> T) rethrows -> T { try lock.withLock(body) }

    /// `Hifisampler.hopSize` samples for each frame.
    func waveform(mel: [Float], f0: [Float]) throws -> [Float] {
        do {
            return try waveform(mel: mel, f0: f0, longestPiece: longestPiece)
        } catch is ResamplerOutOfMemory where min(f0.count, longestPiece) > Self.shortPiece {
            return try waveform(mel: mel, f0: f0, longestPiece: Self.shortPiece)
        }
    }

    private func waveform(mel: [Float], f0: [Float], longestPiece: Int) throws -> [Float] {
        guard f0.count > longestPiece else { return try run(mel: mel, f0: f0) }
        let (hop, bands) = (Hifisampler.hopSize, MelSpectrogram.bands)
        // The network makes the waveform from a sine, which starts anew in each piece. These are the periods it has gone
        // through before each frame.
        var phase = 0.0
        let phases = f0.indices.map { i -> Double in
            defer { if i + 1 < f0.count { phase += Self.periods(f0[i], f0[i + 1]) } }
            return phase
        }
        let step = longestPiece - 2 * Self.context
        var result: [Float] = []
        result.reserveCapacity(f0.count * hop)
        var done = 0
        while done < f0.count {
            let from = max(0, done - Self.context), to = min(f0.count, done + step + Self.context)
            var pitch = Array(f0[from..<to])
            if from > 0 {
                // A slightly different pitch in the first half of the context gets the sine to where it has to be.
                let bent = pitch[..<(Self.context / 2)]
                let missing = phases[from].truncatingRemainder(dividingBy: 1)
                // What `periods` adds up to for these frames, as far as it depends on them.
                let gone = bent.reduce(0) { $0 + Self.periods($1, $1) } + Self.periods(0, -bent[0])
                let factor = Float(max(0.1, 1 + (missing > 0.5 ? missing - 1 : missing) / gone))
                for i in bent.indices { pitch[i] *= factor }
            }
            let piece = try run(mel: Array(mel[from * bands..<to * bands]), f0: pitch)
            let end = to == f0.count ? to : done + step
            result += piece[(done - from) * hop..<(end - from) * hop]
            done = end
        }
        return result
    }

    /// How many periods the sine goes through in a frame, on the way from one pitch to the next.
    private static func periods(_ f0: Float, _ next: Float) -> Double {
        // It has 64 samples in a frame.
        let samples = 64.0
        let rate = Hifisampler.sampleRate / Double(Hifisampler.hopSize) * samples
        return (Double(f0) * samples + Double(next - f0) * (samples - 1) / 2) / rate
    }

    private func run(mel: [Float], f0: [Float]) throws -> [Float] {
        let audio = try lock.withLock {
            guard availableMemory().map({ $0 >= Self.memory(forFrames: f0.count) }) ?? true else { throw ResamplerOutOfMemory() }
            return try network.waveform(mel: mel, f0: f0)
        }
        guard audio.count == f0.count * Hifisampler.hopSize, audio.allSatisfy(\.isFinite) else { throw Hifisampler.Failure.badWaveform }
        return audio
    }
}
