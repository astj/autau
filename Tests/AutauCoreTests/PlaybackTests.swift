import AutauTestKit
import CRenderKernel
import Foundation
import Testing
@testable import AutauCore

/// Plays like a host: block by block, at a position in beats.
private struct Host {
    let kernel: RenderKernel
    var sampleRate = 44100.0
    var tempo = 120.0
    var isOffline = false
    var beat = 0.0

    mutating func play(_ frames: Int, block: Int = 512, isPlaying: Bool = true) -> [Float] {
        var output: [Float] = []
        while output.count < frames {
            let count = min(block, frames - output.count)
            let buffer = [Float](unsafeUninitializedCapacity: count) { buffer, initialized in
                kernel.process(ark_transport(is_playing: isPlaying, is_offline: isOffline, beat: beat, tempo: tempo),
                               into: UnsafeMutableBufferPointer(rebasing: buffer[0..<count]))
                initialized = count
            }
            output += buffer
            if isPlaying {
                beat += Double(count) / sampleRate * tempo / 60
            }
        }
        return output
    }
}

struct RenderKernelTests {
    /// Half a second to a beat, so that a beat is 500 samples at 1 kHz.
    private let axis = TimeAxis(tempos: [.init(position: 0, bpm: 120)])

    private func publish(_ value: Float, start: Int = 0, count: Int = 4000, startBeat: Double = 0, to kernel: RenderKernel) {
        kernel.publish([(start, Clip([Float](repeating: value, count: count)))], timeAxis: axis, sampleRate: 1000, startBeat: startBeat)
    }

    private func host(_ kernel: RenderKernel, isOffline: Bool = false) -> Host {
        Host(kernel: kernel, sampleRate: 1000, isOffline: isOffline)
    }

    @Test func silentUntilThereIsASong() {
        var host = host(RenderKernel())
        #expect(host.play(100) == [Float](repeating: 0, count: 100))
    }

    @Test func clipsPlayAtTheirPlace() {
        let kernel = RenderKernel()
        kernel.publish([(100, Clip([1, 2, 3])), (-2, Clip([4, 5, 6])), (102, Clip([10]))], timeAxis: axis, sampleRate: 1000, startBeat: 0)
        for block in [1, 7, 64, 1000] {
            var host = host(kernel, isOffline: true)
            var expected = [Float](repeating: 0, count: 200)
            expected.replaceSubrange(100...102, with: [1, 2, 13])
            expected[0] = 6
            #expect(host.play(200, block: block) == expected)
        }
    }

    @Test func songCanStartLater() {
        let kernel = RenderKernel()
        publish(1, start: -10, count: 20, startBeat: 1, to: kernel)
        var host = host(kernel, isOffline: true)
        let output = host.play(600)
        #expect(output.firstIndex(of: 1) == 490)
        #expect(output.lastIndex(of: 1) == 509)
    }

    @Test func followsTempoChanges() {
        let kernel = RenderKernel()
        let axis = TimeAxis(tempos: [.init(position: 0, bpm: 120), .init(position: 960, bpm: 60)])
        kernel.publish([(1500, Clip([1]))], timeAxis: axis, sampleRate: 1000, startBeat: 0)
        var host = host(kernel, isOffline: true)
        // 2 beats in 1 s, then half a beat in the next half second.
        host.beat = 2.5
        #expect(host.play(1)[0] == 1)
        #expect(kernel.status.is_tempo_wrong)
        host.tempo = 60
        _ = host.play(1)
        #expect(!kernel.status.is_tempo_wrong)
    }

    /// Whatever happens, a constant signal must not jump by more than the fade allows.
    @Test func changesDoNotClick() {
        let kernel = RenderKernel()
        publish(1, count: 100_000, to: kernel)
        var host = host(kernel)
        var output = host.play(50, block: 16)
        publish(0.5, count: 100_000, to: kernel)
        output += host.play(50, block: 16)
        host.beat = 40
        output += host.play(50, block: 16)
        publish(0.8, count: 100_000, to: kernel)
        output += host.play(3, block: 3)
        publish(0.2, count: 100_000, to: kernel)
        output += host.play(50, block: 16)
        output += host.play(50, block: 16, isPlaying: false)
        #expect(zip(output, output.dropFirst()).allSatisfy { abs($0 - $1) <= 0.17 })
        #expect(output[0] == 0)
        #expect(output[49] == 1)
        #expect(output[99] == 0.5)
        #expect(output[202] == 0.2)
        #expect(output.last == 0)
    }

