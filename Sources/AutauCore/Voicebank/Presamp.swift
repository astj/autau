// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Classic/Presamp.cs
import Foundation

/// What presamp.ini says about the sounds of a voicebank, with presamp's own defaults for what it leaves out.
/// Only the parts that choose aliases are read. Format: https://delta-kimigatame.hatenablog.jp/entry/ar483589
struct Presamp: Sendable {
    /// What a lyric starts and ends with.
    struct Sound: Hashable {
        var consonant: String?
        var vowel: String?
        /// A bare consonant that is sung as it is, not joined to the vowel before.
        var isPriority = false
    }

    /// Between vowel and consonant, as in "a k".
    private(set) var vcPad = " "
    /// Between vowel and kana, as in "a か".
    private(set) var vcvPad = " "
    /// Whether even very short notes get the consonant of the next note.
    private(set) var needsVC = false
    /// Flags for a consonant before the first note.
    private(set) var consonantFlags = "p0"
    private(set) var priorities: Set<String> = Set("k ky g gy t ty d dy ch ts b by p py r ry".split(separator: " ").map(String.init))
    private var replacements = Self.defaultReplacements
    private var sounds: [String: Sound] = [:]
    private var numbers = (0...9).map(String.init)
    private var appends = "強 弱 暗 明 囁 叫 超 幼 甘 笑 瞭 憂 優 感 張 抗 泣叫 癖 元気 艶".split(separator: " ").map(String.init)
    private var pitches = (1...7).flatMap { octave in
        "C C# Db D D# Eb E F F# Gb G G# Ab A A# Bb B".split(separator: " ").map { "\($0)\(octave)" }
    } + ["↑", "↓", "→", "←", "high", "low", "mid"]

    static let standard = Presamp()

    private init() {
        makeSounds(vowels: Self.defaultVowels, consonants: Self.defaultConsonants)
    }

    init(_ text: String) {
        var blocks: [String: [String]] = [:]
        var current = ""
        for line in text.iniLines where !line.hasPrefix(";") {
            if line.hasPrefix("["), line.hasSuffix("]") {
                current = line.uppercased()
                // An empty block clears the default.
                blocks[current] = blocks[current] ?? []
            } else if !line.isEmpty {
                blocks[current, default: []].append(line)
            }
        }
        for line in blocks["[ALIAS]"] ?? [] {
            guard let (key, value) = line.splitOnce("="), !value.isEmpty else { continue }
            switch key.uppercased() {
            case "VCPAD": vcPad = value
            case "VCVPAD": vcvPad = value
            default: break
            }
        }
        vcPad = blocks["[VCPAD]"]?.last ?? vcPad
        needsVC = blocks["[MUSTVC]"]?.last == "1"
        if let lines = blocks["[CFLAGS]"] {
            consonantFlags = lines.last ?? ""
        }
        if let lines = blocks["[PRIORITY]"] {
            priorities = Set(lines.flatMap(Self.list))
        }
        if let lines = blocks["[REPLACE]"] {
            replacements = Dictionary(lines.compactMap { $0.splitOnce("=") }) { $1 }
        }
        // Entries such as "@UNDERBAR@" name rules that aliases never contain.
        func tokens(_ name: String) -> [String]? {
            blocks[name]?.filter { !($0.count > 2 && $0.hasPrefix("@") && $0.hasSuffix("@")) }
        }
        numbers = tokens("[NUM]") ?? numbers
        appends = tokens("[APPEND]") ?? appends
        pitches = tokens("[PITCH]") ?? pitches
        makeSounds(vowels: blocks["[VOWEL]"] ?? Self.defaultVowels, consonants: blocks["[CONSONANT]"] ?? Self.defaultConsonants)
    }

    // MARK: Lookup

    /// The kana for a lyric in romaji and such.
    func replacing(_ lyric: String) -> String { replacements[lyric] ?? lyric }

    /// The lyric without a vowel in front and a number, voice or pitch behind: "か" of "a か2".
    func bareLyric(_ lyric: String) -> String {
        var lyric = lyric
        if let pad = [vcPad, vcvPad].first(where: lyric.contains) {
            lyric = lyric.components(separatedBy: pad)[1]
        }
        guard let first = lyric.first else { return "" }
        var rest = String(lyric.dropFirst())
        for token in numbers + appends + pitches + ["_"] {
            if let range = rest.range(of: token) {
                rest = String(rest[..<range.lowerBound])
            }
        }
        let bare = String(first) + rest
        return bare == "・" ? bare : bare.replacingOccurrences(of: "・", with: "")
    }

