import Foundation

/// A UST file, and how to sing it.
public struct SampleSong: Sendable {
    public enum Voicebank: String, CaseIterable, Sendable {
        case standard = "voicebank"
        case cvvc = "voicebank-cvvc"
        case presamp = "voicebank-presamp"

        public func write(to directory: URL) throws {
            switch self {
            case .standard: try SyntheticVoicebank.write(to: directory)
            case .cvvc: try SyntheticVoicebank.writeCVVC(to: directory)
            case .presamp: try SyntheticVoicebank.writeCVVC(to: directory, pad: "~")
            }
        }
    }

    public var name: String
    public var data: Data
    public var voicebank = Voicebank.standard
    /// Whether lyrics are kana to find aliases for, not aliases.
    public var isJapanese = false
}

/// UST files that go with `SyntheticVoicebank`. The melodies are made up.
public enum SampleSongs {
    public static let all: [SampleSong] = [
        .init(name: "plain", data: SyntheticVoicebank.sjis(plain)),
        .init(name: "expressive", data: SyntheticVoicebank.sjis(expressive)),
        .init(name: "vcv", data: SyntheticVoicebank.sjis(vcv)),
        .init(name: "version2", data: Data(version2.utf8)),
        .init(name: "kana-vcv", data: SyntheticVoicebank.sjis(kana), isJapanese: true),
        .init(name: "kana-cvvc", data: SyntheticVoicebank.sjis(kana), voicebank: .cvvc, isJapanese: true),
    ]

    /// Too many to keep reference values of.
    public static let random: [SampleSong] = (1...8).map { .init(name: "random\($0)", data: random(seed: $0, lyrics: aliases)) }
        + SampleSong.Voicebank.allCases.enumerated().flatMap { k, voicebank in
            (1...5).map { seed in
                .init(name: "random-kana-\(voicebank.rawValue)\(seed)", data: random(seed: UInt64(100 + k * 10 + seed), lyrics: japanese),
                      voicebank: voicebank, isJapanese: true)
            }
        }

    private static let aliases = ["あ", "い", "う", "え", "お", "か", "く", "し", "そ", "ち", "て", "ぬ", "の", "み", "む", "り", "ろ", "R", "R", "+", "+",
                                  "- か", "a き", "i く", "o さ", "e に", "u ら", "a あ", "?ま", "あ_F4", "ん"]
    private static let japanese = ["あ", "い", "う", "え", "お", "か", "き", "く", "け", "こ", "さ", "し", "す", "せ", "そ", "た", "ち", "つ", "て", "と",
                                   "な", "に", "ぬ", "ね", "の", "ま", "み", "む", "め", "も", "ら", "り", "る", "れ", "ろ", "R", "R", "R", "+", "+", "+",
                                   "っ", "っ", "・", "あ・", "・い", "ka", "shi", "a", "sya", "を", "しぁ", "きゃ", "ん", "k", "s", "a k", "a か", "- さ",
                                   "か2", "た強", "息", "あ [- か]", "[ま]", "か_F4", "ー"]

