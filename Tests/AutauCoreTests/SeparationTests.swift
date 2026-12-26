import AutauTestKit
import Foundation
import Testing
@testable import AutauCore

/// Stands in for the network of hnsep: the same mask everywhere.
final class EvenMask: SeparationNetwork, @unchecked Sendable {
    let real: Float
    let imaginary: Float
    private let lock = NSLock()
    private var frames: [Int] = []
    private var isRunning = false
    /// How many frames it was given each time.
    var lengths: [Int] { lock.withLock { frames } }

    init(real: Float, imaginary: Float = 0) {
        self.real = real
        self.imaginary = imaginary
    }

    func mask(for spectrum: [Float], frames: Int) throws -> [Float] {
        lock.withLock {
            #expect(!isRunning, "one at a time")
            isRunning = true
            self.frames.append(frames)
        }
        defer { lock.withLock { isRunning = false } }
        #expect(spectrum.count == 2 * HarmonicSeparator.bins * frames && frames % 32 == 0)
        let half = [Float](repeating: real, count: spectrum.count / 2)
        return half + [Float](repeating: imaginary, count: spectrum.count / 2)
    }
}

private struct BrokenNetwork: SeparationNetwork {
    var result: [Float]
    func mask(for spectrum: [Float], frames: Int) throws -> [Float] { result.isEmpty ? spectrum.map { _ in .nan } : result }
}

struct SeparationTests {
    private static let voice = (0..<400_000).map { (i: Int) -> Float in
        let tone: Double = 0.3 * sin(2 * .pi * 220 * Double(i) / 44100)
        let noise: Double = 0.1 * sin(Double(i * i % 1009))
        return Float(tone + noise)
    }

    private func difference(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }

    @Test func transform() {
        let transform = FourierTransform(count: 16)
        let real = (0..<16).map { Double($0 * $0 % 7) }, imaginary = (0..<16).map { Double($0 * 5 % 11) }
        var (re, im) = (real, imaginary)
        transform.forward(&re, &im)
        for k in 0..<16 {
            var sum = (0.0, 0.0)
            for i in 0..<16 {
                let angle: Double = 2 * .pi * Double(i * k) / 16
                let (c, s) = (cos(angle), sin(angle))
                sum.0 += real[i] * c + imaginary[i] * s
                sum.1 += imaginary[i] * c - real[i] * s
            }
            #expect(abs(re[k] - sum.0) < 1e-9 && abs(im[k] - sum.1) < 1e-9)
        }
        transform.inverse(&re, &im)
        #expect(zip(re + im, real + imaginary).allSatisfy { abs($0 - $1) < 1e-12 })
    }

    /// Around where another frame, another step of the network and another piece begin.
    @Test(arguments: [0, 1, 511, 512, 513, 15871, 15872, 15873, 16384, 278_015, 278_016, 278_017, 300_000, 400_000])
    func lengthStays(count: Int) throws {
        let samples = Array(Self.voice.prefix(count))
        let network = EvenMask(real: 1)
        let result = try HarmonicSeparator(network: network).harmonic(of: samples)
        #expect(result.count == count)
        #expect(difference(result, samples) < 1e-6)
        #expect(network.lengths.allSatisfy { $0 <= 544 })
    }

    @Test func maskIsComplex() throws {
        let samples = Array(Self.voice.prefix(50_000))
        let half = try HarmonicSeparator(network: EvenMask(real: 0.5)).harmonic(of: samples)
        #expect(difference(half, samples.map { $0 / 2 }) < 1e-6)
        // A quarter turn, which takes a sine to a cosine.
        let sine = (0..<50_000).map { Float(sin(2 * .pi * 441 * Double($0) / 44100)) }
        let turned = try HarmonicSeparator(network: EvenMask(real: 0, imaginary: 1)).harmonic(of: sine)
        for i in 10_000..<40_000 { #expect(abs(turned[i] - Float(cos(2 * .pi * 441 * Double(i) / 44100))) < 1e-3) }
    }

    @Test func brokenNetworks() {
        for result: [Float] in [[], [1, 2, 3]] {
            #expect(throws: HarmonicSeparator.Failure.badMask) {
                try HarmonicSeparator(network: BrokenNetwork(result: result)).harmonic(of: [0, 1, 0])
            }
        }
    }
}

