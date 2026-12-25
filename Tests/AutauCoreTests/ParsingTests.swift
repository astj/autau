import AutauTestKit
import Foundation
import Testing
@testable import AutauCore

struct TextDecodingTests {
    @Test func shiftJISIncludesWindowsExtensions() {
        let bytes: [UInt8] = [0x82, 0xA0, 0x20, 0x81, 0x60, 0x87, 0x40]
        #expect(TextDecoding.decode(Data(bytes), as: .shiftJIS).hasPrefix("あ "))
        #expect(TextDecoding.decode(Data(bytes), as: .shiftJIS).hasSuffix("①"))
    }

    @Test func aBrokenByteLosesOnlyItself() {
        let bytes: [UInt8] = [0x82, 0xA0, 0xFF, 0x0A, 0x82, 0xA2]
        #expect(TextDecoding.decode(Data(bytes), as: .shiftJIS).iniLines == ["あ\u{FFFD}", "い"])
    }

    @Test func byteOrderMarkWins() {
        #expect(TextDecoding.decode(Data([0xEF, 0xBB, 0xBF] + "あ".utf8), as: .shiftJIS) == "あ")
        #expect(TextDecoding.decode(Data([0xFF, 0xFE, 0x42, 0x30]), as: .shiftJIS) == "あ")
    }

    @Test func linesBreakAtAnyNewline() {
        #expect("a\r\nb\nc\rd\r\n".iniLines == ["a", "b", "c", "d"])
        #expect("a\n\r\nb".iniLines == ["a", "", "b"])
    }

    @Test(arguments: [("12", 12), (" -3.5 ", -3.5), ("", 0), ("1e2", 100), ("+5", 5), (".5", 0.5), ("5.", 5)] as [(String, Double)])
    func numbers(_ text: String, _ value: Double) {
        #expect(parseNumber(text) == value)
    }

    @Test(arguments: ["x", "1,5", "nan", "0x10", "inf"]) func notNumbers(_ text: String) {
        #expect(parseNumber(text) == nil)
    }
}

struct USTTests {
    @Test func flags() {
        let flags = UST.parseFlags("g-5B30Y0Nt+7H")
        #expect(flags.map(\.key) == ["g", "B", "Y", "N", "t", "H"])
        #expect(flags.map(\.value) == [-5, 30, 0, 0, 7, 0])
    }

    @Test func brokenSongTempoIsTakenFromTheNotes() throws {
        let score = try UST.parse("[#SETTING]\nTempo=500000\n[#0000]\nLength=480\nLyric=あ\nNoteNum=60\nTempo=150\n[#TRACKEND]")
        #expect(score.tempos == [TempoChange(position: 0, bpm: 150)])
    }

    @Test func pluginNeighborsAreNotNotes() throws {
        let score = try UST.parse("[#PREV]\nLength=480\nLyric=あ\nNoteNum=60\n[#0003]\nLength=240\nLyric=い\nNoteNum=62\n[#NEXT]\nLength=480\nLyric=う\nNoteNum=60")
        #expect(score.notes.map(\.lyric) == ["い"])
    }

    @Test func otherFilesAreRefused() {
        #expect(throws: USTError.notUST) { try UST.parse(Data("hello".utf8)) }
        #expect(throws: USTError.notUST) { try UST.parse(Data()) }
    }

    @Test func nonsenseDoesNotCrash() throws {
        let score = try UST.parse("""
            [#0000]
            no equals sign
            Length=99999999999999999999
            NoteNum=x
            Lyric=
            PBS=;
            PBW=,,
            PBY=a
            PBM=zz,q,,,,,
            VBR=x,-5,9999
            Flags=--5+
            Tempo=-1
            [#0001]
            Length=-480
            Lyric=あ
            Velocity=-1e30
            """)
        #expect(score.notes.count == 2)
    }

