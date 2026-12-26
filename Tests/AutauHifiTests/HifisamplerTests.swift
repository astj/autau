import AutauTestKit
import Foundation
import Testing
@testable import AutauCore
@testable import AutauHifi

/// Stands in for the vocoder: a sine at the pitch, which starts anew each time.
private final class SineVocoder: VocoderNetwork, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(mel: [Float], f0: [Float])] = []
    private var isRunning = false
    var received: [(mel: [Float], f0: [Float])] { lock.withLock { calls } }

    func waveform(mel: [Float], f0: [Float]) throws -> [Float] {
        lock.withLock {
            #expect(!isRunning, "one at a time")
            isRunning = true
            calls.append((mel, f0))
        }
        defer { lock.withLock { isRunning = false } }
        #expect(mel.count == 128 * f0.count && !f0.isEmpty)
        #expect(mel.allSatisfy { $0.isFinite })
        #expect(f0.allSatisfy { $0.isFinite && $0 > 0 })
        var phase = 0.0
        return f0.indices.flatMap { frame -> [Float] in
            let first = Double(f0[frame]), change = Double(f0[min(frame + 1, f0.count - 1)]) - first
            let start = phase
            phase += (first * 512 + change * 252) / 44100
            return (0..<512).map { i in
                let periods = (first * Double(i + 1) + change * Double(i * (i + 1)) / 1024) / 44100
                return Float(0.3 * sin(2 * .pi * (start + periods)))
            }
        }
    }
}

private struct BrokenVocoder: VocoderNetwork {
    var result: @Sendable (Int) -> [Float]
    func waveform(mel: [Float], f0: [Float]) throws -> [Float] { result(f0.count * 512) }
}

/// Stands in for the network of hnsep: half of everything is harmonic.
private struct HalfMask: SeparationNetwork {
    func mask(for spectrum: [Float], frames: Int) throws -> [Float] {
        .init(repeating: 0.5, count: spectrum.count / 2) + .init(repeating: 0, count: spectrum.count / 2)
    }
}

struct HifisamplerTests {
    private static let voice = (0..<44100).map { Float(0.3 * sin(2 * .pi * 220 * Double($0) / 44100)) }

    private func item(samples: [Float] = voice, offset: Double = 100, consonant: Double = 100, cutoff: Double = -700, length: Double = 600,
                      bends: [Int] = .init(repeating: 0, count: 100), bendInterval: Double = 5, velocity: Int = 100, gender: Int = 0,
                      tension: Int = 0, breathiness: Int = 0, voicing: Int = 100) -> ResamplerItem {
        ResamplerItem(samples: samples, peak: samples.lazy.map(abs).max() ?? 0, offset: offset, consonant: consonant, cutoff: cutoff,
                      length: length, tone: 60, bends: bends, bendInterval: bendInterval, velocity: velocity, volume: 100, normalize: 86,
                      gender: gender, tension: tension, breathiness: breathiness, voicing: voicing,
                      makeF0: { .init(repeating: 220, count: samples.count / $0 + 1) }, makeHarmonic: { try $0.harmonic(of: samples) })
    }

    @Test(arguments: [Renderer.Wavtool.simple, .convergence, .coalesce]) func song(_ wavtool: Renderer.Wavtool) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("autau-hifi-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try SampleSong.Voicebank.standard.write(to: folder)
        let voicebank = try Voicebank(directory: folder)
        let score = try UST.parse(SampleSongs.all.first { $0.name == "plain" }!.data)
        let vocoder = SineVocoder()
        let renderer = Renderer(voicebank: voicebank, engine: .classic(resampler: Hifisampler(vocoder: vocoder), wavtool: wavtool))
        let audio = try renderer.render(score).audio
        #expect(audio.allSatisfy { $0.isFinite })
        #expect(audio.contains { abs($0) > 0.01 })
        let calls = vocoder.received.count
        #expect(calls > 1)
        // Notes stay as they are, and phrases for another resampler are not taken for them.
        let again = try renderer.render(score).audio
        #expect(again == audio)
        #expect(vocoder.received.count == calls)
        let phrase = try #require(renderer.phrases(of: score).phrases.first)
        let other = Renderer(voicebank: voicebank, engine: .classic(wavtool: wavtool))
        #expect(throws: (any Error).self) { try other.render(phrase) }
        // With nothing to separate the voice.
        let tense = Score(notes: [Note(position: 0, duration: 480, tone: 60, lyric: "あ", expressions: [.tension: 50])])
        #expect(throws: RenderError.self) { try renderer.render(tense) }
    }

