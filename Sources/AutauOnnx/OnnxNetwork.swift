import AutauCore
import COnnxRuntime
import Foundation

/// The network of hnsep, run by ONNX Runtime.
public final class OnnxNetwork: SeparationNetwork, @unchecked Sendable {
    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    private let network: OpaquePointer

    /// - Parameters:
    ///   - library: the shared library of ONNX Runtime, 1.23 or later. It is loaded once and stays.
    ///   - model: `model.onnx` of the `hnsep_240512` package of OpenUtau.
    public init(library: URL, model: URL, threads: Int = min(4, ProcessInfo.processInfo.activeProcessorCount)) throws {
        network = try Self.attempt { message, size in
            guard let runtime = aon_load_runtime(library.path, message, size) else { return nil }
            return aon_create(runtime, model.path, Int32(threads), message, size)
        }
    }

    deinit { aon_destroy(network) }

    public func mask(for spectrum: [Float], frames: Int) throws -> [Float] {
        let shape = [1, 2, Int64(HarmonicSeparator.bins), Int64(frames)]
        precondition(spectrum.count == 2 * HarmonicSeparator.bins * frames)
        var mask = [Float](repeating: 0, count: spectrum.count)
        _ = try Self.attempt { message, size in
            aon_run(network, spectrum, shape, shape.count, &mask, message, size) ? true : nil
        }
        return mask
    }

    private static func attempt<T>(_ body: (UnsafeMutablePointer<CChar>, Int) -> T?) throws -> T {
        var message = [CChar](repeating: 0, count: 512)
        let result = message.withUnsafeMutableBufferPointer { body($0.baseAddress!, $0.count) }
        guard let result else {
            throw Failure(description: "ONNX Runtime: " + message.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        }
        return result
    }
}
