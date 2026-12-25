import Foundation
import Testing
@testable import AutauCore

struct PitchDeviationTests {
    private typealias Point = PitchDeviation.Point

    @Test func samples() {
        let curve = PitchDeviation([Point(tick: 100, cents: 0), Point(tick: 110, cents: 100), Point(tick: 130, cents: -50), Point(tick: 140, cents: 0)])
        #expect([90, 100, 105, 110, 120, 130, 140, 150].map(curve.value) == [0, 0, 50, 100, 25, -50, 0, 0])
        #expect(curve.values(from: 98, count: 12) == (0..<12).map { curve.value(at: 98 + $0 * 5) })
        #expect(PitchDeviation().values(from: 0, count: 3) == [0, 0, 0])
    }

    @Test func takesWhatFilesSay() {
        #expect(PitchDeviation([Point(tick: 5, cents: 0), Point(tick: 10, cents: 0)]).isEmpty)
        let curve = PitchDeviation([Point(tick: 20, cents: 9999), Point(tick: 10, cents: 30), Point(tick: 20, cents: 40)])
        // Nothing just outside.
        #expect([9, 10, 15, 20, 21].map(curve.value) == [0, 30, 35, 40, 0])
        let far = PitchDeviation([Point(tick: .max, cents: .max), Point(tick: .max - 1, cents: 7), Point(tick: .min, cents: .min)])
        #expect(far.points.map(\.cents) == [0, -1200, 7, 0])
        _ = far.values(from: 0, count: 10)
    }

    @Test func drawing() {
        var curve = PitchDeviation()
        curve.replace(from: 100, with: [10, 20, 30, 40, 50])
        #expect(curve.points == [Point(tick: 95, cents: 0), Point(tick: 120, cents: 50), Point(tick: 125, cents: 0)])
        let old = curve
        curve.replace(from: 110, with: [-100])
        #expect([100, 105, 110, 115, 120].map(curve.value) == [10, 20, -100, 40, 50])
        curve.replace(from: 95, with: [Int](repeating: 0, count: 6))
        #expect(curve.isEmpty)
        // What is far from it stays.
        var both = old
        both.replace(from: 1000, with: [5000])
        #expect(both.value(at: 1000) == 1200)
        #expect((0..<160).allSatisfy { both.value(at: $0) == old.value(at: $0) })
        // A long stroke keeps its shape with fewer points.
        let wave = (0..<2000).map { Int((sin(Double($0) / 40) * 300).rounded()) }
        both.replace(from: 2000, with: wave)
        #expect(zip(both.values(from: 2000, count: wave.count), wave).allSatisfy { abs($0 - $1) <= 2 })
        #expect(both.points.count < 700)
    }

    @Test func isSungAndShown() throws {
        var score = Score(notes: [Note(position: 480, duration: 480, tone: 60, lyric: "あ"), Note(position: 960, duration: 480, tone: 62, lyric: "い")])
        let plain = try #require(PitchLine.lines(of: score).first)
        score.pitchDeviation.replace(from: 700, with: [Int](repeating: 150, count: 20))
        let line = try #require(PitchLine.lines(of: score).first)
        #expect([line].tone(at: 740) == 61.5)
        #expect([line].tone(at: 600) == [plain].tone(at: 600))
        #expect([line].tone(at: 0) == line.tones.first && [line].tone(at: 5000) == 62)
        #expect([PitchLine]().tone(at: 0) == nil)

        func f0(_ score: Score) throws -> [Double] {
            try #require(Phrase.build(score: score, voicebank: TestData.voicebank, phonemizer: LyricPhonemizer()).phrases.first).f0
        }
        var usual = score
        usual.pitchDeviation = PitchDeviation()
        let ratios = zip(try f0(score), try f0(usual)).map { log2($0 / $1) * 1200 }
        #expect(abs(ratios.max()! - 150) < 0.01 && ratios.min()! > -0.01)
    }

    @Test func isSaved() throws {
        var score = Score(notes: [Note(position: 0, duration: 480, tone: 60, lyric: "あ")])
        score.pitchDeviation.replace(from: 100, with: [50, 60, 20])
        let data = try JSONEncoder().encode(score)
        #expect(try JSONDecoder().decode(Score.self, from: data) == score)
        // As it was saved before there was any.
        var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["pitchDeviation"] = nil
        let old = try JSONDecoder().decode(Score.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(old.notes == score.notes && old.pitchDeviation.isEmpty)
    }
}

struct PitchPointTests {
    private let axis = TimeAxis(tempos: [TempoChange(position: 0, bpm: 125)])
    /// A tick is a millisecond.
    private var score = Score(tempos: [TempoChange(position: 0, bpm: 125)], notes: [
        Note(position: 0, duration: 480, tone: 60, lyric: "あ"), Note(position: 480, duration: 480, tone: 64, lyric: "い"),
        Note(position: 600, duration: 480, tone: 64, lyric: "う"),
    ])

    @Test func places() {
        let places = score.pitchPointPlaces(timeAxis: axis)
        #expect(places[0].map(\.tick) == [-40, 40] && places[0].map(\.tone) == [60, 60])
        #expect(places[1].map(\.tick) == [440, 520] && places[1].map(\.tone) == [60, 64])
        #expect(places[2].isEmpty)
    }

    @Test mutating func moves() {
        score.movePitchPoint(0, ofNoteAt: 1, toTick: 400, tone: 70, timeAxis: axis)
        score.movePitchPoint(1, ofNoteAt: 1, toTick: 700, tone: 70, timeAxis: axis)
        // The ends keep their tones.
        #expect(score.pitchPointPlaces(timeAxis: axis)[1].map(\.tone) == [60, 64])
        #expect(score.pitchPointPlaces(timeAxis: axis)[1].map(\.tick) == [400, 700])
        #expect(score.insertPitchPoint(ofNoteAt: 1, tick: 500, tone: 66.5, timeAxis: axis) == 1)
        #expect(score.insertPitchPoint(ofNoteAt: 1, tick: 300, tone: 66.5, timeAxis: axis) == nil)
        #expect(score.insertPitchPoint(ofNoteAt: 1, tick: 800, tone: 66.5, timeAxis: axis) == nil)
        score.movePitchPoint(1, ofNoteAt: 1, toTick: 900, tone: 65, timeAxis: axis)
        #expect(score.pitchPointPlaces(timeAxis: axis)[1].map(\.tick) == [400, 700, 700])
        #expect(score.pitchPointPlaces(timeAxis: axis)[1].map(\.tone) == [60, 65, 64])
        score.notes[1].snapsFirstPitchPoint = false
        score.movePitchPoint(0, ofNoteAt: 1, toTick: 400, tone: 58, timeAxis: axis)
        #expect(score.pitchPointPlaces(timeAxis: axis)[1][0].tone == 58)
        score.removePitchPoint(0, ofNoteAt: 1)
        score.removePitchPoint(2, ofNoteAt: 1)
        #expect(score.notes[1].pitchPoints.count == 3)
        score.removePitchPoint(1, ofNoteAt: 1)
        #expect(score.notes[1].pitchPoints.count == 2)
        score.resetPitchPoints(ofNotesAt: [1, 9])
        #expect(score.notes[1].pitchPoints == PitchPoint.defaults && score.notes[1].snapsFirstPitchPoint)
    }
}
