import Foundation

/// Lets a network run only when there is memory for it, and only one of all networks at a time: each would count on what
/// another one is about to take.
public final class NetworkMemory: @unchecked Sendable {
    private static let turn = NSLock()

    private let weights: Int
    private let available: @Sendable () -> Int?
    /// Only used in turn. The weights stay from the first run on, and are part of what the process uses then.
    private var hasWeights = false

    /// - Parameters:
    ///   - weights: how many bytes of what a run needs are only taken once.
    ///   - available: how many bytes the process may still use; nil without a limit.
    public init(weights: Int, available: @escaping @Sendable () -> Int?) {
        self.weights = weights
        self.available = available
    }

    /// Waits for the other networks.
    /// - Parameters:
    ///   - bytes: with the weights.
    ///   - failure: thrown when there is less.
    public func run<T>(taking bytes: Int, orThrow failure: any Error, _ body: () throws -> T) throws -> T {
        try Self.turn.withLock {
            if let available = available(), available < bytes - (hasWeights ? weights : 0) { throw failure }
            let result = try body()
            hasWeights = true
            return result
        }
    }
}
