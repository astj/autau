import AutauCore
import Testing

@Suite struct RomajiTests {
    @Test(arguments: [
        ("kaerunouta", "かえるのうた"), ("si", "し"), ("shi", "し"), ("tya", "ちゃ"), ("tsu", "つ"), ("thi", "てぃ"), ("kitte", "きって"), ("matcha", "まっちゃ"),
        ("konna", "こんな"), ("konnna", "こんな"), ("konnya", "こんにゃ"), ("hon'ya", "ほんや"), ("n", "ん"), ("nn", "ん"), ("shinbun", "しんぶん"),
        ("ra-men", "らーめん"), ("wo", "を"), ("vu", "ヴ"), ("xtu", "っ"),
    ]) func kana(text: String, kana: String) {
        #expect(Romaji.kana(text) == kana)
    }

    @Test(arguments: ["", "R", "Ka", "a ka", "a か", "か", "br", "k", "kk", "ka2", "-", "-ka", "'", "+", "é"]) func others(text: String) {
        #expect(Romaji.kana(text) == nil)
    }
}
