import AutauCore
import COnnxRuntime
import Foundation

/// The network of hnsep, run by ONNX Runtime.
public final class OnnxNetwork: SeparationNetwork, @unchecked Sendable {
    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    /// Where ONNX Runtime is, 1.23 or later.
    public enum Runtime: Sendable {
        /// A shared library. It is loaded once and stays.
        case library(URL)
        /// One that the program has inside: what its `OrtGetApiBase` returns.
        case linked(@Sendable () -> UnsafeRawPointer?)
    }

    private let runtime: Runtime
    private let model: URL
    private let threads: Int32
    /// Only set with `lock` held. Takes some 60 MB, so it waits until it is needed.
    private var loaded: OpaquePointer?
    private let lock = NSLock()

    /// Loads nothing yet.
    /// - Parameter model: `model.onnx` of the `hnsep_240512` package of OpenUtau.
    public init(runtime: Runtime, model: URL, threads: Int = min(4, ProcessInfo.processInfo.activeProcessorCount)) {
        self.runtime = runtime
        self.model = model
        self.threads = Int32(threads)
    }

    deinit { aon_destroy(loaded) }

    /// Finds out early whether it works.
    public func load() throws { _ = try ready() }

    /// Fails when the runtime or the model cannot be read. Tries again the next time.
    private func ready() throws -> OpaquePointer {
        try lock.withLock {
            if let loaded { return loaded }
            let network = try Self.attempt { message, size -> OpaquePointer? in
                let base: UnsafeRawPointer? = switch runtime {
                case .library(let library): aon_load_runtime(library.path, message, size)
                case .linked(let base): base()
                }
                return base.flatMap { aon_create($0, model.path, threads, message, size) }
            }
            loaded = network
            return network
        }
    }

    public func mask(for spectrum: [Float], frames: Int) throws -> [Float] {
        let shape = [1, 2, Int64(HarmonicSeparator.bins), Int64(frames)]
        precondition(spectrum.count == 2 * HarmonicSeparator.bins * frames)
        let network = try ready()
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
