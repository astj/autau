#if canImport(CoreAudioKit)
import AudioToolbox
import AutauCore
import AutauEditor
import CoreAudioKit
import SwiftUI

/// Makes the Audio Unit, and shows the editor for it. The extension names a subclass as its principal class.
open class UnitViewController: AUViewController, AUAudioUnitFactory {
    /// What some renderers need.
    open nonisolated class var networks: Instrument.Networks { .init() }

    private var unit: AutauAudioUnit?
    private var isShown = false

    /// Hosts call this on any thread, before or after the view is there.
    public nonisolated func createAudioUnit(with description: AudioComponentDescription) throws -> AUAudioUnit {
        let unit = try AutauAudioUnit(componentDescription: description, library: SharedLibrary()?.library, networks: Self.networks)
        DispatchQueue.main.async {
            self.unit = unit
            self.show()
        }
        return unit
    }

    #if os(macOS)
    open override func loadView() { view = NSView(frame: NSRect(x: 0, y: 0, width: 960, height: 560)) }
    #endif

    open override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = CGSize(width: 960, height: 560)
        show()
    }

    private func show() {
        guard let unit, isViewLoaded, !isShown else { return }
        isShown = true
        let model = EditorModel(instrument: unit.instrument)
        model.isPositionMissing = { [weak unit] in unit?.isPositionMissing ?? false }
        if unit.library != nil {
            model.voicebankAdvice = "autau アプリで取り込んでください。"
            model.preparationAdvice = "autau アプリの音源の一覧で準備してください。"
        }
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
