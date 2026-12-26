import AutauCore
import AutauOnnx
import Foundation

/// What WORLDLINE-R1.1 needs. Only there when the component was built with what tools/fetch-hnsep.sh fetches.
enum Separation {
    /// For all instances. Loads nothing until something has to be separated.
    static let separator: HarmonicSeparator? = {
        #if os(macOS)
        let bundle = Bundle(for: ViewFactory.self)
        guard let model = bundle.url(forResource: "model", withExtension: "onnx"),
              let library = bundle.privateFrameworksURL?.appendingPathComponent("libonnxruntime.dylib"),
              FileManager.default.fileExists(atPath: library.path) else { return nil }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let store = SeparationStore(folder: caches.appendingPathComponent("io.github.astj.autau/hnsep_240512", isDirectory: true))
        return HarmonicSeparator(network: OnnxNetwork(runtime: .library(library), model: model), store: store)
        #else
        return nil
        #endif
    }()
}
