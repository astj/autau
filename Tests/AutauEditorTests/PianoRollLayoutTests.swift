import AutauCore
import Foundation
import Testing
@testable import AutauEditor

struct PianoRollLayoutTests {
    private var layout = PianoRollLayout(pointsPerQuarter: 48)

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
