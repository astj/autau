import AutauCore
import Foundation
import Testing
@testable import AutauEditor

struct PianoRollLayoutTests {
    private var layout = PianoRollLayout(pointsPerQuarter: 48, rowHeight: 20)

    @Test func positionsGoBothWays() {
        for tick in [0.0, 1, 480, 12345] {
            #expect(abs(layout.tick(atX: layout.x(ofTick: tick)) - tick) < 1e-6)
        }
        for tone in PianoRollLayout.tones {
            #expect(layout.tone(atY: layout.y(ofTone: tone)) == tone)
            #expect(layout.tone(atY: layout.y(ofTone: tone) + layout.rowHeight - 0.5) == tone)
        }
        #expect(layout.tone(atY: -100) == 127)
        #expect(layout.tone(atY: 1e9) == 0)
        #expect(layout.tones(from: layout.y(ofTone: 64), to: layout.y(ofTone: 60)) == 60...64)
    }

    @Test func framesOfNotes() {
        let frame = layout.frame(of: Note(position: 480, duration: 240, tone: 127, lyric: "あ"))
        #expect(frame == CGRect(x: 48, y: 0, width: 24, height: 20))
        #expect(layout.frame(of: Note(position: 0, duration: -5, tone: 60, lyric: "あ")).width == 0)
    }

    @Test func linesOfBarsAndBeats() {
        let lines = layout.lines(from: 48, to: 240)
        #expect(lines.map(\.tick) == [480, 720, 960, 1200, 1440, 1680, 1920, 2160, 2400])
        #expect(lines.map(\.kind) == [.beat, .division, .beat, .division, .beat, .division, .bar, .division, .beat])
        #expect(lines.compactMap(\.barNumber) == [2])
        #expect(lines[6].barNumber == 2)
        #expect(layout.lines(from: 0, to: -1).isEmpty)
    }

    @Test(arguments: [0, 6, 9, 10, 24, 48, 240, 1000]) func linesAreNeverTooClose(zoom: CGFloat) {
        var layout = layout
        layout.pointsPerQuarter = zoom
        #expect(PianoRollLayout.pointsPerQuarterRange.contains(layout.pointsPerQuarter))
        let lines = layout.lines(from: 1000, to: 3000)
        #expect(!lines.isEmpty)
        let positions = lines.map { layout.x(ofTick: Double($0.tick)) }
        #expect(zip(positions, positions.dropFirst()).allSatisfy { $1 - $0 >= 10 })
        let numbers = lines.filter { $0.barNumber != nil }.map { layout.x(ofTick: Double($0.tick)) }
        #expect(zip(numbers, numbers.dropFirst()).allSatisfy { $1 - $0 >= 44 })
    }

    @Test func linesOfTheGrid() {
        #expect(layout.lines(from: 0, to: 48, grid: .eighthTriplet).map(\.tick) == [0, 160, 320, 480])
        #expect(layout.lines(from: 0, to: 48, grid: .quarter).map(\.tick) == [0, 480])
        // Where there is no room for it, only beats.
        #expect(layout.lines(from: 0, to: 48, grid: .thirtySecond).map(\.tick) == [0, 480])
        var wide = layout
        wide.pointsPerQuarter = 240
        #expect(GridStep.fitting(layout) == .eighth && GridStep.fitting(wide) == .thirtySecond)
        wide.pointsPerQuarter = 10
        #expect(GridStep.fitting(wide) == .quarter)
    }

    @Test func barsNextToNotes() {
        let size = CGSize(width: 300, height: 44), room = CGRect(x: 0, y: 0, width: 1000, height: 400)
        let note = CGRect(x: 400, y: 200, width: 50, height: 28)
        func frame(_ selected: [CGRect], _ others: [CGRect] = [], below: CGFloat = 0) -> CGRect? {
            PianoRollLayout.barFrame(size: size, selected: selected, notes: selected + others, room: room, below: below)
        }
        #expect(frame([]) == nil && frame([note.offsetBy(dx: 0, dy: 500)]) == nil)
        let above = frame([note])!
        #expect(above.maxY <= note.minY && above.maxY > note.minY - 16 && abs(above.midX - note.midX) < 1)
        // Neither on the note next to it nor out of sight.
        let next = CGRect(x: 450, y: 150, width: 50, height: 28)
        #expect(!frame([note], [next])!.intersects(next) && !frame([note], [next])!.intersects(note))
        let high = CGRect(x: 0, y: 10, width: 50, height: 28)
        #expect(frame([high], below: 40)!.minY >= high.maxY + 40 && frame([high])!.minX >= 0)
        // Notes everywhere.
        let all = (0..<15).map { CGRect(x: 0, y: CGFloat($0) * 28, width: 1000, height: 28) }
        #expect(room.contains(frame([all[7]], all)!))
    }

    @Test func panels() {
        var settings = EditorSettings()
        #expect(RollPanels(height: 600, settings: settings).arePhonemesShown && RollPanels(height: 600, settings: settings).expressionHeight == nil)
        #expect(!RollPanels(height: 250, settings: settings).arePhonemesShown)
        settings.areExpressionsShown = true
        settings.expressionHeight = 1000
        #expect(RollPanels(height: 600, settings: settings).expressionHeight == 400 && !RollPanels(height: 600, settings: settings).arePhonemesShown)
        #expect(RollPanels(height: 200, settings: settings).expressionHeight == 110 && RollPanels(height: 180, settings: settings).expressionHeight == nil)
        #expect(RollPanels(height: 280, settings: settings, isLyricEdited: true).expressionHeight == nil)
        #expect(RollPanels(height: 600, settings: settings, isLyricEdited: true).expressionHeight == 400)
    }

    @Test func startsAtTheMelody() {
        let score = Score(notes: [Note(position: 2000, duration: 480, tone: 60, lyric: "あ"), Note(position: 2480, duration: 480, tone: 64, lyric: "い")])
        let start = layout.start(of: score, visibleHeight: 400)
        #expect(start.x == layout.x(ofTick: 1920))
        #expect(start.y + 200 == layout.y(ofTone: 62) + 10)
        #expect(layout.width(of: score) > layout.x(ofTick: 2960))
    }

    @Test func survivesWhatFilesSay() {
        let score = Score(notes: [Note(position: -1 << 40, duration: 1 << 50, tone: 9999, lyric: "あ")])
        let start = layout.start(of: score, visibleHeight: 400)
        #expect(start.x == 0 && start.y == 0)
        #expect(layout.width(of: score) < 1e8)
        for tone in [Int.min, .max] {
            let frame = layout.frame(of: Note(position: .min, duration: .max, tone: tone, lyric: ""))
            #expect(!frame.intersects(CGRect(x: 0, y: 0, width: 1000, height: layout.height)))
        }
        #expect(layout.width(of: Score(notes: [Note(position: .max, duration: .max, tone: .min, lyric: "")])) < 1e8)
    }

    @Test func namesOfTones() {
        #expect(PianoRollLayout.name(ofTone: 60) == "C4")
        #expect(PianoRollLayout.name(ofTone: 0) == "C-1")
        #expect(PianoRollLayout.isBlackKey(61) && !PianoRollLayout.isBlackKey(64))
    }
}
