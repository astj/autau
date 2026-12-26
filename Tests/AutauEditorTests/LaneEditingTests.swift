import AutauCore
import Foundation
import Testing
@testable import AutauEditor

struct LaneEditingTests {
    /// A tick is a millisecond, and half a point.
    private let layout = LaneLayout(roll: PianoRollLayout(pointsPerQuarter: 240, rowHeight: 20), height: 100,
                                    timeAxis: TimeAxis(tempos: [TempoChange(position: 0, bpm: 125)]))
    private let content = EditorContent(score: Score(tempos: [TempoChange(position: 0, bpm: 125)], notes: [
        Note(position: 480, duration: 480, tone: 60, lyric: "か"),
        Note(position: 960, duration: 480, tone: 62, lyric: "さ", phonemeChanges: [PhonemeChange(index: 0, alias: "a さ", offset: 5, preutter: 10)]),
        Note(position: 1920, duration: 480, tone: 64, lyric: "た"),
    ]))
    private let places = [
        place(note: 0, "か", from: 480, to: 965, preutter: 60, overlap: 20),
        place(note: 1, "a さ", from: 965, to: 1440, preutter: 120, overlap: 50),
        place(note: 2, "た", from: 1920, to: 2400, preutter: 100, overlap: 40),
    ]
    private let oddPoints = [CGPoint(x: -5000, y: -5000), CGPoint(x: 1e300, y: 1e300), CGPoint(x: -1e300, y: 0), CGPoint(x: CGFloat.infinity, y: 5),
                             CGPoint(x: CGFloat.nan, y: CGFloat.nan)]

    private static func place(note: Int, _ alias: String, from: Int, to: Int, preutter: Double, overlap: Double) -> PhonemePlace {
        let start = Float(-preutter), length = Float(to - from)
        return PhonemePlace(noteIndex: note, alias: alias, position: from, duration: to - from, positionMs: Double(from), endMs: Double(to),
                            preutter: preutter, overlap: overlap,
                            envelope: [(start, 0), (start + Float(overlap), 100), (0, 100), (length - 35, 100), (length, 0)].map { .init(x: $0.0, y: $0.1) })
    }

    private func position(_ part: PhonemeHandle.Part, _ place: Int) -> CGPoint { layout.position(of: part, of: places[place]) }

    private func moved(_ point: CGPoint, by ticks: Double) -> CGPoint { CGPoint(x: point.x + layout.roll.x(ofTick: ticks), y: point.y) }

    private func drag(_ part: PhonemeHandle.Part, _ place: Int) throws -> PhonemeDrag {
        let drag = try #require(PhonemeDrag(from: position(part, place), content: content, places: places, layout: layout))
        #expect(drag.part == part)
        return drag
    }

    private func change(_ content: EditorContent, _ place: Int) -> PhonemeChange? { content.change(of: places[place]) }

    // MARK: Phonemes