/// How much memory a process has left, to be changed by a test.
private final class Memory: @unchecked Sendable {
    var bytes: Int?
    init(_ bytes: Int?) { self.bytes = bytes }
}

struct SeparationStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("autau-store-\(UUID().uuidString)")
    private static let voice = (0..<1000).map { Float(sin(Double($0) / 10)) }

    private var files: [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    /// The harmonic part, and whether the network was asked for it.
    private func find(_ samples: [Float], limit: Int = 1 << 20) throws -> (result: [Float], isNew: Bool) {
        let network = EvenMask(real: 0.5)
        let result = try HarmonicSeparator(network: network, store: SeparationStore(folder: folder, limit: limit)).harmonic(of: samples)
        return (result, !network.lengths.isEmpty)
    }

    @Test func keepsResults() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try find(Self.voice), second = try find(Self.voice)
        #expect(first.isNew && !second.isNew)
        #expect(first.result == second.result)
        var other = Self.voice
        other[500] += 0.001
        #expect(try find(other).isNew)
        #expect(try find([]).result.isEmpty && !find([]).isNew)
    }

    @Test func damagedFilesAreMadeAgain() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let expected = try find(Self.voice).result
        let file = try #require(files.first)
        let whole = try Data(contentsOf: file)
        var changed = whole
        changed[2001] ^= 0x40
        for damaged in [Data(), whole.dropLast(), whole + [0], changed, Data(repeating: 0xFF, count: whole.count)] {
            try damaged.write(to: file)
            let again = try find(Self.voice)
            #expect(again.isNew && again.result == expected)
            #expect(try Data(contentsOf: file) == whole)
        }
    }

    /// With little of it the pieces are shorter, and what comes of them is only used until there is something better.
    @Test func fitsTheMemory() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let network = EvenMask(real: 0.5), memory = Memory(260 << 20)
        let separator = HarmonicSeparator(network: network, store: SeparationStore(folder: folder)) { memory.bytes }
        let samples = (0..<250_000).map { Float(sin(Double($0) / 10)) }
        let short = try separator.harmonic(of: samples)
        #expect(short.count == samples.count && zip(short, samples).allSatisfy { abs($0 - $1 / 2) < 1e-6 })
        let pieces = network.lengths
        #expect(pieces.count > 1 && pieces.allSatisfy { $0 <= 160 })
        _ = try separator.harmonic(of: samples)
        #expect(network.lengths == pieces)
        memory.bytes = nil
        _ = try separator.harmonic(of: samples)
        #expect(network.lengths == pieces + [512])
        // Now that it is there, no memory is needed.
        memory.bytes = 0
        _ = try separator.harmonic(of: samples)
        #expect(network.lengths == pieces + [512])
        #expect(throws: HarmonicSeparator.Failure.notEnoughMemory) { try separator.harmonic(of: samples.reversed()) }
    }

    @Test func dropsTheOldest() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let songs = (0..<3).map { i in Self.voice.map { $0 / Float(i + 2) } }
        // Each takes 4008 bytes.
        for (age, song) in zip([10.0, 20], songs) {
            let known = Set(files.map(\.lastPathComponent))
            _ = try find(song, limit: 9000)
            let new = try #require(files.first { !known.contains($0.lastPathComponent) })
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: new.path)
        }
        _ = try find(songs[2], limit: 9000)
        #expect(files.count == 2)
        #expect(try !find(songs[0]).isNew && !find(songs[2]).isNew && find(songs[1]).isNew)
    }

    /// A folder that cannot be written to only means that nothing is kept.
    @Test func worksWithoutAFolder() throws {
        try Data().write(to: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try find(Self.voice).result.count == 1000)
    }
}

