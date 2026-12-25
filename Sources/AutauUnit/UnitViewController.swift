#if canImport(CoreAudioKit)
import AudioToolbox
import AutauEditor
import CoreAudioKit
import SwiftUI

/// What the extension names as its principal class: makes the Audio Unit, and shows the editor for it.
@objc(AutauUnitViewController)
public final class UnitViewController: AUViewController, AUAudioUnitFactory {
    private var unit: AutauAudioUnit?
    private var isShown = false

    /// Hosts call this on any thread, before or after the view is there.
    public nonisolated func createAudioUnit(with description: AudioComponentDescription) throws -> AUAudioUnit {
        let unit = try AutauAudioUnit(componentDescription: description, library: SharedLibrary()?.library)
        DispatchQueue.main.async {
            self.unit = unit
            self.show()
        }
        return unit
    }

    #if os(macOS)
    public override func loadView() { view = NSView(frame: NSRect(x: 0, y: 0, width: 960, height: 560)) }
    #endif

    public override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = CGSize(width: 960, height: 560)
        show()
    }

    private func show() {
        guard let unit, isViewLoaded, !isShown else { return }
        isShown = true
        let model = EditorModel(instrument: unit.instrument)
        model.isPositionMissing = { [weak unit] in unit?.isPositionMissing ?? false }
        if unit.library != nil { model.voicebankAdvice = "autau アプリで取り込んでください。" }
        let content = UnitView(model: model, library: unit.library)
        #if os(macOS)
        let controller = NSHostingController(rootView: content)
        #else
        let controller = UIHostingController(rootView: content)
        #endif
        addChild(controller)
        controller.view.frame = view.bounds
        #if os(macOS)
        controller.view.autoresizingMask = [.width, .height]
        #else
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #endif
        view.addSubview(controller.view)
        #if !os(macOS)
        controller.didMove(toParent: self)
        #endif
    }
}
#endif
