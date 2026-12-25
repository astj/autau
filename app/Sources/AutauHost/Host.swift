import AudioToolbox
import AVFAudio
import CoreAudioKit
import SwiftUI

/// Where the song is. The audio thread moves it; what is shown may be a block late.
private final class Transport: @unchecked Sendable {
    var isPlaying = false
    var beat = 0.0
    var tempo = 120.0
}

@MainActor
final class Host: ObservableObject {
    /// What a host tells its plugins, of which not all tell everything.
    enum Told: String, CaseIterable { case all = "拍と再生", beat = "拍のみ", nothing = "なし" }

    @Published var told = Told.all { didSet { Task { await reopen() } } }
    @Published var isPlaying = false { didSet { transport.isPlaying = isPlaying } }
    @Published var tempo = 120.0 { didSet { transport.tempo = tempo } }
    @Published private(set) var view: UIViewController?
    @Published private(set) var message = ""
    var beat: Double { transport.beat }

    private let transport = Transport()
    private var engine: AVAudioEngine?
    private var unit: AVAudioUnit?
    private var observation: NSKeyValueObservation?
    private var changes = 0

    private static let description = AudioComponentDescription(
        componentType: kAudioUnitType_MusicDevice, componentSubType: 0x75746175, componentManufacturer: 0x4173_746A, componentFlags: 0, componentFlagsMask: 0)
    private static let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private static let project = folder.appendingPathComponent("project.plist")

    /// The project as a later version would save it, or with half of the data gone.
    func spoil(tooNew: Bool) async {
        save()
        guard let data = try? Data(contentsOf: Self.project),
              var state = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let song = state["autau"] as? Data else { return say("壊す状態がありません") }
        state["autau"] = tooNew ? Data(#"{"version":99,"document":"later"}"#.utf8) : song.prefix(song.count / 2)
        try? PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0).write(to: Self.project)
        await reopen()
    }

    func rewind() { transport.beat = 0 }

    private func say(_ text: String) {
        message = text
        print("host: \(text)")
    }

    // MARK: The project

    func save() {
        do {
            guard let state = unit?.auAudioUnit.fullStateForDocument else { return say("状態を読めません") }
            let data = try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
            try data.write(to: Self.project)
            say("保存 \(data.count) バイト（変更の通知 \(changes) 回）")
        } catch {
            say("保存できません: \(error)")
        }
    }

    /// Another instance of the plugin, with what was saved.
    func reopen() async {
        do {
            isPlaying = false
            engine?.stop()
            view = nil
            let found = AVAudioUnitComponentManager.shared().components(matching: Self.description)
            guard let component = found.first else { return say("autau が見つかりません") }
            let unit = try await AVAudioUnit.instantiate(with: Self.description, options: .loadOutOfProcess)
            restore(unit.auAudioUnit)
            changes = 0
            observation = unit.auAudioUnit.observe(\.allParameterValues) { [weak self] _, _ in
                Task { @MainActor in self?.changes += 1 }
            }
            connect(unit.auAudioUnit, to: transport, told: told)
            let engine = AVAudioEngine()
            engine.attach(unit)
            engine.connect(unit, to: engine.mainMixerNode, format: nil)
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
            self.engine = engine
            self.unit = unit
            view = await unit.auAudioUnit.requestViewController()
            say("\(component.name) v\(component.versionString)、画面 \(view == nil ? "なし" : "あり")")
        } catch {
            say("開けません: \(error)")
        }
    }

    private func restore(_ unit: AUAudioUnit) {
        guard let data = try? Data(contentsOf: Self.project),
              let state = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return }
        unit.fullStateForDocument = state
    }

    private nonisolated func connect(_ unit: AUAudioUnit, to transport: Transport, told: Told) {
        if told != .nothing { unit.musicalContextBlock = { tempo, numerator, denominator, beat, _, _ in
            tempo?.pointee = transport.tempo
            numerator?.pointee = 4
            denominator?.pointee = 4
            beat?.pointee = transport.beat
            return true
        } }
        if told == .all { unit.transportStateBlock = { flags, _, _, _ in
            flags?.pointee = transport.isPlaying ? .moving : []
            return true
        } }
        // Moves on after each block.
        let rate = AVAudioSession.sharedInstance().sampleRate
        _ = unit.token(byAddingRenderObserver: { flags, _, frames, _ in
            if flags.contains(.unitRenderAction_PostRender), transport.isPlaying { transport.beat += Double(frames) / rate * transport.tempo / 60 }
        })
    }

    // MARK: Bouncing

    /// The project through an instance of its own, faster than it plays.
    func bounce() async {
        do {
            save()
            // Used here first and there afterwards.
            nonisolated(unsafe) let unit = try await AUAudioUnit.instantiate(with: Self.description, options: .loadOutOfProcess)
            restore(unit)
            let tempo = tempo
            let (samples, seconds) = try await Task.detached { try Self.render(unit, seconds: 16, tempo: tempo) }.value
            let file = Self.folder.appendingPathComponent("bounce.f32")
            try samples.withUnsafeBytes { Data($0) }.write(to: file)
            say(String(format: "バウンス %.1f 秒ぶんを %.2f 秒で。最大 %.3f", Double(samples.count) / 44100, seconds, samples.map(abs).max() ?? 0))
        } catch {
            say("バウンスできません: \(error)")
        }
    }

    private nonisolated static func render(_ unit: AUAudioUnit, seconds: Double, tempo: Double) throws -> ([Float], Double) {
        let transport = Transport()
        transport.isPlaying = true
        transport.tempo = tempo
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!, frames: AVAudioFrameCount = 1024
        try unit.outputBusses[0].setFormat(format)
        unit.maximumFramesToRender = frames
        unit.isRenderingOffline = true
        unit.musicalContextBlock = { tempo, _, _, beat, _, _ in
            tempo?.pointee = transport.tempo
            beat?.pointee = transport.beat
            return true
        }
        unit.transportStateBlock = { flags, _, _, _ in
            flags?.pointee = .moving
            return true
        }
        try unit.allocateRenderResources()
        defer { unit.deallocateRenderResources() }
        let render = unit.renderBlock, buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        var samples: [Float] = []
        let start = Date()
        while Double(samples.count) < seconds * format.sampleRate {
            var flags = AudioUnitRenderActionFlags(), time = AudioTimeStamp()
            time.mSampleTime = Double(samples.count)
            time.mFlags = .sampleTimeValid
            let status = render(&flags, &time, frames, 0, buffer.mutableAudioBufferList, nil)
            guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
            samples += UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(frames))
            transport.beat += Double(frames) / format.sampleRate * tempo / 60
        }
        return (samples, Date().timeIntervalSince(start))
    }
}