    /// A song of random notes with random parameters, for finding differences that nobody thought of.
    /// The same seed gives the same song.
    static func random(seed: UInt64, lyrics: [String]) -> Data {
        var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        func next(_ range: ClosedRange<Int>) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return range.lowerBound + Int(state >> 1) % range.count
        }
        func list(_ count: Int, _ range: ClosedRange<Int>) -> String {
            (0..<count).map { _ in "\(Double(next(range.lowerBound * 10...range.upperBound * 10)) / 10)" }.joined(separator: ",")
        }
        let lengths = [15, 30, 60, 60, 120, 120, 160, 240, 240, 240, 480, 480, 960, 1337]
        let notes = (0..<30).map { _ -> String in
            var more: [String] = []
            if next(0...3) == 0 { more.append("Velocity=\(next(0...200))") }
            if next(0...7) == 0 { more.append("Tempo=\(next(40...260)).\(next(0...99))") }
            if next(0...3) == 0 { more.append("VBR=\(list(1, 0...100)),\(list(1, 50...400)),\(list(1, 5...150)),\(list(4, 0...100))") }
            if next(0...4) == 0 { more.append("Flags=" + ["g+10", "P0", "P100H20", "B50Y0", "t5", "Ng-3"][next(0...5)]) }
            if next(0...1) == 0 {
                let points = next(1...4)
                more.append("PBS=\(next(-200...60));\(next(-40...40))")
                more.append("PBW=\(list(points, 0...150))")
                more.append("PBY=\(list(max(1, points - next(0...2)), -30...30))")
                more.append("PBM=" + (0..<points).map { _ in ["", "s", "r", "j"][next(0...3)] }.joined(separator: ","))
            }
            return note(lyrics[next(0...lyrics.count - 1)], next(48...70), lengths[next(0...lengths.count - 1)], more.joined(separator: "\n"))
                .replacingOccurrences(of: "Intensity=100", with: "Intensity=\(next(0...2) == 0 ? next(0...200) : 100)")
        }
        return SyntheticVoicebank.sjis(ust(settings: "Tempo=\(next(60...200))\nTool2=\(next(0...1) == 0 ? "moresampler.exe" : "tn_fnds.exe")", notes: notes))
    }

    private static func ust(settings: String, notes: [String]) -> String {
        let blocks = notes.enumerated().map { String(format: "[#%04d]\n", $0) + $1 + "\n" }.joined()
        return ("[#VERSION]\nUST Version1.2\n[#SETTING]\n" + settings + "\n" + blocks + "[#TRACKEND]\n").replacingOccurrences(of: "\n", with: "\r\n")
    }

    private static func note(_ lyric: String, _ tone: Int, _ length: Int, _ more: String = "") -> String {
        "Length=\(length)\nLyric=\(lyric)\nNoteNum=\(tone)\nPreUtterance=\nIntensity=100\nModulation=0" + (more.isEmpty ? "" : "\n" + more)
    }

    /// Every row of kana, two pitches of the voicebank, rests, short notes, and one lyric that does not exist.
    static let plain = ust(settings: "Tempo=120.00\nTracks=1\nProjectName=plain\nMode2=True", notes: [
        note("R", 60, 480), note("あ", 57, 480), note("か", 59, 240), note("さ", 60, 240), note("た", 62, 480), note("な", 64, 480),
        note("ま", 57, 60), note("ら", 57, 120), note("き", 57, 90), note("し", 55, 480), note("R", 60, 240), note("つ", 53, 480),
        note("け", 65, 480), note("ゑ", 60, 240), note("の", 57, 960),
    ])

    /// Tempo changes, pitch bends of every shape, vibrato, velocity, volume, flags, tuning, and notes held with "+".
    static let expressive = ust(settings: "Tempo=93.50\nProjectName=expressive\nTool2=resampler.exe\nFlags=P70", notes: [
        note("さ", 57, 480, "Velocity=150\nPBS=-60;-20\nPBW=80,60,100\nPBY=10,-5\nPBM=s,r,j"),
        note("い", 60, 720, "VBR=60,180,35,20,30,25,10\nPBS=-30\nPBW=90"),
        note("+", 62, 240, "PBS=-40;0\nPBW=80\nPBY=0\nPBM="),
        note("た", 64, 480, "Tempo=140\nIntensity=70\nFlags=g-5B10P0t12"),
        note("R", 60, 360, "Tempo=101.25"),
        note("に", 55, 480, "Velocity=60\nEnvelope=0,5,35,0,100,80,0,%,0,0,100\nPBS=-100;-15\nPBW=120,30,60\nPBY=3.5,-2,0\nPBM=,s,"),
        note("ろ", 52, 1200, "VBR=80,120,60,100,0,0,0\nIntensity=130\nModulation=50"),
        note("?う", 57, 480, "Flags=P100"),
    ])

    /// Aliases that join vowels, with long preutterances on short notes.
    static let vcv = ust(settings: "Tempo=128\nProjectName=vcv", notes: [
        note("- か", 57, 480), note("a き", 59, 240), note("i く", 60, 120), note("u け", 57, 60), note("e こ", 55, 480),
        note("o お", 57, 480, "VBR=50,150,25,20,20,0,0"), note("R", 57, 480), note("- な", 60, 480), note("a に", 59, 480), note("i の", 57, 1920),
    ])

    /// Kana as written, for voicebanks that join them in their own way, with double consonants and glottal stops.
    static let kana = ust(settings: "Tempo=112.5\nProjectName=kana", notes: [
        note("さ", 57, 480), note("か", 59, 240, "Velocity=140"), note("い", 60, 240), note("た", 60, 60), note("+", 59, 480), note("っ", 59, 120),
        note("て", 57, 360, "Intensity=60"), note("R", 60, 240), note("な", 55, 480), note("あ・", 57, 240), note("し", 59, 480, "Velocity=60"),
        note("りゃ", 57, 240), note("ma", 57, 240), note("R", 60, 20), note("も", 57, 960),
    ])

    /// The later format with Delta and Duration, in UTF-8, where notes need not touch.
    static let version2 = """
        [#VERSION]
        UST Version2.0
        Charset=UTF-8
        [#SETTING]
        Tempo=110
        ProjectName=version2
        [#0000]
        Length=480
        Delta=0
        Duration=400
        Lyric=ま
        NoteNum=57
        [#0001]
        Length=480
        Delta=480
        Duration=480
        Lyric=り
        NoteNum=60
        [#0002]
        Length=960
        Delta=480
        Duration=900
        Lyric=も
        NoteNum=62
        [#TRACKEND]

        """
}
