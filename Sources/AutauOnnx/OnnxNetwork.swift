import AutauCore
import COnnxRuntime
import Foundation

public struct OnnxFailure: Error, CustomStringConvertible {
    public var description: String
}

/// Where ONNX Runtime is, 1.23 or later.
public enum OnnxRuntime: Sendable {
    /// A shared library. It is loaded once and stays.
    case library(URL)
    /// One that the program has inside: what its `OrtGetApiBase` returns.
    case linked(@Sendable () -> UnsafeRawPointer?)
}

/// A network that ONNX Runtime loads when it is needed, as that takes some 60 MB.
private final class OnnxSession: @unchecked Sendable {
    private let runtime: OnnxRuntime
    private let model: URL
    private let threads: Int32
    /// Only set with `lock` held.
    private var loaded: OpaquePointer?
    private let lock = NSLock()

    init(runtime: OnnxRuntime, model: URL, threads: Int?) {
        self.runtime = runtime
        self.model = model
        self.threads = Int32(threads ?? min(4, ProcessInfo.processInfo.activeProcessorCount))
    }

    deinit { aon_destroy(loaded) }

    /// Fails when the runtime or the model cannot be read. Tries again the next time.
    @discardableResult func ready() throws -> OpaquePointer {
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

    struct Input {
        var name: String
        var values: [Float]
        var shape: [Int]
    }

    /// - Parameter shape: of the output, which has to be what the network returns for these inputs.
    func run(_ inputs: [Input], output name: String, shape: [Int]) throws -> [Float] {
        for input in inputs { precondition(input.values.count == input.shape.reduce(1, *)) }
        let network = try ready()
        // The runtime does not write to the inputs.
        var output = Input(name: name, values: .init(repeating: 0, count: shape.reduce(1, *)), shape: shape)
        try withTensors(inputs[...], []) { tensors in
            try output.values.withUnsafeMutableBufferPointer { values in
                try withTensor(name, values.baseAddress!, shape) { output in
                    _ = try Self.attempt { message, size in
                        withUnsafePointer(to: output) { aon_run(network, tensors, tensors.count, $0, message, size) } ? true : nil
                    }
                }
            }
        }
        return output.values
    }

    private func withTensor(_ name: String, _ values: UnsafeMutablePointer<Float>, _ shape: [Int], _ body: (aon_tensor) throws -> Void) rethrows {
        try name.withCString { name in
            try shape.map(Int64.init).withUnsafeBufferPointer { shape in
                try body(aon_tensor(name: name, values: values, shape: shape.baseAddress, dimensions: shape.count))
            }
        }
    }

    private func withTensors(_ inputs: ArraySlice<Input>, _ tensors: [aon_tensor], _ body: ([aon_tensor]) throws -> Void) rethrows {
        guard let input = inputs.first else { return try body(tensors) }
        try input.values.withUnsafeBufferPointer { values in
            try withTensor(input.name, UnsafeMutablePointer(mutating: values.baseAddress!), input.shape) { tensor in
                try withTensors(inputs.dropFirst(), tensors + [tensor], body)
            }
        }
    }

    private static func attempt<T>(_ body: (UnsafeMutablePointer<CChar>, Int) -> T?) throws -> T {
        var message = [CChar](repeating: 0, count: 512)
        let result = message.withUnsafeMutableBufferPointer { body($0.baseAddress!, $0.count) }
        guard let result else {
            throw OnnxFailure(description: "ONNX Runtime: " + message.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        }
        return result
    }
}

/// The network of hnsep, run by ONNX Runtime.
public final class OnnxNetwork: SeparationNetwork {
    private let session: OnnxSession

    /// Loads nothing yet.
    /// - Parameter model: `model.onnx` of the `hnsep_240512` package of OpenUtau.
    public init(runtime: OnnxRuntime, model: URL, threads: Int? = nil) {
        session = OnnxSession(runtime: runtime, model: model, threads: threads)
    }

    /// Finds out early whether it works.
    public func load() throws { try session.ready() }

    public func mask(for spectrum: [Float], frames: Int) throws -> [Float] {
        let shape = [1, 2, HarmonicSeparator.bins, frames]
        return try session.run([.init(name: "spec", values: spectrum, shape: shape)], output: "mask", shape: shape)
    }
}

/// The vocoder of Hifisampler, run by ONNX Runtime.
public final class OnnxVocoder: VocoderNetwork {
    private let session: OnnxSession

    /// Loads nothing yet.
    /// - Parameter model: the one of the `pc_nsf_hifigan_44.1k_hop512_128bin_2025.02` package of OpenUtau.
    public init(runtime: OnnxRuntime, model: URL, threads: Int? = nil) {
        session = OnnxSession(runtime: runtime, model: model, threads: threads)
    }

    /// Finds out early whether it works.
    public func load() throws { try session.ready() }

    public func waveform(mel: [Float], f0: [Float]) throws -> [Float] {
        try session.run([.init(name: "mel", values: mel, shape: [1, f0.count, mel.count / max(1, f0.count)]),
                         .init(name: "f0", values: f0, shape: [1, f0.count])],
                        output: "waveform", shape: [1, f0.count * 512])
    }
}