    /// One change after another, each before the fade of the last one is over.
    @Test func changesDuringAFadeDoNotClick() {
        let kernel = RenderKernel()
        let axis = TimeAxis(tempos: [.init(position: 0, bpm: 120)])
        func publish(_ value: Float) {
            kernel.publish([(0, Clip([Float](repeating: value, count: 10_000_000)))], timeAxis: axis, sampleRate: 44100, startBeat: 0)
        }
        publish(1)
        var host = Host(kernel: kernel)
        var output: [Float] = []
        for i in 0..<200 {
            if i % 3 == 0 { host.beat = Double((i * 7) % 50) }
            if i % 5 == 0 { publish(i % 10 == 0 ? 0.3 : 1) }
            output += host.play(64, block: 64, isPlaying: i % 4 != 0)
        }
        #expect(zip(output, output.dropFirst()).allSatisfy { abs($0 - $1) <= 0.01 })
        #expect(output.max()! > 0.9)
    }

    /// The position jumps faster than fades end.
    @Test func newAudioArrivesWhileTheTempoIsWrong() {
        let kernel = RenderKernel()
        let axis = TimeAxis(tempos: [.init(position: 0, bpm: 120)])
        for value in [Float(0.5), 1] {
            kernel.publish([(0, Clip([Float](repeating: value, count: 1_000_000)))], timeAxis: axis, sampleRate: 44100, startBeat: 0)
            var host = Host(kernel: kernel, tempo: 60)
            #expect(abs(host.play(6400, block: 64).last! - value) < 1e-3)
        }
    }

    @Test func noTempoIsWrongWithoutASong() {
        let kernel = RenderKernel()
        kernel.publish([], timeAxis: axis, sampleRate: 1000, startBeat: 0)
        var host = host(kernel)
        host.tempo = 140
        _ = host.play(100)
        #expect(!kernel.status.is_tempo_wrong)
        publish(1, to: kernel)
        _ = host.play(100)
        #expect(kernel.status.is_tempo_wrong)
    }

    @Test func roundingOfTheHostIsNotAJump() {
        let kernel = RenderKernel()
        kernel.publish([(0, Clip((0..<3000).map { Float($0) }))], timeAxis: axis, sampleRate: 1000, startBeat: 0)
        var host = host(kernel)
        _ = host.play(100, block: 10)
        for i in 10..<100 {
            host.beat = Double(i * 10) / 500 + (i % 2 == 0 ? 0.002 : -0.002)
            #expect(host.play(10, block: 10) == (i * 10..<i * 10 + 10).map { Float($0) })
        }
    }

    @Test func nonsenseFromTheHostIsSilent() {
        let kernel = RenderKernel()
        publish(1, to: kernel)
        var host = host(kernel, isOffline: true)
        for beat in [Double.nan, .infinity, -.infinity, 1e300] {
            host.beat = beat
            #expect(host.play(10) == [Float](repeating: 0, count: 10))
        }
    }

    @Test func releasesWhatItIsDoneWith() {
        weak var first: Clip?
        weak var second: Clip?
        do {
            let kernel = RenderKernel()
            do {
                let clips = (Clip([1]), Clip([2]))
                (first, second) = clips
                kernel.publish([(0, clips.0)], timeAxis: axis, sampleRate: 1000, startBeat: 0)
                var host = host(kernel)
                _ = host.play(5, block: 5)
                kernel.publish([(0, clips.1)], timeAxis: axis, sampleRate: 1000, startBeat: 0)
                _ = host.play(50, block: 5)
            }
            #expect(first != nil)
            kernel.collect()
            #expect(first == nil)
            #expect(second != nil)
        }
        #expect(second == nil)
    }
}

