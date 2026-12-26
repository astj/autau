import AutauCore
import Foundation
import Testing
@testable import AutauEditor

struct VibratoEditingTests {
    private let layout = PianoRollLayout(pointsPerQuarter: 100, rowHeight: 20)
    private let content = EditorContent(score: Score(notes: [
        Note(position: 0, duration: 960, tone: 60, lyric: "あ", vibrato: Vibrato(length: 50, period: 180, depth: 30, fadeIn: 20, fadeOut: 10)),
        Note(position: 960, duration: 480, tone: 60, lyric: "い"),
    ]), selection: [0])

    private func drag(_ handle: VibratoHandle, by change: CGSize) throws -> Vibrato {
        let place = try #require(layout.vibratoHandles(of: content.score.notes[0]).first { $0.handle == handle }).position
        let drag = try #require(VibratoDrag(from: place, content: content, layout: layout))
        #expect(drag.handle == handle)
        return drag.content(at: CGPoint(x: place.x + change.width, y: place.y + change.height)).score.notes[0].vibrato
    }

    @Test func drags() throws {
        #expect(try drag(.start, by: CGSize(width: -50, height: 90)).length == 75)
        #expect(try drag(.start, by: CGSize(width: 1000, height: 0)).length == VibratoValue.length.range.lowerBound)
        #expect(try drag(.depth, by: CGSize(width: 90, height: -10)).depth == 80)
        #expect(try drag(.period, by: CGSize(width: 20, height: 0)).period == 200)
        #expect(try drag(.period, by: CGSize(width: CGFloat.infinity, height: 0)).period == 180)
    }

    @Test func handlesAreApart() {
        var note = content.score.notes[0]
        note.duration = 30
        let places = layout.vibratoHandles(of: note).map(\.position)
        #expect(zip(places, places.dropFirst()).allSatisfy { $1.x - $0.x >= 40 })
        #expect(places.allSatisfy { $0.y > layout.frame(of: note).maxY })
    }

    @Test func onlyOfTheSelectedNote() {
        #expect(layout.vibratoHandles(of: content.score.notes[1]).isEmpty)
        let place = layout.vibratoHandles(of: content.score.notes[0])[0].position
        var content = content
        content.selection = [0, 1]
        #expect(VibratoDrag(from: place, content: content, layout: layout) == nil)
        content.selection = [9]
        #expect(content.singleNote == nil && VibratoDrag(from: place, content: content, layout: layout) == nil)
    }
}
