import AutauCore
import AutauEditor
#if HAS_HIFI
import AutauHifi
#endif
import AutauOnnx
import Foundation

/// The networks in the component. Only there when it was built with what tools/fetch-hnsep.sh and
/// tools/fetch-hifisampler.sh fetch.
enum BundledNetworks {
    /// For all instances. Loads nothing until it is needed.
    static let all: Instrument.Networks = {
        var networks = Instrument.Networks()
        #if os(macOS)
        let bundle = Bundle(for: ViewFactory.self)
        guard let model = bundle.url(forResource: "model", withExtension: "onnx"),
              let library = bundle.privateFrameworksURL?.appendingPathComponent("libonnxruntime.dylib"),
              FileManager.default.fileExists(atPath: library.path) else { return networks }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let store = SeparationStore(folder: caches.appendingPathComponent("io.github.astj.autau/hnsep_240512", isDirectory: true))
        networks.separator = HarmonicSeparator(network: OnnxNetwork(runtime: .library(library), model: model), store: store)
        #if HAS_HIFI
        networks.hifisampler = bundle.url(forResource: "vocoder", withExtension: "onnx").map {
            Hifisampler(vocoder: OnnxVocoder(runtime: .library(library), model: $0), separator: networks.separator)
        }
        #endif
        #endif
        return networks
    }()
}