struct RenderSessionTests {
    private func song(_ name: String) -> (score: Score, renderer: Renderer) {
        let song = SampleSongs.all.first { $0.name == name }!
        return (try! UST.parse(song.data), Renderer(voicebank: TestData.voicebanks[song.voicebank]!,
                                                    phonemizer: song.isJapanese ? JapanesePhonemizer() : LyricPhonemizer()))
    }

    /// Notes of `lyrics` with a rest after each.
    private func score(_ lyrics: [String]) -> Score {
        Score(notes: lyrics.enumerated().map { Note(position: $0 * 480, duration: 240, tone: 57, lyric: $1) })
    }

    /// OpenUtau has a track in the middle 3 dB lower on each side.
    @Test func songsAreAtTheLevelOfOpenUtau() throws {
        let (_, renderer) = song("plain")
        let score = Score(notes: [Note(position: 960, duration: 480, tone: 57, lyric: "あ")])
        let phrase = try renderer.render(#require(renderer.phrases(of: score).phrases.first))
        let audio = try renderer.render(score).audio
        for (i, sample) in phrase.samples.enumerated() { #expect(abs(audio[phrase.start + i] - sample * 0.70710678) < 1e-6) }
    }

    @Test func playsWhatTheRendererRenders() throws {
        let (score, renderer) = song("plain")
        let session = RenderSession(renderer: renderer)
        session.setScore(score)
        #expect(session.waitUntilFinished(timeout: 60))
        #expect(session.status.phraseCount == 3)
        #expect(session.status.problems == [RenderProblem(noteIndex: 11, kind: .unknownAlias("ゑ"))])
        let expected = try renderer.render(score).audio
        let mixdown = session.mixdown()
        #expect(mixdown.audio.samples == expected)
        #expect(mixdown.score == score && mixdown.isFinished && mixdown.errors.isEmpty)
        for block in [64, 1000] {
            var host = Host(kernel: session.kernel, isOffline: true)
            #expect(host.play(expected.count, block: block) == expected)
        }
    }

    @Test func rendersOnlyWhatChanged() {
        let session = RenderSession(renderer: song("plain").renderer)
        var score = score(["あ", "か", "さ", "た"])
        func update() -> Int {
            let before = session.renderCount
            session.setScore(score)
            #expect(session.waitUntilFinished(timeout: 60))
            return session.renderCount - before
        }
        #expect(update() == 4)
        #expect(update() == 0)
        score.notes[1].lyric = "な"
        #expect(update() == 1)
        // Undo.
        score.notes[1].lyric = "か"
        #expect(update() == 0)
        // Everything later.
        for i in score.notes.indices {
            score.notes[i].position += 1920
        }
        #expect(update() == 0)
        // The same sound twice.
        score.notes.append(score.notes[3])
        score.notes[4].position += 1200
        #expect(update() == 0)
        score.notes.remove(at: 0)
        #expect(update() == 0)
        #expect(session.status.phraseCount == 4)
    }

    @Test func anotherRendererMeansOtherAudio() {
        let session = RenderSession()
        session.setScore(score(["あ", "か"]))
        #expect(session.waitUntilFinished(timeout: 60))
        #expect(session.status.phraseCount == 0)
        for count in 1...3 {
            session.setRenderer(song("plain").renderer)
            #expect(session.waitUntilFinished(timeout: 60))
            #expect(session.renderCount == 2 * count)
        }
        session.setRenderer(nil)
        #expect(session.waitUntilFinished(timeout: 60))
        #expect(session.status.phraseCount == 0)
    }

    @Test func sampleRateOfTheHost() {
        let score = score(["あ"])
        let session = RenderSession(renderer: song("plain").renderer)
        func length(_ sampleRate: Int) -> Double {
            session.setSampleRate(sampleRate)
            session.setScore(score)
            #expect(session.waitUntilFinished(timeout: 60))
            var host = Host(kernel: session.kernel, sampleRate: Double(sampleRate), isOffline: true)
            let output = host.play(sampleRate)
            // Zero crossings of the note's pitch, 220 Hz.
            #expect(output.contains { abs($0) > 0.05 })
            return Double(output.lastIndex { $0 != 0 }!) / Double(sampleRate)
        }
        let expected = length(44100)
        #expect(abs(length(48000) - expected) < 0.002)
        #expect(abs(length(96000) - expected) < 0.002)
    }

    @Test func notesOfPhrases() {
        let lyrics = ["あ", "+", "か", "nothing", "さ", "+"]
        let score = Score(notes: lyrics.enumerated().map { Note(position: $0 * 480, duration: $0 == 2 ? 240 : 480, tone: 57, lyric: $1) })
        let plan = Phrase.build(score: score, voicebank: TestData.voicebank, phonemizer: LyricPhonemizer())
        #expect(plan.notes == [0...2, 4...5] && plan.phrases.count == 2)
    }

    @Test func waiting() {
        let session = RenderSession(renderer: song("plain").renderer)
        #expect(session.waitUntilFinished())
        session.setScore(score(["あ", "か", "さ"]))
        #expect(!session.waitUntilFinished(timeout: 0))
        #expect(session.waitUntilFinished())
        #expect(session.status.isFinished)
        #expect(session.status.unfinishedNotes.isEmpty)
    }

    @Test(arguments: [0, 40 << 20]) func littleMemoryOnlyTakesTime(bytes: Int) {
        let score = score(["あ", "か", "さ", "た", "な", "あ", "か", "さ"])
        func audio(_ session: RenderSession) -> [Float] {
            session.setScore(score)
            #expect(session.waitUntilFinished(timeout: 60))
            return session.mixdown().audio.samples
        }
        let usual = audio(RenderSession(renderer: song("plain").renderer))
        #expect(audio(RenderSession(renderer: song("plain").renderer, availableMemory: { bytes })) == usual)
    }

    @Test func aBrokenFileOnlySilencesItsPhrase() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("autau-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: TestData.voicebank.oto(alias: "あ")!.file, to: directory.appendingPathComponent("a.wav"))
        try Data("broken".utf8).write(to: directory.appendingPathComponent("b.wav"))
        try Data("a.wav=a\nb.wav=b\n".utf8).write(to: directory.appendingPathComponent("oto.ini"))
        let session = RenderSession(renderer: Renderer(voicebank: try Voicebank(directory: directory)))
        session.setScore(score(["a", "b", "a"]))
        #expect(session.waitUntilFinished(timeout: 60))
        #expect(session.status.errors.map(\.alias) == ["b"])
        #expect(session.status.finishedCount == 3)
        var host = Host(kernel: session.kernel, isOffline: true)
        #expect(host.play(44100).contains { $0 != 0 })
    }

    /// Edits, seeks and stops while an audio thread plays. Mostly for the thread sanitizer.
    @Test func editsWhilePlaying() async throws {
        let (score, renderer) = song("kana-cvvc")
        let session = RenderSession(renderer: renderer)
        let audio = Task.detached {
            var host = Host(kernel: session.kernel)
            var peak: Float = 0
            var i = 0
            while !Task.isCancelled {
                i += 1
                if i % 37 == 0 { host.beat = Double(i % 9) }
                peak = max(peak, host.play(256, block: 256, isPlaying: i % 50 != 0).map(abs).max()!)
                try? await Task.sleep(for: .microseconds(200))
            }
            return peak
        }
        for i in 0..<30 {
            var edited = score
            edited.notes[i % edited.notes.count].tone += i % 5
            session.setScore(edited, startBeat: Double(i % 3))
            _ = session.status
            try await Task.sleep(for: .milliseconds(5))
        }
        session.setScore(score)
        #expect(session.waitUntilFinished(timeout: 60))
        try await Task.sleep(for: .milliseconds(50))
        audio.cancel()
        let peak = await audio.value
        #expect(peak > 0.01 && peak < 2)

        // In the end it plays as if nothing had happened.
        var host = Host(kernel: session.kernel, tempo: score.tempos[0].bpm, isOffline: true)
        let expected = try renderer.render(score).audio
        #expect(host.play(expected.count) == expected)
    }

    @Test func canBeDroppedWhileRendering() {
        weak var weakSession: RenderSession?
        do {
            let (score, renderer) = song("plain")
            let session = RenderSession(renderer: renderer)
            session.setScore(score)
            weakSession = session
        }
        let deadline = Date(timeIntervalSinceNow: 30)
        while weakSession != nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        #expect(weakSession == nil)
    }
}
