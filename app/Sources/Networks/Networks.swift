import AutauCore
import AutauEditor
import Foundation
#if HAS_ONNX
import AutauOnnx
import COnnxLinked
#endif
#if HAS_HIFI
import AutauHifi
#endif

/// The networks for the app and the Audio Unit in it. Only there when they were built with what tools/fetch-hnsep.sh and
/// tools/fetch-hifisampler.sh fetch.
public enum BundledNetworks {
    /// For all instances. Loads nothing until it is needed.
    public static let all: Instrument.Networks = {
        var networks = Instrument.Networks()
        #if HAS_ONNX
        let runtime = OnnxRuntime.linked { onnx_linked_api_base() }
        guard let model = file("model.onnx") else { return networks }
        // Both use what either has found. The system may empty this folder, which only costs time.
        let caches = SharedLibrary.caches ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let store = SeparationStore(folder: caches.appendingPathComponent("hnsep_240512", isDirectory: true))
        networks.separator = HarmonicSeparator(network: OnnxNetwork(runtime: runtime, model: model), store: store)
        #if HAS_HIFI
        networks.hifisampler = file("vocoder.onnx").map {
            Hifisampler(vocoder: OnnxVocoder(runtime: runtime, model: $0), separator: networks.separator)
        }
        #endif
        #endif
        return networks
    }()

    /// The extension is in the PlugIns folder of the app, and does with the app's.
    private static func file(_ name: String) -> URL? {
        let bundle = Bundle.main.bundleURL
        let app = bundle.pathExtension == "appex" ? bundle.deletingLastPathComponent().deletingLastPathComponent() : bundle
        let file = app.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
}
