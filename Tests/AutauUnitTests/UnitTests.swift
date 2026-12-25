#if canImport(CoreAudioKit)
import AudioToolbox
import AutauCore
import AutauEditor
import AutauTestKit
import AutauUnit
import AVFAudio
import Foundation
import Testing

/// A host with nothing between it and the unit.
private final class Host {
    enum Told { case all, beat, nothing }

    let unit: AutauAudioUnit
    var isPlaying = true
    var beat = 0.0
    var tempo = 120.0
    private let render: AURenderBlock
    private var sample = 0.0
    private let sampleRate: Double

    init(_ unit: AutauAudioUnit, sampleRate: Double = 44100, channels: AVAudioChannelCount = 2, told: Told = .all) throws {
        self.unit = unit
        self.sampleRate = sampleRate
        try unit.outputBusses[0].setFormat(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)!)
        render = unit.renderBlock
        unit.isRenderingOffline = true
        unit.musicalContextBlock = told == .nothing ? nil : { [unowned self] tempo, _, _, beat, _, _ in
            tempo?.pointee = self.tempo
            beat?.pointee = self.beat
            return true
        }
        unit.transportStateBlock = told != .all ? nil : { [unowned self] flags, _, _, _ in
            flags?.pointee = isPlaying ? .moving : []
            return true
        }
        try unit.allocateRenderResources()
    }

    deinit { unit.deallocateRenderResources() }

    func run(seconds: Double, bringsMemory: Bool = true) throws -> [[Float]] {
        let format = unit.outputBusses[0].format, frames = 512
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = buffer.frameCapacity
        var output = [[Float]](repeating: [], count: Int(format.channelCount))
        while Double(output[0].count) < seconds * sampleRate {
            var flags = AudioUnitRenderActionFlags(), time = AudioTimeStamp()
            time.mSampleTime = sample
            time.mFlags = .sampleTimeValid
            let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
            let memory = list.map(\.mData)
            if !bringsMemory { for i in list.indices { list[i].mData = nil } }
            let status = render(&flags, &time, AUAudioFrameCount(frames), 0, buffer.mutableAudioBufferList, nil)
            try #require(status == noErr)
            for i in list.indices {
                output[i] += UnsafeBufferPointer(start: list[i].mData!.assumingMemoryBound(to: Float.self), count: frames)
                list[i].mData = memory[i]
            }
            sample += Double(frames)
            if isPlaying { beat += Double(frames) / sampleRate * tempo / 60 }
        }
        return output
    }
}

