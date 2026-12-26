import AutauCore
import Foundation

/// Runs the network of a vocoder, when there is memory for it.
final class Vocoder: Sendable {
    /// Frames in a piece: 3 s, for which it takes some 170 MB with its weights. OpenUtau always gives it whole notes, and so
    /// does this with the usual ones.
    static let longestPiece = 256
    /// Where there is not enough memory for the usual pieces.
    static let shortPiece = 64

    private let network: any VocoderNetwork
    private let memory: NetworkMemory

    /// - Parameter availableMemory: how many bytes the process may still use; nil without a limit.
    init(network: any VocoderNetwork, availableMemory: @escaping @Sendable () -> Int?) {
        self.network = network
        memory = NetworkMemory(weights: 107 << 20, available: availableMemory)
    }

    /// What the network takes, with its weights and something to spare for the rest of the program.
    static func memory(forFrames frames: Int) -> Int { (140 << 20) + frames * (250 << 10) }

    /// What the network returns for a piece, which is yet to be checked.
    func waveform(mel: [Float], f0: [Float]) throws -> [Float] {
        try memory.run(taking: Self.memory(forFrames: f0.count), orThrow: ResamplerOutOfMemory()) {
            try network.waveform(mel: mel, f0: f0)
        }
    }
}