    @Test func pitchAndLength() throws {
        let vocoder = SineVocoder()
        // An octave up in the second half.
        let audio = try Hifisampler(vocoder: vocoder).resample(item(bends: .init(repeating: 0, count: 60) + .init(repeating: 1200, count: 60)))
        // The note and, as in OpenUtau, the consonant once more.
        #expect(abs(audio.count - 44100 * 7 / 10) <= 1)
        let f0 = try #require(vocoder.received.first?.f0)
        #expect(vocoder.received.count == 1)
        #expect(abs(f0[10] - 261.63) < 0.01 && abs(f0[45] - 523.25) < 0.01)
    }

    @Test func littleMemory() throws {
        let long = item(length: 2000, bends: .init(repeating: 0, count: 500))
        func pieces(_ bytes: Int?) throws -> [Int] {
            let vocoder = SineVocoder()
            _ = try Hifisampler(vocoder: vocoder, availableMemory: { bytes }).resample(long)
            return vocoder.received.map(\.f0.count)
        }
        let whole = try pieces(nil)
        #expect(whole.count == 1)
        #expect(try pieces(1 << 30) == whole)
        let short = try pieces(Vocoder.memory(forFrames: 64))
        #expect(short.count > 1 && short.allSatisfy { $0 <= 64 })
        #expect(throws: ResamplerOutOfMemory.self) { try pieces(100 << 20) }
    }

    /// What the weights take is gone from then on, and not needed again.
    @Test func weightsStay() throws {
        final class Limited: VocoderNetwork, @unchecked Sendable {
            let network = SineVocoder()
            private let lock = NSLock()
            private var bytes = Vocoder.memory(forFrames: 64)
            var available: Int { lock.withLock { bytes } }
            func waveform(mel: [Float], f0: [Float]) throws -> [Float] {
                if network.received.isEmpty { lock.withLock { bytes -= 107 << 20 } }
                return try network.waveform(mel: mel, f0: f0)
            }
        }
        let vocoder = Limited()
        let resampler = Hifisampler(vocoder: vocoder, availableMemory: { vocoder.available })
        let long = item(length: 2000, bends: .init(repeating: 0, count: 500))
        for _ in 0..<2 { _ = try resampler.resample(long) }
        #expect(vocoder.network.received.count > 4)
    }

    /// The separation and the vocoder of several instances, too.
    @Test func networksTakeTurns() throws {
        final class Busy: SeparationNetwork, VocoderNetwork, @unchecked Sendable {
            private let lock = NSLock()
            private var isRunning = false
            private func alone<T>(_ body: () throws -> T) rethrows -> T {
                lock.withLock {
                    #expect(!isRunning)
                    isRunning = true
                }
                defer { lock.withLock { isRunning = false } }
                Thread.sleep(forTimeInterval: 0.002)
                return try body()
            }
            func mask(for spectrum: [Float], frames: Int) throws -> [Float] { try alone { try HalfMask().mask(for: spectrum, frames: frames) } }
            func waveform(mel: [Float], f0: [Float]) throws -> [Float] { alone { .init(repeating: 0.1, count: f0.count * 512) } }
        }
        let network = Busy()
        DispatchQueue.concurrentPerform(iterations: 12) { i in
            let resampler = Hifisampler(vocoder: network, separator: HarmonicSeparator(network: network))
            _ = try? resampler.resample(item(tension: i % 2 * 50))
        }
    }

    @Test func bands() throws {
        // The band with 1000 Hz, and those that the formants move to.
        let tone = (0..<8820).map { Float(sin(2 * .pi * 1000 * Double($0) / 44100)) }
        func loudest(_ shift: Double) -> Int {
            let bands = MelSpectrogram(keyShift: shift).logarithms(of: tone, frames: 30...30)
            return bands.indices.max { bands[$0] < bands[$1] }!
        }
        #expect(loudest(-12) < loudest(0) && loudest(0) < loudest(12))
        // At the ends too, there is nothing but the tone.
        let edges = MelSpectrogram(keyShift: -3).logarithms(of: Array(tone.prefix(300)), frames: 0...1)
        #expect(edges.count == 256)
        #expect(edges.allSatisfy { $0.isFinite })
    }