    func sound(of bareLyric: String) -> Sound? {
        if let sound = sounds[bareLyric] {
            return sound
        }
        // Rare kana such as "しぁ": at least the vowel is known.
        return bareLyric.dropFirst().last { "ぁぃぅぇぉゃゅょ".contains($0) }.flatMap { sounds[String($0)] }
    }

    // MARK: Tables

    private static func list(_ text: String) -> [String] {
        text.split(separator: ",").map(String.init)
    }

    /// Lines are `<vowel>=<kana>=<sounds>=<volume>` and `<consonant>=<sounds>=<whether not to crossfade>`.
    private mutating func makeSounds(vowels: [String], consonants: [String]) {
        func fields(_ line: String) -> [String] {
            line.split(separator: "=", omittingEmptySubsequences: false).map(String.init)
        }
        // A name given twice replaces the first.
        var vowelSounds: [(name: String, sounds: [String])] = []
        for fields in vowels.map(fields) where fields.count >= 3 {
            vowelSounds.removeAll { $0.name == fields[0] }
            vowelSounds.append((fields[0], Self.list(fields[2])))
        }
        var consonantSounds: [(name: String, sounds: [String])] = []
        for fields in consonants.map(fields) where fields.count >= 2 {
            consonantSounds.removeAll { $0.name == fields[0] }
            consonantSounds.append((fields[0], Self.list(fields[1])))
        }

        sounds = [:]
        for (name, list) in consonantSounds {
            for sound in [name] + list where sounds[sound] == nil {
                sounds[sound] = Sound(consonant: name)
            }
        }
        for (name, list) in vowelSounds {
            for sound in list {
                sounds[sound, default: Sound()].vowel = name
            }
        }
        // "きゃ" is only listed under its consonant; its vowel is that of "ゃ".
        for (name, sound) in sounds where sound.vowel == nil {
            sounds[name]!.vowel = name.last.flatMap { sounds[String($0)]?.vowel }
        }
        for name in priorities {
            sounds[name]?.isPriority = true
        }
    }

    private static let defaultVowels = [
        "a=あ=ぁ,あ,か,が,さ,ざ,た,だ,な,は,ば,ぱ,ま,ゃ,や,ら,わ,ァ,ア,カ,ガ,サ,ザ,タ,ダ,ナ,ハ,バ,パ,マ,ャ,ヤ,ラ,ワ=100",
        "i=い=ぃ,い,き,ぎ,し,じ,ち,ぢ,に,ひ,び,ぴ,み,り,ゐ,ィ,イ,キ,ギ,シ,ジ,チ,ヂ,ニ,ヒ,ビ,ピ,ミ,リ,ヰ=100",
        "u=う=ぅ,う,く,ぐ,す,ず,つ,づ,ぬ,ふ,ぶ,ぷ,む,ゅ,ゆ,る,ゥ,ウ,ク,グ,ス,ズ,ツ,ヅ,ヌ,フ,ブ,プ,ム,ュ,ユ,ル,ヴ=100",
        "e=え=ぇ,え,け,げ,せ,ぜ,て,で,ね,へ,べ,ぺ,め,れ,ゑ,ェ,エ,ケ,ゲ,セ,ゼ,テ,デ,ネ,ヘ,ベ,ペ,メ,レ,ヱ=100",
        "o=お=ぉ,お,こ,ご,そ,ぞ,と,ど,の,ほ,ぼ,ぽ,も,ょ,よ,ろ,を,ォ,オ,コ,ゴ,ソ,ゾ,ト,ド,ノ,ホ,ボ,ポ,モ,ョ,ヨ,ロ,ヲ=100",
        "n=ん=ん=100",
        "N=ン=ン=100",
    ]

