import AutauCore
import AutauEditor
import Foundation
#if HAS_ONNX
import AutauOnnx
import COnnxLinked
#endif

/// What WORLDLINE-R1.1 needs, for the app and the Audio Unit in it. Only there when they were built with what
/// tools/fetch-hnsep.sh fetches.
public enum Separation {
    public static let separator: HarmonicSeparator? = {
        #if HAS_ONNX
        guard let model else { return nil }
        // Both use what either has found. The system may empty this folder, which only costs time.
        let caches = SharedLibrary.caches ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let store = SeparationStore(folder: caches.appendingPathComponent("hnsep_240512", isDirectory: true))
        return HarmonicSeparator(network: OnnxNetwork(runtime: .linked { onnx_linked_api_base() }, model: model), store: store)
        #else
        return nil
        #endif
    }()

    /// The extension is in the PlugIns folder of the app, and does with the app's.
    private static var model: URL? {
        let bundle = Bundle.main.bundleURL
        let app = bundle.pathExtension == "appex" ? bundle.deletingLastPathComponent().deletingLastPathComponent() : bundle
        let model = app.appendingPathComponent("model.onnx")
        return FileManager.default.fileExists(atPath: model.path) ? model : nil
    }
}