    @Test(arguments: [2, 3, 16, 100, 1933]) func transform(count: Int) {
        let values = (0..<count).map { Double($0 * $0 % 17) - 8 }
        var result = [Double](repeating: 0, count: count / 2 + 1)
        RealTransform(count: count).magnitudes(of: values, into: &result)
        for k in result.indices {
            var (re, im) = (0.0, 0.0)
            for i in 0..<count {
                let angle = 2 * Double.pi * Double(i * k % count) / Double(count)
                re += values[i] * cos(angle)
                im += values[i] * sin(angle)
            }
            #expect(abs(result[k] - (re * re + im * im).squareRoot()) < 1e-3)
        }
    }

    @Test func voiceSettings() throws {
        let vocoder = SineVocoder()
        let resampler = Hifisampler(vocoder: vocoder, separator: HarmonicSeparator(network: HalfMask()))
        func mel(_ item: ResamplerItem, by resampler: Hifisampler) throws -> [Float] {
            _ = try resampler.resample(item)
            return vocoder.received.last!.mel
        }
        let plain = try mel(item(), by: resampler)
        // The same for both parts goes without separating them.
        let quiet = try mel(item(breathiness: -40, voicing: 60), by: Hifisampler(vocoder: vocoder))
        #expect(zip(plain, quiet).allSatisfy { $1 <= $0 })
        #expect(plain != quiet)
        for changed in [item(gender: 30), item(tension: 60), item(breathiness: 50), item(voicing: 50)] {
            let other = try mel(changed, by: resampler)
            #expect(other != plain)
        }
        let split = item(voicing: 50)
        #expect(throws: Hifisampler.Failure.self) { try Hifisampler(vocoder: vocoder).resample(split) }
    }

    @Test func longNotes() throws {
        let f0 = (0..<700).map { Float(200 + 30 * sin(Double($0) * 0.3)) }
        let mel = [Float](repeating: 0, count: 700 * 128)
        let network = SineVocoder()
        let whole = try Vocoder(network: network, longestPiece: 700).waveform(mel: mel, f0: f0)
        #expect(network.received.count == 1)
        for longest in [50, 256, 699] {
            let network = SineVocoder()
            let pieces = try Vocoder(network: network, longestPiece: longest).waveform(mel: mel, f0: f0)
            let lengths = network.received.map(\.f0.count)
            #expect(lengths.count > 1 && lengths.max()! <= longest)
            #expect(pieces.count == whole.count)
            let difference = zip(whole, pieces).map { abs($0 - $1) }.max()!
            #expect(difference < 1e-3)
        }
    }

    @Test func brokenVocoder() {
        let item = item()
        for vocoder in [BrokenVocoder { .init(repeating: 0, count: $0 - 1) }, BrokenVocoder { .init(repeating: .nan, count: $0) }] {
            #expect(throws: Hifisampler.Failure.self) { try Hifisampler(vocoder: vocoder).resample(item) }
        }
    }

    /// Values that damaged files can have.
    @Test func absurdItems() {
        let resampler = Hifisampler(vocoder: SineVocoder(), separator: HarmonicSeparator(network: HalfMask()))
        var random = SystemRandomNumberGenerator()
        for i in 0..<400 {
            let values = [-1e300, -1e9, -5000, -1, 0, 1e-9, 1, 10, 200, 999, 1001, 1e5, 1e9, 1e300]
            func value(_ usual: Double) -> Double { Int.random(in: 0..<3, using: &random) == 0 ? values.randomElement(using: &random)! : usual }
            let item = item(samples: Array(Self.voice.prefix([0, 1, 127, 128, 255, 256, 1000, 20000, 44100][i % 9])),
                            offset: value(100), consonant: value(100), cutoff: value(-700), length: value(600),
                            bends: .init(repeating: [0, 1, -2_147_483_648, 2_147_483_647].randomElement(using: &random)!, count: [0, 1, 2, 3, 100][i % 5]),
                            bendInterval: [0.3, 5, 1e18].randomElement(using: &random)!, velocity: [0, 100, 200].randomElement(using: &random)!,
                            tension: i % 4 == 0 ? 100 : 0)
            if let audio = try? resampler.resample(item) {
                #expect(audio.allSatisfy { $0.isFinite }, "\(item.offset) \(item.consonant) \(item.cutoff) \(item.length) \(item.samples.count)")
            }
        }
    }
}

