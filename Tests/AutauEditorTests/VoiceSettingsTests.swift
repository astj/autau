import AutauCore
import Foundation
import Testing
@testable import AutauEditor

struct VoiceSettingsTests {
    private let content = EditorContent(score: Score(notes: [
        Note(position: 0, duration: 480, tone: 60, lyric: "か"),
        Note(position: 480, duration: 480, tone: 62, lyric: "え", expressions: [.gender: 20]),
    ]))

    @Test func ofTheSong() {
        var content = content
        #expect(content.value(of: .volume, for: .song) == 100 && !content.isSet(.volume, for: .song))
        content.set(300, for: .volume, of: .song)
        #expect(content.score.defaultExpressions == [.volume: 200])
        #expect(content.value(of: .volume, for: .song) == 200 && content.isSet(.volume, for: .song))
        content.set(nil, for: .volume, of: .song)
        #expect(content == self.content)
        #expect(content.vibrato == nil)
        content.setVibrato(isOn: true)
        #expect(content == self.content)
    }

    @Test func ofNotes() {
        var content = content
        // Nothing is selected.
        content.set(50, for: .gender, of: .selection)
        #expect(content == self.content)
        content.set(10, for: .gender, of: .song)
        content.selection = [0, 1, 9]
        #expect(content.value(of: .gender, for: .selection) == 10 && content.isSet(.gender, for: .selection))
        content.set(-30, for: .gender, of: .selection)
        #expect(content.score.notes.map { $0.expressions[.gender] } == [-30, -30])
        #expect(content.score.defaultExpressions == [.gender: 10])
        content.set(nil, for: .gender, of: .selection)
        #expect(content.score.notes.map(\.expressions) == [[:], [:]] && !content.isSet(.gender, for: .selection))
        #expect(content.value(of: .gender, for: .selection) == 10)
        // Also with notes selected.
        content.set(nil, for: .gender, of: .song)
        #expect(content.score.defaultExpressions.isEmpty)
    }

    @Test func curvesBesides() {
        var content = content
        content.score[.gender] = DrawnCurve([.init(tick: 500, value: 0), .init(tick: 600, value: 30), .init(tick: 700, value: 0)])
        content.selection = [0]
        #expect(!content.hasCurve(for: .gender, target: .selection) && content.hasCurve(for: .gender, target: .song))
        content.selection = [0, 1]
        #expect(content.hasCurve(for: .gender, target: .selection) && !content.hasCurve(for: .tension, target: .song) && !content.hasCurve(for: .volume, target: .song))
    }

    @Test func kindsOfVoicebanks() {
        let single = ["あ", "か", "a R"], joined = "かきくけこさしすせそたちつてとなにぬねの".flatMap { ["a \($0)", "i \($0)"] }
        let consonants = ["k", "s", "t", "n", "m", "r"].flatMap { c in "aiueo".map { "\($0) \(c)" } }
        #expect(VoiceChoices.kind(of: single) == "単独音")
        #expect(VoiceChoices.kind(of: single + joined) == "連続音")
        #expect(VoiceChoices.kind(of: single + consonants) == "CVVC")
    }

    @Test func voiceColor() {
        var content = content
        content.setVoiceColor("強", of: .song)
        #expect(content.score.voiceColor == "強" && content.isVoiceColorSet(for: .song))
        content.selection = [1]
        #expect(content.voiceColor(for: .selection) == "強" && !content.isVoiceColorSet(for: .selection))
        content.setVoiceColor("", of: .selection)
        #expect(content.voiceColor(for: .selection) == "" && content.isVoiceColorSet(for: .selection) && content.score.notes.map(\.voiceColor) == [nil, ""])
        content.setVoiceColor(nil, of: .selection)
        content.setVoiceColor(nil, of: .song)
        #expect(content.score == self.content.score)
    }

    @Test func vibrato() {
        var content = content
        content.selection = [1]
        #expect(content.vibrato?.length == 0)
        content.setVibrato(isOn: true)
        #expect(content.score.notes.map(\.vibrato) == [Vibrato(), .usual])
        content.setVibrato(80, for: .fadeIn)
        content.setVibrato(50, for: .fadeOut)
        #expect(content.vibrato?.fadeIn == 50 && content.vibrato?.fadeOut == 50)
        content.setVibrato(90, for: .fadeIn)
        #expect(content.vibrato?.fadeIn == 90 && content.vibrato?.fadeOut == 10)
        content.selection = [0, 1]
        content.setVibrato(90, for: .depth)
        #expect(content.score.notes.map(\.vibrato.depth) == [90, 90])
        // The one that is on already keeps what was set.
        content.setVibrato(isOn: true)
        #expect(content.score.notes[1].vibrato.fadeIn == 90)
        content.setVibrato(isOn: false)
        #expect(content.score.notes.map(\.vibrato) == [Vibrato(), Vibrato()])
        for kind in VibratoValue.allCases {
            for value in [kind.range.lowerBound, kind.range.upperBound] {
                #expect(kind.value(in: Vibrato.usual.with(value, for: kind)) == value)
            }
        }
    }
}
