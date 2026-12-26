import AutauCore
import Foundation
#if HAS_ONNX
import AutauOnnx
import COnnxLinked
#endif

/// What WORLDLINE-R1.1 needs, in an app that was built with what tools/fetch-hnsep.sh fetches.
enum Separation {
    static let separator: HarmonicSeparator? = {
        #if HAS_ONNX
        guard let model = Bundle.main.url(forResource: "model", withExtension: "onnx") else { return nil }
        // The system may empty this folder, which only costs time.
        let results = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("hnsep_240512", isDirectory: true)
        return HarmonicSeparator(network: OnnxNetwork(runtime: .linked { onnx_linked_api_base() }, model: model), store: SeparationStore(folder: results))
        #else
        return nil
        #endif
    }()
}