/// WORLDLINE-R1.1 without its network. ReferenceTests compares the real thing.
struct R11Tests {
    private let score = Score(notes: [Note(position: 960, duration: 480, tone: 57, lyric: "さ"), Note(position: 1440, duration: 480, tone: 60, lyric: "あ")])
    private let voicebank = TestData.voicebank

    private func power(_ samples: [Float]) -> Double { samples.reduce(0) { $0 + Double($1) * Double($1) } / Double(samples.count) }

    @Test func soundsLikeR() throws {
        let r = try Renderer(voicebank: voicebank).render(score).audio
        for share: Float in [1, 0.9] {
            let r11 = try Renderer(voicebank: voicebank, engine: .worldlineR11(HarmonicSeparator(network: EvenMask(real: share)))).render(score).audio
            #expect(r11 != r)
            #expect(abs(r11.count - r.count) < 1000)
            #expect(abs(10 * log10(power(r11) / power(r))) < 3)
        }
    }

    @Test func rendersTheSameEachTime() throws {
        let first = try Renderer(voicebank: voicebank, engine: .worldlineR11(HarmonicSeparator(network: EvenMask(real: 0.8)))).render(score).audio
        let second = try Renderer(voicebank: voicebank, engine: .worldlineR11(HarmonicSeparator(network: EvenMask(real: 0.8)))).render(score).audio
        #expect(first == second)
    }

    @Test func separatesEachFileOnce() throws {
        /// How many pieces went through the network for that many phrases with one file, rendered at the same time.
        func pieces(phrases: Int) throws -> Int {
            let network = EvenMask(real: 0.8)
            let renderer = Renderer(voicebank: voicebank, engine: .worldlineR11(HarmonicSeparator(network: network)))
            let score = Score(notes: (0..<phrases).map { Note(position: $0 * 960, duration: 480, tone: 57, lyric: "あ") })
            #expect(renderer.phrases(of: score).phrases.count == phrases)
            _ = try renderer.render(score)
            return network.lengths.count
        }
        let once = try pieces(phrases: 1)
        #expect(once > 0)
        #expect(try pieces(phrases: 8) == once)
    }

    @Test func voiceParametersWork() throws {
        let renderer = Renderer(voicebank: voicebank, engine: .worldlineR11(HarmonicSeparator(network: EvenMask(real: 0.8))))
        let usual = try renderer.render(score).audio
        for expression in [NoteExpression.gender, .breath, .modulation] {
            var other = score
            other.defaultExpressions[expression] = 80
            let audio = try renderer.render(other).audio
            #expect(audio != usual && audio.allSatisfy { $0.isFinite && abs($0) < 2 })
        }
    }

    /// The same number in every process, or a song would sound a little different each time it is opened.
    @Test func seedsStay() throws {
        let renderer = Renderer(voicebank: voicebank, engine: .worldlineR11(HarmonicSeparator(network: EvenMask(real: 1))))
        func seed(_ score: Score) throws -> UInt64 { try #require(renderer.phrases(of: score).phrases.first).seed }
        #expect(try seed(score) == 8_370_531_816_828_501_824)
        var later = score
        for i in later.notes.indices { later.notes[i].position += 1920 }
        #expect(try seed(later) == seed(score))
        var phrase = try #require(renderer.phrases(of: score).phrases.first)
        phrase.segments[1].position = 234.375
        let there = phrase.seed
        for position in [234.375 + 1e-10, 234.375 - 1e-10] {
            phrase.segments[1].position = position
            #expect(phrase.seed == there)
        }
        var other = score
        other.notes[1].tone += 1
        #expect(try seed(other) != seed(score))
    }

    @Test func longPhrasesAreLeftOut() {
        let long = Score(notes: [Note(position: 0, duration: 480 * 2 * 180, tone: 57, lyric: "あ")])
        #expect(Renderer(voicebank: voicebank).phrases(of: long).problems.isEmpty)
        let renderer = Renderer(voicebank: voicebank, engine: .worldlineR11(HarmonicSeparator(network: EvenMask(real: 1))))
        #expect(renderer.phrases(of: long).problems == [RenderProblem(noteIndex: 0, kind: .tooLong)])
    }
}