@Suite(.serialized) struct UnitTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("autau-unit-\(UUID().uuidString)")

    private func document(_ voicebank: URL) -> Instrument.Document {
        var document = Instrument.Document()
        document.voicebankPath = voicebank.path
        document.score = Score(name: "試し", notes: [Note(position: 0, duration: 480, tone: 60, lyric: "あ"), Note(position: 480, duration: 480, tone: 62, lyric: "か")])
        return document
    }

    @Test func playsAndSaves() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = try SongLibrary(folder: folder.appendingPathComponent("app")), shared = SharedLibrary(folder: folder.appendingPathComponent("shared"))
        try SyntheticVoicebank.write(to: app.voicebanks.appendingPathComponent("声"))
        shared.update(from: app)
        shared.waitUntilFinished()

        let unit = try AutauAudioUnit(componentDescription: AutauAudioUnit.description, library: shared.library)
        unit.instrument.open(document(shared.library.voicebanks.appendingPathComponent("声")))
        let sound = try Host(unit).run(seconds: 1.2)
        #expect(sound[0].map(abs).max()! > 0.05 && sound[0] == sound[1])
        #expect(try Host(unit).run(seconds: 1.2, bringsMemory: false) == sound)
        // What the app makes of it, from the same place.
        unit.instrument.waitUntilFinished()
        let whole = unit.instrument.session.mixdown().audio.samples
        let count = min(whole.count, sound[0].count) - 1000
        let start = (0..<3000).first { offset in (0..<200).allSatisfy { whole[offset + 20_000 + $0] == sound[0][20_000 + $0] } }
        let offset = try #require(start)
        #expect((5000..<count - offset).allSatisfy { whole[offset + $0] == sound[0][$0] })

        // In a project that is opened after the voicebanks have moved.
        let state = try #require(unit.fullState)
        // Version 2 has the same in its projects.
        let data = try #require(state["autau"] as? Data)
        #expect(try Instrument.document(fromSavedState: data) == unit.instrument.document)
        #expect(state[kAUPresetSubtypeKey] as? Int == 0x7574_6175 && state[kAUPresetManufacturerKey] as? Int == 0x4173_746A)
        let moved = SharedLibrary(folder: folder.appendingPathComponent("moved"))
        moved.update(from: app)
        moved.waitUntilFinished()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("shared"))
        let second = try AutauAudioUnit(componentDescription: AutauAudioUnit.description, library: moved.library)
        second.fullState = state
        #expect(second.instrument.document.score == unit.instrument.document.score)
        #expect(try Host(second).run(seconds: 1.2) == sound)
        // Stops with the host, and takes one channel at another rate.
        let host = try Host(second, sampleRate: 48000, channels: 1)
        #expect(try host.run(seconds: 1).count == 1)
        host.isPlaying = false
        #expect(try host.run(seconds: 0.5)[0].suffix(5000).allSatisfy { $0 == 0 })
    }

    @Test func otherStatesAreIgnored() throws {
        let unit = try AutauAudioUnit(componentDescription: AutauAudioUnit.description, library: nil)
        unit.instrument.setScore(Score(notes: [Note(position: 0, duration: 480, tone: 60, lyric: "あ")]))
        let document = unit.instrument.document
        for state in [nil, [:], ["autau": 7]] as [[String: Any]?] {
            unit.fullState = state
            #expect(unit.instrument.document == document)
        }
        #expect(try Host(unit).run(seconds: 0.1)[0].allSatisfy { $0 == 0 })
    }

    @Test func keepsWhatItCannotRead() throws {
        let unit = try AutauAudioUnit(componentDescription: AutauAudioUnit.description, library: nil)
        let later = Data(#"{"version":99}"#.utf8)
        var state = try #require(unit.fullState)
        state["autau"] = later
        unit.fullState = state
        #expect(unit.fullState?["autau"] as? Data == later && unit.fullStateForDocument?["autau"] as? Data == later)
        unit.instrument.setScore(Score(notes: [Note(position: 0, duration: 480, tone: 60, lyric: "あ")]))
        #expect(unit.fullState?["autau"] as? Data != later)
    }

    /// Without the state of the transport it goes by the beat; without the beat there is nothing to go by.
    @Test func hostsThatTellLess() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try SyntheticVoicebank.write(to: folder)
        let unit = try AutauAudioUnit(componentDescription: AutauAudioUnit.description, library: nil)
        unit.instrument.open(document(folder))
        let full = try Host(unit).run(seconds: 1.2)[0]
        #expect(!unit.isPositionMissing)
        do {
            let host = try Host(unit, told: .beat)
            let sound = try host.run(seconds: 1.2)[0]
            #expect(sound.prefix(512).allSatisfy { $0 == 0 } && sound[2000...] == full[2000...])
            host.isPlaying = false
            #expect(try host.run(seconds: 0.5)[0].suffix(5000).allSatisfy { $0 == 0 })
        }
        #expect(!unit.isPositionMissing)
        #expect(try Host(unit, told: .nothing).run(seconds: 0.5)[0].allSatisfy { $0 == 0 })
        #expect(unit.isPositionMissing)
    }

    @Test func tellsTheHostOfChanges() throws {
        let unit = try AutauAudioUnit(componentDescription: AutauAudioUnit.description, library: nil)
        final class Count: @unchecked Sendable { var value = 0 }
        let count = Count()
        let observation = unit.observe(\.allParameterValues) { _, _ in count.value += 1 }
        unit.instrument.setScore(Score(notes: [Note(position: 0, duration: 480, tone: 60, lyric: "あ")]))
        #expect(count.value == 1)
        observation.invalidate()
    }
}
#endif