    private static let defaultConsonants = [
        "ch=ch,ち,ちぇ,ちゃ,ちゅ,ちょ=1",
        "gy=gy,ぎ,ぎぇ,ぎゃ,ぎゅ,ぎょ=1",
        "ts=ts,つ,つぁ,つぃ,つぇ,つぉ=1",
        "ty=ty,てぃ,てぇ,てゃ,てゅ,てょ=1",
        "py=py,ぴ,ぴぇ,ぴゃ,ぴゅ,ぴょ=1",
        "ry=ry,り,りぇ,りゃ,りゅ,りょ=1",
        "ny=ny,に,にぇ,にゃ,にゅ,にょ=0",
        "r=r,ら,る,れ,ろ=1",
        "hy=hy,ひ,ひぇ,ひゃ,ひゅ,ひょ=0",
        "dy=dy,でぃ,でぇ,でゃ,でゅ,でょ=1",
        "by=by,び,びぇ,びゃ,びゅ,びょ=1",
        "b=b,ば,ぶ,べ,ぼ=1",
        "d=d,だ,で,ど,どぅ=1",
        "g=g,が,ぐ,げ,ご=1",
        "f=f,ふ,ふぁ,ふぃ,ふぇ,ふぉ=0",
        "h=h,は,へ,ほ=0",
        "k=k,か,く,け,こ=1",
        "j=j,じ,じぇ,じゃ,じゅ,じょ=0",
        "m=m,ま,む,め,も=0",
        "n=n,な,ぬ,ね,の=0",
        "p=p,ぱ,ぷ,ぺ,ぽ=1",
        "s=s,さ,す,すぃ,せ,そ=0",
        "sh=sh,し,しぇ,しゃ,しゅ,しょ=0",
        "t=t,た,て,と,とぅ=1",
        "w=w,うぃ,うぅ,うぇ,うぉ,わ,を=0",
        "v=v,ヴ,ヴぁ,ヴぃ,ヴぅ,ヴぇ,ヴぉ=0",
        "y=y,いぃ,いぇ,や,ゆ,よ,ゐ,ゑ=0",
        "ky=ky,き,きぇ,きゃ,きゅ,きょ=1",
        "z=z,ざ,ず,ずぃ,ぜ,ぞ=0",
        "my=my,み,みぇ,みゃ,みゅ,みょ=0",
    ]

    /// Pairs of romaji and kana.
    private static let defaultReplacements: [String: String] = {
        let words = defaultReplacementPairs.split(whereSeparator: \.isWhitespace).map(String.init)
        return Dictionary(uniqueKeysWithValues: stride(from: 0, to: words.count, by: 2).map { (words[$0], words[$0 + 1]) })
    }()

    private static let defaultReplacementPairs = """
        N ン a あ ba ば be べ bi び bo ぼ bu ぶ bya びゃ bye びぇ byi び byo びょ byu びゅ
        cha ちゃ che ちぇ chi ち cho ちょ chu ちゅ da だ de で dha でゃ dhe でぇ dhi でぃ dho でょ dhu でゅ
        di でぃ do ど du どぅ e え fa ふぁ fe ふぇ fi ふぃ fo ふぉ fu ふ fyu ふゅ ga が ge げ
        gi ぎ go ご gu ぐ gya ぎゃ gye ぎぇ gyi ぎ gyo ぎょ gyu ぎゅ ha は he へ hi ひ ho ほ
        hu ふ hya ひゃ hye ひぇ hyi ひ hyo ひょ hyu ひゅ i い ja じゃ je じぇ ji じ jo じょ ju じゅ
        ka か ke け ki き ko こ ku く kya きゃ kye きぇ kyi き kyo きょ kyu きゅ ma ま me め
        mi み mo も mu む mya みゃ mye みぇ myi み myo みょ myu みゅ n ん na な ne ね ni に
        no の nu ぬ nya にゃ nye にぇ nyi に nyo にょ nyu にゅ o お pa ぱ pe ぺ pi ぴ po ぽ
        pu ぷ pya ぴゃ pye ぴぇ pyi ぴ pyo ぴょ pyu ぴゅ ra ら re れ ri り ro ろ ru る rya りゃ
        rye りぇ ryi り ryo りょ ryu りゅ sa さ se せ sha しゃ she しぇ shi し sho しょ shu しゅ si すぃ
        so そ su す ta た te て ti てぃ to と tsa つぁ tse つぇ tsi つぃ tso つぉ tsu つ tu とぅ
        tya てゃ tye てぇ tyi てぃ tyo てょ tyu てゅ u う va ヴぁ ve ヴぇ vi ヴぃ vo ヴぉ vu ヴ vyu ヴゅ
        wa わ we うぇ wi うぃ wo うぉ wu うぅ ya や ye いぇ yi い yo よ yu ゆ za ざ ze ぜ
        zi ずぃ zo ぞ zu ず zya じゃ zye じぇ zyi じ zyo じょ zyu じゅ を お ぢ じ づ ず
        """
}
