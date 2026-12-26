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
        #expect(content.value(of: .volume) == 100 && !content.isSet(.volume))
        content.set(300, for: .volume)
        #expect(content.score.defaultExpressions == [.volume: 200])
        #expect(content.value(of: .volume) == 200 && content.isSet(.volume))
        content.set(nil, for: .volume)
        #expect(content == self.content)
        #expect(content.vibrato == nil)
        content.setVibrato(isOn: true)
        #expect(content == self.content)
    }

    @Test func ofNotes() {
        var content = content
        content.set(10, for: .gender)
        content.selection = [0, 1, 9]
        #expect(content.value(of: .gender) == 10 && content.isSet(.gender))
        content.set(-30, for: .gender)
        #expect(content.score.notes.map { $0.expressions[.gender] } == [-30, -30])
        #expect(content.score.defaultExpressions == [.gender: 10])
        content.set(nil, for: .gender)
        #expect(content.score.notes.map(\.expressions) == [[:], [:]] && !content.isSet(.gender))
        #expect(content.value(of: .gender) == 10)
    }

    @Test func voiceColor() {
        var content = content
        content.setVoiceColor("強")
        #expect(content.score.voiceColor == "強" && content.isVoiceColorSet)
        content.selection = [1]
        #expect(content.voiceColor == "強" && !content.isVoiceColorSet)
        content.setVoiceColor("")
        #expect(content.voiceColor == "" && content.isVoiceColorSet && content.score.notes.map(\.voiceColor) == [nil, ""])
        content.setVoiceColor(nil)
        content.selection = []
        content.setVoiceColor(nil)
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
