#if os(macOS)
import AppKit
import AudioToolbox
import AutauEditor
import CAppleAudio
import CAudioUnit
import SwiftUI

/// What the host asks for the view.
@objc(AutauViewFactory)
final class ViewFactory: NSObject, AUCocoaUIBase {
    static let className = "AutauViewFactory"

    func interfaceVersion() -> UInt32 { 0 }

    func uiView(forAudioUnit unit: AudioUnit, with size: NSSize) -> NSView? {
        var core: UnsafeMutableRawPointer?
        var size = UInt32(MemoryLayout<UnsafeMutableRawPointer?>.size)
        let error = AudioUnitGetProperty(unit, AudioUnitPropertyID(kAutauProperty_Core), kAudioUnitScope_Global, 0, &core, &size)
        guard error == noErr, let core else { return nil }
        let instrument = Unmanaged<Instrument>.fromOpaque(core).takeUnretainedValue()
        // Hosts call this on the main thread.
        return MainActor.assumeIsolated {
            let view = NSHostingView(rootView: EditorView(model: EditorModel(instrument: instrument)))
            view.frame = NSRect(x: 0, y: 0, width: 960, height: 560)
            return view
        }
    }
}
#endif
