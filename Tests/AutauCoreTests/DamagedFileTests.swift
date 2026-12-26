import AutauTestKit
import Foundation
import Testing
@testable import AutauCore

/// Files come from anywhere, and a crash takes the host and its project along. Damaged ones may sound wrong or fail,
/// but nothing more.
struct DamagedFileTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("autau-\(UUID().uuidString)")
    private static let oto = "a.wav=a,10,50,-250,40,20\na.wav=b,20,60,0,30,10\n"
    private static let ust = """
        [#SETTING]
        Tempo=120
        Flags=P86
        [#0000]
        Length=240
        Lyric=a
        NoteNum=60
        PreUtterance=
        Flags=t5P50
        [#0001]
        Length=240
        Lyric=b
        NoteNum=62
        Intensity=90
        Velocity=120
        Tempo=130
        PBS=-40;0
        PBW=40,30
        PBY=5,0
        VBR=65,180,35,20,20,0,0
        [#0002]
        Delta=240
        Duration=200
        Length=240
        Lyric=a
        NoteNum=55
        """
    private static let samples = (0..<13230).map { i in Float(0.3 * sin(2 * .pi * 220 * Double(i) / 44100)) }
    private static let wav = WaveFile(samples: samples).data()
    private static let frq: Data = {
        var data = Data("FREQ0003".utf8)
        withUnsafeBytes(of: Int32(256).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: 220.0) { data.append(contentsOf: $0) }
        data.append(Data(count: 16))
        withUnsafeBytes(of: Int32(52).littleEndian) { data.append(contentsOf: $0) }
        for _ in 0..<52 { withUnsafeBytes(of: (220.0, 0.3)) { data.append(contentsOf: $0) } }
        return data
    }()

    /// Each reads and stretches samples in its own way.
    private static let engines: [Renderer.Engine] = [
        .worldlineR, .worldlineR11(HarmonicSeparator(network: EvenMask(real: 0.8))),
        .classic(wavtool: .convergence), .classic(wavtool: .coalesce), .classic(resampler: SilentResampler()),
    ]

    private func problems(oto: String = oto, ust: String = ust, wav: Data = wav, frq: Data? = nil,
                          engine: Renderer.Engine = .worldlineR) throws -> [RenderProblem] {
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(oto.utf8).write(to: directory.appendingPathComponent("oto.ini"))
        try wav.write(to: directory.appendingPathComponent("a.wav"))
        try frq?.write(to: directory.appendingPathComponent("a_wav.frq"))
        let score = try UST.parse(Data(ust.utf8))
        _ = try JSONEncoder().encode(score)
        let renderer = Renderer(voicebank: try Voicebank(directory: directory), engine: engine)
        let (phrases, problems) = renderer.phrases(of: score)
        for phrase in phrases {
            let rendered = try renderer.render(phrase)
            #expect(rendered.samples.allSatisfy { $0.isFinite })
        }
        return problems
    }

    @Test func classicCutoffPastEnd() throws {
        #expect(throws: RenderError.self) {
            try problems(oto: "a.wav=a,10,50,-310,40,20", engine: .classic)
        }
    }

    @Test func undamaged() throws {
        for engine in Self.engines {
            #expect(try problems(engine: engine).isEmpty)
            #expect(try problems(frq: Self.frq, engine: engine).isEmpty)
        }
    }

    @Test(arguments: [0, 1, 100, 219, 220, 221, 440, 441, 442, 882, 1000], engines.indices) func shortSamples(count: Int, engine: Int) throws {
        do {
            _ = try problems(wav: WaveFile(samples: Array(Self.samples.prefix(count))).data(), engine: Self.engines[engine])
        } catch let error as RenderError {
            let failure = error.underlying as? PhraseSynthesizer.Failure
            #expect(failure == .emptyRange || failure == .cutoffExceedsDuration)
        }
    }

    @Test func missingComma() throws {
        #expect(try problems(oto: "a.wav=a,10,1201234567,0,50,20\na.wav=b,20,60,0,30,1e9\n").isEmpty)
        #expect(try problems(oto: "a.wav=a,10,50,0,1e9,20\na.wav=b,20,60,0,1e9,-1e9\n").isEmpty)
    }

    /// The entries that WORLDLINE makes something of, even though they ask for ages.
    @Test func agesOfConsonants() throws {
        for engine in [Renderer.Engine.classic, .classic(resampler: SilentResampler())] {
            for entry in ["10,1201234567,0,50,20", "10,1e300,0,1e300,1e300", "1e300,50,0,-1e300,0"] {
                do {
                    _ = try problems(oto: "a.wav=a,\(entry)\na.wav=b,20,60,0,30,10\n", engine: engine)
                } catch is RenderError {}
            }
        }
    }

    private final class SilentResampler: Resampler {
        func resample(_ item: ResamplerItem) -> [Float] {
            #expect(item.bends.count < 1 << 22)
            return .init(repeating: 0, count: Int(item.length * 44.1))
        }
    }

    @Test func absurdSongs() throws {
        #expect(try problems(ust: "[#SETTING]\nTempo=1e-16\n[#0000]\nLength=480\nLyric=a").isEmpty)
        #expect(try problems(ust: "[#0000]\nLength=2000000000\nLyric=a") == [RenderProblem(noteIndex: 0, kind: .tooLong)])
        #expect(try problems(ust: "[#0000]\nLength=2000000000\nLyric=R\n[#0001]\nLength=480\nLyric=a") == [RenderProblem(noteIndex: 0, kind: .tooLong)])
        #expect(try problems(ust: "[#SETTING]\nFlags=P9223372036854775807\n[#0000]\nLength=480\nLyric=a\nFlags=t999999999999999999").isEmpty)
        #expect(try UST.parse(Data("[#SETTING]\nFlags=P200".utf8)).defaultExpressions == [.normalize: 100])
    }

    @Test(arguments: [0, 1, 999, 400_001, 4_294_967_295]) func absurdSampleRates(rate: Int) {
        var wav = Self.wav
        withUnsafeBytes(of: UInt32(rate).littleEndian) { wav.replaceSubrange(24..<28, with: $0) }
        #expect(throws: (any Error).self) { try problems(wav: wav) }
    }

    /// Many kinds of damage, the same ones each time. AUTAU_DAMAGE sets how many.
    @Test(arguments: 0..<4) func anything(seed: Int) throws {
        var random = Random(state: UInt64(seed + 1))
        let count = ProcessInfo.processInfo.environment["AUTAU_DAMAGE"].flatMap(Int.init) ?? 50
        for i in 0..<count {
            let which = Int.random(in: 0..<4, using: &random)
            _ = try? problems(oto: which == 0 ? damage(Self.oto, &random) : Self.oto, ust: which == 1 ? damage(Self.ust, &random) : Self.ust,
                              wav: which == 2 ? damage(Self.wav, header: 44, &random) : Self.wav,
                              frq: which == 3 ? damage(Self.frq, header: 40, &random) : nil, engine: Self.engines[i % Self.engines.count])
        }
    }

    @Test func damagedMIDI() {
        var random = Random(state: 1)
        for _ in 0..<2000 {
            for score in (try? MIDIFile.parse(damage(MIDITests.song, header: 30, &random))) ?? [] {
                #expect(score.notes.allSatisfy { $0.duration > 0 })
            }
        }
    }

    @Test func damagedUSTX() {
        var random = Random(state: 3)
        let count = ProcessInfo.processInfo.environment["AUTAU_DAMAGE"].flatMap(Int.init) ?? 40
        let renderer = Renderer(voicebank: TestData.voicebank)
        for i in 0..<count * 50 {
            let data = i % 2 == 0 ? Data(damage(USTXTests.sample, &random).utf8) : damage(Data(USTXTests.sample.utf8), header: 200, &random)
            for score in (try? USTX.parse(data))?.parts ?? [] {
                #expect((try? JSONEncoder().encode(score)) != nil)
                #expect(score.notes.allSatisfy { $0.pitchPoints.count > 1 })
                _ = renderer.phrases(of: score)
            }
        }
    }

    @Test func damagedZip() {
        var random = Random(state: 2)
        let count = ProcessInfo.processInfo.environment["AUTAU_DAMAGE"].flatMap(Int.init) ?? 40
        for _ in 0..<count * 50 {
            guard let archive = try? ZipArchive(damage(ZipTests.sample, header: 30, &random)) else { continue }
            for entry in archive.entries { _ = try? archive.contents(of: entry) }
        }
    }

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let numbers = ["", "0", "-1", "1e-16", "1e39", "-1e39", "1e308", "nan", "inf", "99999999999999999999", "-99999999999999999999",
                                  "9223372036854775807", "2147483647", "-2147483648", "100000", "-100000", "0.001", "１２", "1,2,3", ";;", "\0"]

    /// Puts something else in the place of a few numbers.
    private func damage(_ text: String, _ random: inout Random) -> String {
        var text = text
        for _ in 0..<Int.random(in: 1...3, using: &random) {
            let ranges = text.ranges(of: /-?[0-9.]+/)
            guard let range = ranges.randomElement(using: &random) else { break }
            text.replaceSubrange(range, with: Self.numbers.randomElement(using: &random)!)
        }
        return text
    }

    /// Overwrites a few bytes, half of them in the header, or cuts the file off.
    private func damage(_ data: Data, header: Int, _ random: inout Random) -> Data {
        var data = data
        for _ in 0..<Int.random(in: 1...4, using: &random) {
            let index = Int.random(in: 0..<(Bool.random(using: &random) ? header : data.count), using: &random)
            data[index] = [0, 0xFF, 0x7F, 0x80, UInt8.random(in: 0...255, using: &random)].randomElement(using: &random)!
        }
        return Int.random(in: 0..<5, using: &random) == 0 ? data.prefix(Int.random(in: 0..<data.count, using: &random)) : data
    }
}