    @Test func hitsTheNearestHandle() {
        for index in places.indices {
            for part in LaneLayout.parts(ofPlaceAt: index, in: places) {
                #expect(layout.hitHandle(at: position(part, index), in: places) == PhonemeHandle(place: index, part: part))
            }
        }
        // There is nothing to overlap with after a gap.
        #expect(LaneLayout.parts(ofPlaceAt: 1, in: places).contains(.overlap))
        #expect(!LaneLayout.parts(ofPlaceAt: 0, in: places).contains(.overlap) && !LaneLayout.parts(ofPlaceAt: 2, in: places).contains(.overlap))
        // The line goes down between the others.
        let line = CGPoint(x: position(.position, 0).x + 10, y: 60)
        #expect(layout.hitHandle(at: line, in: places) == PhonemeHandle(place: 0, part: .position))
        #expect(layout.hitHandle(at: CGPoint(x: line.x + 80, y: 60), in: places) == nil)
        for point in oddPoints { #expect(layout.hitHandle(at: point, in: places) == nil) }
        #expect(layout.hitHandle(at: .zero, in: []) == nil)
    }

    @Test func tapsSelectNotes() {
        #expect(content.tappedPhoneme(at: CGPoint(x: layout.roll.x(ofTick: 1200), y: 50), in: places, layout: layout).selection == [1])
        #expect(content.tappedPhoneme(at: CGPoint(x: layout.roll.x(ofTick: 1650), y: 50), in: places, layout: layout).selection.isEmpty)
        // A note that is gone since.
        let fewer = EditorContent(score: Score(notes: [content.score.notes[0]]))
        #expect(fewer.tappedPhoneme(at: position(.position, 2), in: places, layout: layout) == fewer)
        #expect(PhonemeDrag(from: position(.position, 2), content: fewer, places: places, layout: layout) == nil)
    }

    @Test func dragsMovePhonemes() throws {
        let first = try drag(.position, 0), start = position(.position, 0)
        #expect(first.content(at: start) == content && first.place(at: start) == places[0])
        #expect(change(first.content(at: moved(start, by: 30)), 0) == PhonemeChange(index: 0, offset: 30))
        let place = first.place(at: moved(start, by: 30))
        #expect(place.position == 510 && place.end == 965 && place.positionMs == 510 && place.envelope.last?.x == 455)
        // Added to what was there, and nothing adds up on the way.
        let second = try drag(.position, 1)
        _ = second.content(at: moved(position(.position, 1), by: 100))
        #expect(change(second.content(at: moved(position(.position, 1), by: -25)), 1) == PhonemeChange(index: 0, alias: "a さ", offset: -20, preutter: 10))
        // Not past its neighbors.
        #expect(change(second.content(at: moved(position(.position, 1), by: -5000)), 1)?.offset == 5 - 475)
        #expect(change(second.content(at: moved(position(.position, 1), by: 5000)), 1)?.offset == 5 + 465)
    }

    @Test func dragsChangePreutterance() throws {
        let drag = try drag(.preutter, 1), start = position(.preutter, 1)
        // Longer to the left.
        let longer = moved(start, by: -40)
        #expect(change(drag.content(at: longer), 1) == PhonemeChange(index: 0, alias: "a さ", offset: 5, preutter: 50))
        let place = drag.place(at: longer)
        #expect(place.preutter == 160 && place.position == 965 && place.envelope[0].x == -160 && place.envelope[1].x == -110)
        // Down to nothing, and up to the start of the one before.
        #expect(change(drag.content(at: moved(start, by: 5000)), 1)?.preutter == -110)
        #expect(drag.place(at: moved(start, by: 5000)).preutter == 0)
        #expect(drag.place(at: moved(start, by: -5000)).preutter == 485)
    }

    @Test func dragsChangeOverlap() throws {
        let drag = try drag(.overlap, 1), start = position(.overlap, 1)
        #expect(change(drag.content(at: moved(start, by: 30)), 1) == PhonemeChange(index: 0, alias: "a さ", offset: 5, preutter: 10, overlap: 30))
        let place = drag.place(at: moved(start, by: 30))
        #expect(place.overlap == 80 && place.preutter == 120 && place.envelope[1].x == -40)
        #expect(drag.place(at: moved(start, by: -100)).overlap == -50)
    }

    @Test func handlesFollowTheTouch() throws {
        for part in PhonemeHandle.Part.allCases {
            let drag = try drag(part, 1)
            for ticks in [-40.0, 20] {
                let target = moved(position(part, 1), by: ticks)
                let position = layout.position(of: part, of: drag.place(at: target))
                #expect(abs(position.x - target.x) < 0.001 && position.y == target.y)
            }
        }
    }

    @Test func resets() {
        var content = content
        #expect(content.canResetPhonemes)
        content.selection = [0]
        #expect(!content.canResetPhonemes)
        content.selection = []
        content.resetPhonemes()
        // The alias is not about time.
        #expect(change(content, 1) == PhonemeChange(index: 0, alias: "a さ") && !content.canResetPhonemes)
        content.resetPhoneme(places[1])
        #expect(content.score.notes.allSatisfy { $0.phonemeChanges.isEmpty })
        var gone = EditorContent(score: Score())
        gone.resetPhoneme(places[1])
        #expect(gone == EditorContent(score: Score()) && !gone.canResetPhonemes)
    }

    // MARK: Curves

    private func point(_ tick: Double, _ value: Int, _ expression: CurveExpression) -> CGPoint {
        CGPoint(x: layout.roll.x(ofTick: tick), y: layout.y(ofValue: value, of: expression))
    }

    private func stroke(_ expression: CurveExpression, from: CGPoint, on content: EditorContent? = nil, pen: PitchPen = .draw) -> LaneStroke {
        LaneStroke(from: from, content: content ?? self.content, expression: expression, layout: layout, pen: pen)
    }

    @Test func heights() {
        for expression in CurveExpression.allCases {
            let range = expression.range
            for value in [range.lowerBound, expression.usual, range.upperBound] {
                #expect(layout.value(atY: layout.y(ofValue: value, of: expression), of: expression) == value)
            }
            #expect(layout.value(atY: -1e300, of: expression) == range.upperBound && layout.value(atY: 1e300, of: expression) == range.lowerBound)
            let usual = layout.y(ofValue: expression.usual, of: expression)
            #expect(layout.snapped(usual + 2.5, of: expression) == usual && layout.snapped(usual + 4, of: expression) == usual + 4)
        }
        #expect(CurveExpression.dynamics.text(for: -32) == "-3.2 dB" && CurveExpression.gender.text(for: -32) == "-32")
    }

    @Test func strokesDraw() {
        var gender = stroke(.gender, from: point(100, 0, .gender))
        _ = gender.content(at: point(200, 50, .gender))
        let drawn = gender.content(at: point(300, 50, .gender))
        let curve = drawn.score[.gender]
        #expect(abs(curve.value(at: 150) - 25) <= 1 && curve.value(at: 250) == 50 && curve.value(at: 310) == 0)
        #expect(drawn.score.pitchDeviation.isEmpty && drawn.score.notes == content.score.notes && CurveExpression.allCases.count { !drawn.score[$0].isEmpty } == 1)
        // Next to the usual value.
        var usual = stroke(.gender, from: CGPoint(x: 100, y: point(0, 0, .gender).y + 2))
        #expect(usual.content(at: CGPoint(x: 200, y: point(0, 0, .gender).y - 2)).score[.gender].isEmpty)
    }

    /// What is kept is the difference from the usual value.
    @Test func voicingIsUsuallyHighest() {
        var pen = stroke(.voicing, from: point(100, 30, .voicing))
        let drawn = pen.content(at: point(300, 30, .voicing))
        #expect(drawn.score[.voicing].value(at: 200) == -70)
        let line = layout.line(of: drawn.score[.voicing], .voicing, from: layout.roll.x(ofTick: 0), to: layout.roll.x(ofTick: 200))
        #expect(line.first == point(0, 100, .voicing) && line.last == point(200, 30, .voicing))

        var eraser = stroke(.voicing, from: point(200, 5, .voicing), on: drawn, pen: .reset)
        let erased = eraser.content(at: point(320, 5, .voicing)).score[.voicing]
        #expect(erased.value(at: 250) == 0 && erased.value(at: 150) == -70)
        #expect(eraser.content(at: point(0, 5, .voicing)).score[.voicing].isEmpty)
    }

    @Test func strokesStayInRange() {
        for expression in CurveExpression.allCases {
            for (y, value) in [(-1e6, expression.range.upperBound), (1e6, expression.range.lowerBound)] {
                var pen = stroke(expression, from: CGPoint(x: 100, y: y))
                #expect(pen.content(at: CGPoint(x: 200, y: y)).score[expression].value(at: 300) == value - expression.usual)
            }
        }
    }

    @Test func oddPointsAreHarmless() throws {
        for part in PhonemeHandle.Part.allCases {
            let drag = try drag(part, 1)
            for point in oddPoints {
                let place = drag.place(at: point)
                #expect(place.positionMs.isFinite && place.preutter >= 0 && place.overlap.isFinite)
                #expect(drag.content(at: point).score.notes.count == 3)
            }
        }
        let end = Int(layout.roll.tick(atX: layout.roll.width(of: content.score)))
        for first in oddPoints {
            var lane = stroke(.dynamics, from: first)
            var pitch = PitchStroke(from: first, content: content, layout: layout.roll, settings: EditorSettings(pitchPen: .reset))
            for point in oddPoints {
                #expect(lane.content(at: point).score[.dynamics].points.allSatisfy { -10...end + 10 ~= $0.tick })
                #expect(pitch.content(at: point).score.pitchDeviation.isEmpty)
            }
        }
        #expect(layout.line(of: DrawnCurve(), .gender, from: .nan, to: 5).isEmpty)
    }

    // MARK: What there is

    @Test func lanesOfRenderers() {
        #expect(LaneKind.allCases.count == 7 && LaneKind.allCases.first == .phonemes)
        let withoutGrowl = LaneKind.allCases.filter { $0 != .curve(.growl) }
        #expect(Instrument.RendererName.classic.lanes(resampler: .hifisampler) == LaneKind.allCases)
        #expect(Instrument.RendererName.classic.lanes(resampler: .worldline) == withoutGrowl)
        // It is only kept for CLASSIC.
        #expect(Instrument.RendererName.worldlineR.lanes(resampler: .hifisampler) == withoutGrowl)
    }

    #if canImport(SwiftUI)
    @MainActor
    @Test func aDragIsOneStep() throws {
        let model = EditorModel(instrument: Instrument())
        var document = Instrument.Document()
        document.score = content.score
        model.open(document)
        model.settings.lane = .curve(.tension)
        var drag = try #require(model.beginLaneDrag(at: point(100, 40, .tension), layout: layout))
        for tick in [200.0, 300, 400] { model.show(drag.content(at: point(tick, 40, .tension))) }
        #expect(model.document.score[.tension].isEmpty && !model.content.score[.tension].isEmpty)
        model.endDrag(drag.content(at: point(500, 40, .tension)))
        #expect(model.document.score[.tension].value(at: 450) == 40 && model.preview == nil)
        model.undo()
        #expect(model.document.score == content.score && !model.status.canUndo)
    }
    #endif
}