/// With the numbers of OpenUtau's own tests.
struct TensionTests {
    /// Of ciglet: harmonics 1 to 6.
    @Test(arguments: [
        (0.1, 200.0, [2.1462838965559116e-05, 4.1372420853606477e-05, 5.8367378674321058e-05, 7.1443952187086313e-05, 8.0072985547249308e-05, 8.4252064440908548e-05]),
        (0.3, 900.0, [4.0052117468257678e-05, 6.3365709440774587e-05, 6.4688690360984607e-05, 5.3066633120480138e-05, 4.2405998332871129e-05, 3.6168808541959246e-05]),
        (1.0, 200.0, [0.00090770573172980281, 0.00058330602970292102, 0.00029960559850256071, 0.00017872080504580573, 0.00013547967936391434, 9.784564604658546e-05]),
        (2.5, 900.0, [0.00049353258926189642, 6.5468397979630619e-05, 3.725343855019255e-05, 2.3331069011546356e-05, 1.3724089722283215e-05, 7.4064878849257145e-06]),
        (2.9, 200.0, [0.0021770118084563834, 0.00021096775106708122, 0.00011838993681375577, 7.7456842723368775e-05, 5.0657289590790522e-05, 3.1370662544881337e-05]),
    ]) func spectrum(rd: Double, f0: Double, expected: [Double]) {
        let spectrum = LFModel(rd: rd, period: 1 / f0).spectrum(at: (1...6).map { Double($0) * f0 })
        #expect(zip(spectrum, expected).allSatisfy { abs($0 / $1 - 1) < 1e-9 })
    }

    @Test(arguments: [(0.3, 220.0), (0.8, 150), (1.5, 300), (2.5, 180)]) func fit(rd: Double, f0: Double) {
        let shape = GlottalSource.shape(rd: rd, f0: f0, count: Int(8000 / f0))
        let amplitudes = shape.enumerated().map { 0.3 * $1 * GlottalSource.lipGain(Double($0 + 1) * f0) }
        #expect(abs(GlottalSource.fit(amplitudes, f0: f0) - rd) < 0.05)
    }

    @Test(arguments: [220.0, 440]) func harmonics(target: Double) {
        let shape = GlottalSource.shape(rd: 1, f0: 220, count: 40)
        let samples = (0..<44100).map { i -> Float in
            var sum = 0.0
            for k in shape.indices {
                let hz = 220 * Double(k + 1)
                sum += 0.05 * shape[k] * GlottalSource.lipGain(hz) * cos(2 * .pi * hz * Double(i) / 44100)
            }
            return Float(sum)
        }
        /// Of the middle half.
        func amplitude(_ samples: [Float], _ hz: Double) -> Double {
            var (re, im) = (0.0, 0.0)
            for i in 11025..<33075 {
                let angle = 2 * .pi * hz * Double(i) / 44100
                re += Double(samples[i]) * cos(angle)
                im += Double(samples[i]) * sin(angle)
            }
            return hypot(re, im)
        }
        func changed(_ tension: Double) -> [Float] {
            RdTension.apply(to: samples, f0: .init(repeating: 220, count: 175), tension: tension) { _ in target }
        }
        #expect(zip(samples, changed(0)).allSatisfy { abs($0 - $1) < 1e-5 })
        let tense = changed(100)
        let gains = GlottalSource.gains(rd: 1, tension: 100, f0: target)
        let harmonics = target == 220 ? [1, 3, 8, 15] : [1, 2, 5]
        for k in harmonics {
            let hz = target * Double(k)
            let ratio: Double = amplitude(tense, hz) / amplitude(samples, hz)
            #expect(abs(20 * log10(ratio / gains[k - 1])) < 1)
        }
    }
}
