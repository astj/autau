import AutauCore
import Foundation
import Testing
@testable import AutauEditor

struct PitchEditingTests {
    /// A tick is a millisecond, and half a point.
    private let layout = PianoRollLayout(pointsPerQuarter: 240, rowHeight: 20)
    private let axis = TimeAxis(tempos: [TempoChange(position: 0, bpm: 125)])
    private let content = EditorContent(score: Score(tempos: [TempoChange(position: 0, bpm: 125)], notes: [
        Note(position: 0, duration: 480, tone: 60, lyric: "あ"),
        Note(position: 480, duration: 480, tone: 64, lyric: "い", pitchPoints: [PitchPoint(x: -100, y: 0), PitchPoint(x: 200, y: 0)]),
        Note(position: 960, duration: 480, tone: 64, lyric: "う", vibrato: .usual),
    ]))

    private func point(_ tick: Double, _ tone: Float) -> CGPoint { CGPoint(x: layout.x(ofTick: tick), y: layout.y(ofPitch: tone)) }

    private func deviation(_ content: EditorContent, at tick: Int) -> Int { content.score.pitchDeviation.value(at: tick) }

    @Test func heights() {
        for tone: Float in [0, 60, 61.25, 127] { #expect(layout.pitch(atY: layout.y(ofPitch: tone)) == tone) }
        #expect(layout.pitch(atY: -1000) == 127 && layout.pitch(atY: 1e6) == 0)
    }

    @Test func tapsOnPoints() {
        let selected = content.tappedPitch(at: point(375, 60.4), layout: layout, timeAxis: axis)
        #expect(selected.pitchPoint == PitchPointIndex(note: 1, point: 0) && selected.selection == [1])
        #expect(selected.score == content.score && !selected.canDeletePitchPoint)
        var added = content.tappedPitch(at: point(530, 62), layout: layout, timeAxis: axis)
        #expect(added.pitchPoint == PitchPointIndex(note: 1, point: 1) && added.canDeletePitchPoint)
        #expect(added.score.notes[1].pitchPoints[1] == PitchPoint(x: 50, y: -20))
        added.setPitchShape(.linear)
        #expect(added.selectedPitchPoint?.shape == .linear)
        added.deletePitchPoint()
        #expect(added.score == content.score && added.pitchPoint == nil)
        // Away from bends, notes are selected.
        #expect(content.tappedPitch(at: point(850, 64), layout: layout, timeAxis: axis).selection == [1])
        #expect(selected.tappedPitch(at: point(850, 80), layout: layout, timeAxis: axis) == content)
    }

    @Test func dragsMovePoints() throws {
        // As far as the finger goes, not to where it is.
        let end = try #require(PitchPointDrag(from: point(690, 64.5), content: content, layout: layout, timeAxis: axis))
        #expect(end.content(at: point(790, 70)).score.notes[1].pitchPoints == [PitchPoint(x: -100, y: 0), PitchPoint(x: 300, y: 0)])
        let new = try #require(PitchPointDrag(from: point(530, 62), content: content, layout: layout, timeAxis: axis))
        #expect(new.content(at: point(580, 66)).score.notes[1].pitchPoints[1] == PitchPoint(x: 100, y: 20))
        #expect(new.content(at: point(530, 62)).selection == [1])
        #expect(PitchPointDrag(from: point(850, 80), content: content, layout: layout, timeAxis: axis) == nil)
    }

    @Test func snapsAndResets() {
        var content = content
        #expect(content.snapsPitch == nil)
        content.selection = [1]
        content.setSnapsPitch(false)
        #expect(content.snapsPitch == false && content.score.notes[2].snapsFirstPitchPoint)
        content.resetPitchBends()
        #expect(content.snapsPitch == true && content.score.notes[1].pitchPoints == PitchPoint.defaults)
    }

    @Test func strokesDraw() {
        let settings = EditorSettings(tool: .drawPitch)
        var stroke = PitchStroke(from: point(100, 60), content: content, layout: layout, settings: settings)
        _ = stroke.content(at: point(200, 62))
        let drawn = stroke.content(at: point(300, 62))
        #expect(abs(deviation(drawn, at: 150) - 100) <= 1)
        #expect(deviation(drawn, at: 250) == 200 && deviation(drawn, at: 300) == 200)
        #expect(deviation(drawn, at: 90) == 0 && deviation(drawn, at: 310) == 0)
        // Going back draws again.
        let again = stroke.content(at: point(200, 59))
        #expect(deviation(again, at: 200) == -100 && abs(deviation(again, at: 250) - 50) <= 1)
        // To the left of where it began.
        #expect(abs(deviation(stroke.content(at: point(50, 59)), at: 50) + 100) <= 1)

        var eraser = PitchStroke(from: point(330, 70), content: drawn, layout: layout, settings: EditorSettings(tool: .drawPitch, pitchPen: .reset))
        let erased = eraser.content(at: point(200, 70))
        #expect(deviation(erased, at: 250) == 0 && abs(deviation(erased, at: 150) - 100) <= 1)
        // The key changes to the other pen, whichever that is.
        var switched = PitchStroke(from: point(330, 70), content: drawn, layout: layout, settings: settings, change: .toggle)
        #expect(switched.content(at: point(200, 70)) == erased)
        var back = PitchStroke(from: point(100, 60), content: content, layout: layout, settings: EditorSettings(tool: .drawPitch, pitchPen: .reset), change: .toggle)
        #expect(deviation(back.content(at: point(300, 62)), at: 300) == 200)
    }

    @Test func pointers() {
        var content = content
        func pointer(_ tick: Double, _ tone: Float, _ tool: EditorTool, _ change: SelectionChange = .replace, pen: PitchPen = .draw) -> PointerShape {
            content.pointer(at: point(tick, tone), layout: layout, timeAxis: axis, settings: EditorSettings(tool: tool, pitchPen: pen),
                            hasVibratoHandles: tool == .select, change: change)
        }
        #expect(pointer(200, 60, .select) == .arrow && pointer(475, 60, .select) == .sideways && pointer(200, 70, .select) == .cross)
        #expect(pointer(200, 60, .draw) == .arrow && pointer(475, 60, .draw) == .sideways && pointer(200, 70, .draw) == .pencil)
        // With a key, the pen selects.
        #expect(pointer(200, 70, .draw, .extend) == .cross)
        #expect(pointer(200, 70, .drawPitch) == .pencil && pointer(200, 60, .drawPitch, .toggle) == .eraser)
        #expect(pointer(200, 70, .drawPitch, pen: .reset) == .eraser && pointer(200, 70, .drawPitch, .toggle, pen: .reset) == .pencil)
        // The first point is at the pitch of the note before.
        #expect(pointer(380, 60, .pitchPoint) == .hand && pointer(530, 64, .pitchPoint) == .add && pointer(200, 80, .pitchPoint) == .arrow)
        content.selection = [2]
        let shapes = layout.vibratoHandles(of: content.score.notes[2]).map {
            content.pointer(at: $0.position, layout: layout, timeAxis: axis, settings: EditorSettings(), hasVibratoHandles: true, change: .replace)
        }
        #expect(shapes == [.sideways, .upright, .sideways])
    }

    /// Where a line is drawn, that is the pitch: around bends always, and around a vibrato when it is overwritten.
    @Test func whatIsDrawnIsThePitch() {
        func line(_ settings: EditorSettings, from: Double, to: Double) -> [Float] {
            var stroke = PitchStroke(from: point(from, 63), content: content, layout: layout, settings: settings)
            let lines = PitchLine.lines(of: stroke.content(at: point(to, 63)).score)
            return stride(from: Int(from) + 10, to: Int(to) - 10, by: 5).compactMap { lines.tone(at: $0) }
        }
        let settings = EditorSettings(tool: .drawPitch)
        #expect(line(settings, from: 300, to: 900).allSatisfy { abs($0 - 63) < 0.03 })
        let vibrato = line(settings, from: 1200, to: 1430)
        #expect(vibrato.max()! > 63.2 && vibrato.min()! < 62.8)
        #expect(line(EditorSettings(tool: .drawPitch, overwritesPitch: true), from: 1200, to: 1430).allSatisfy { abs($0 - 63) < 0.06 })
    }

    @Test func nothingToDrawOn() {
        var stroke = PitchStroke(from: point(100, 60), content: EditorContent(score: Score()), layout: layout, settings: EditorSettings(tool: .drawPitch))
        #expect(stroke.content(at: point(200, 62)).score.pitchDeviation.isEmpty)
    }
}
