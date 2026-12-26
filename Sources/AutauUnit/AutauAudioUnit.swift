#if canImport(CoreAudioKit)
import AudioToolbox
import AutauCore
import AutauEditor
import AVFAudio
import CAudioUnitV3
import CoreAudioKit
import CRenderKernel
import Foundation

/// The plugin as an Audio Unit of version 3. All there is to it is an `Instrument` for the host.
public final class AutauAudioUnit: AUAudioUnit, @unchecked Sendable {
    /// The same as of version 2, so that either can take the place of the other in a project.
    public static let description = AudioComponentDescription(
        componentType: kAudioUnitType_MusicDevice, componentSubType: fourCharacters("utau"), componentManufacturer: fourCharacters("Astj"),
        componentFlags: 0, componentFlagsMask: 0)
    private static let stateKey = "autau"

    public let instrument: Instrument
    /// Where voicebanks are; nil when they are not in a library.
    public let library: SongLibrary?
    private let renderer: AAVRenderer
    private let output: AUAudioUnitBus
    private lazy var outputs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [output])

    private final class Reference: @unchecked Sendable { weak var unit: AutauAudioUnit? }

    public init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = [], library: SongLibrary?,
                networks: Instrument.Networks = .init()) throws {
        let reference = Reference()
        let instrument = Instrument(networks: networks) { reference.unit?.stateChanged() }
        self.instrument = instrument
        self.library = library
        renderer = AAVRenderer(kernel: instrument.session.kernel.pointer, owner: instrument, waitUntilFinished: { instrument.waitUntilFinished() })
        output = try AUAudioUnitBus(format: AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!)
        output.maximumChannelCount = 2
        try super.init(componentDescription: componentDescription, options: options)
        maximumFramesToRender = 4096
        reference.unit = self
    }

    // MARK: Rendering

    public override var outputBusses: AUAudioUnitBusArray { outputs }
    /// One voice, to one or two channels.
    public override var channelCapabilities: [NSNumber]? { [0, 1, 0, 2] }
    public override var internalRenderBlock: AUInternalRenderBlock { renderer.renderBlock }

    public override var isRenderingOffline: Bool {
        didSet { renderer.isOffline = isRenderingOffline }
    }

    public override func shouldChange(to format: AVAudioFormat, for bus: AUAudioUnitBus) -> Bool {
        format.commonFormat == .pcmFormatFloat32 && !format.isInterleaved && (1...2).contains(format.channelCount)
            && (8000...384_000).contains(format.sampleRate) && super.shouldChange(to: format, for: bus)
    }

    public override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        instrument.session.setSampleRate(Int(output.format.sampleRate.rounded()))
        renderer.prepare(frames: maximumFramesToRender, musicalContext: musicalContextBlock, transportState: transportStateBlock)
    }

    /// Without it nothing can be sung.
    public var isPositionMissing: Bool { renderer.isPositionMissing }

    // MARK: Saving

    public override var fullState: [String: Any]? {
        get {
            var state = super.fullState ?? [:]
            state[Self.stateKey] = try? instrument.savedState()
            return state
        }
        set {
            super.fullState = newValue
            // Without it, as in a preset of nothing, the song stays.
            guard let data = newValue?[Self.stateKey] as? Data else { return }
            let library = library
            instrument.restore(keepingUnread: data) { library?.resolved($0) ?? $0 }
        }
    }

    /// Hosts look for changes of parameters, of which there are none, to know that there is something to save.
    private func stateChanged() {
        willChangeValue(forKey: "allParameterValues")
        didChangeValue(forKey: "allParameterValues")
    }

    // MARK: The view

    public override var providesUserInterface: Bool { true }

    public override func supportedViewConfigurations(_ available: [AUAudioUnitViewConfiguration]) -> IndexSet {
        IndexSet(available.indices)
    }
}

private func fourCharacters(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
#endif