    @Test func scoreSurvivesCoding() throws {
        let score = try UST.parse(try #require(SampleSongs.all.first { $0.name == "expressive" }).data)
        #expect(try JSONDecoder().decode(Score.self, from: JSONEncoder().encode(score)) == score)
    }
}

struct TimeAxisTests {
    @Test func tempoChanges() {
        let axis = TimeAxis(tempos: [.init(position: 0, bpm: 120), .init(position: 960, bpm: 60), .init(position: 1440, bpm: 0)])
        #expect(abs(axis.milliseconds(atTick: 480) - 500) < 1e-9)
        #expect(abs(axis.milliseconds(atTick: 960) - 1000) < 1e-9)
        #expect(abs(axis.milliseconds(atTick: 1920) - 3000) < 1e-9)
        #expect(abs(axis.milliseconds(atTick: -48) - -50) < 1e-9)
        for tick in stride(from: -100, to: 3000, by: 7) {
            #expect(axis.tick(atMilliseconds: axis.milliseconds(atTick: tick)) == tick)
        }
    }
}

struct WaveFileTests {
    @Test func loudSongsAreTurnedDown() {
        let quiet = WaveFile(samples: [0.5, -1]).withoutClipping()
        #expect(quiet.file.samples == [0.5, -1] && quiet.reduction == 0)
        let loud = WaveFile(samples: [0.5, -2, .nan], sampleRate: 48000).withoutClipping()
        #expect(loud.file.samples[..<2] == [0.25, -1] && loud.file.sampleRate == 48000)
        #expect(abs(loud.reduction - 6.02) < 0.01)
        #expect(WaveFile(samples: []).withoutClipping().reduction == 0)
    }

    @Test(arguments: [WaveFile.SampleFormat.int16, .float32]) func roundTrip(_ format: WaveFile.SampleFormat) throws {
        let samples = (0..<1000).map { sin(Float($0) * 0.1) * 0.9 }
        let file = try WaveFile(WaveFile(samples: samples, sampleRate: 48000).data(as: format))
        #expect(file.sampleRate == 48000)
        #expect(file.samples.count == samples.count)
        #expect(zip(file.samples, samples).allSatisfy { abs($0 - $1) < 1e-4 })
    }

    /// Stereo 24 bit in the extensible format, behind a chunk of odd size, with a data size that is too large.
    @Test func unusualLayout() throws {
        func le(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        var bytes: [UInt8] = Array("RIFF".utf8) + le(0, 4) + Array("WAVE".utf8)
        bytes += Array("LIST".utf8) + le(3, 4) + [1, 2, 3, 0]
        bytes += Array("fmt ".utf8) + le(40, 4) + le(0xFFFE, 2) + le(2, 2) + le(44100, 4) + le(264600, 4) + le(6, 2) + le(24, 2)
        bytes += le(22, 2) + le(24, 2) + le(3, 4) + le(1, 2) + [UInt8](repeating: 0, count: 14)
        bytes += Array("data".utf8) + le(9999, 4) + le(0x400000, 3) + le(0, 3) + le(-0x800000, 3) + le(0, 3)
        #expect(try WaveFile(Data(bytes)).samples == [0.5, -1])
    }

    @Test func damagedFilesAreRefused() {
        let good = [UInt8](WaveFile(samples: [0, 1]).data())
        for length in 0..<44 {
            #expect(throws: WaveFileError.self) { try WaveFile(Data(good.prefix(length))) }
        }
        #expect(throws: WaveFileError.unsupportedFormat(tag: 85, bits: 16)) {
            var bytes = good
            bytes[20] = 85
            return try WaveFile(Data(bytes))
        }
    }

    @Test func resamplingKeepsTheTone() {
        let tone = { (rate: Double) in (0..<Int(rate / 10)).map { Float(sin(2 * .pi * 1000 * Double($0) / rate)) } }
        for rate in [22050.0, 48000, 96000] {
            let result = WaveFile(samples: tone(rate), sampleRate: Int(rate)).resampled(to: 44100).samples
            #expect(abs(result.count - 4410) <= 1)
            #expect(zip(result, tone(44100)).dropFirst(200).dropLast(200).allSatisfy { abs($0 - $1) < 0.01 })
        }
    }
}
