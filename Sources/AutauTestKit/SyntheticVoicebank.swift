import AutauCore
import Foundation

/// A small made-up voicebank for tests: buzzes and noises through formant filters, no human voice involved.
/// The same input always gives the same files.
///
/// - `oto.ini`: kana at A3 (220 Hz), Shift-JIS, some samples with a `.frq` file
/// - `F4/oto.ini`: vowels and か to こ at F4, with aliases such as "あ_F4", chosen by `prefix.map` from D4 up
/// - `VCV/oto.ini`: strings of kana with aliases such as "a か"
///
/// `writeCVVC` makes another one, with "か", "a k" and "- s" but no "a か".
public enum SyntheticVoicebank {
    private struct Vowel {
        var letter: String
        var formants: [Double]
    }

    private static let vowels: [Vowel] = [
        .init(letter: "a", formants: [800, 1250, 2700, 3700]),
        .init(letter: "i", formants: [300, 2250, 3000, 3800]),
        .init(letter: "u", formants: [350, 1300, 2400, 3500]),
        .init(letter: "e", formants: [500, 1900, 2600, 3600]),
        .init(letter: "o", formants: [500, 850, 2600, 3500]),
    ]
    private static let rows: [(consonant: String, kana: [String])] = [
        ("", ["あ", "い", "う", "え", "お"]),
        ("k", ["か", "き", "く", "け", "こ"]),
        ("s", ["さ", "し", "す", "せ", "そ"]),
        ("t", ["た", "ち", "つ", "て", "と"]),
        ("n", ["な", "に", "ぬ", "ね", "の"]),
        ("m", ["ま", "み", "む", "め", "も"]),
        ("r", ["ら", "り", "る", "れ", "ろ"]),
    ]
    private static let lead = 0.05

    public static func write(to directory: URL) throws {
        let files = FileManager.default
        for folder in ["", "F4", "VCV"] {
            try files.createDirectory(at: directory.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try sjis("name=合成テスト音源\r\nauthor=autau\r\nweb=\r\nこれは機械で作った音です。\r\n")
            .write(to: directory.appendingPathComponent("character.txt"))
        let map = (24...107).map { tone in "\(name(of: tone))\t\t\(tone >= 62 ? "_F4" : "")\r\n" }.joined()
        try sjis(map).write(to: directory.appendingPathComponent("prefix.map"))

        try sjis(writeSingles(to: directory, frequency: 220, suffix: "", rows: rows, writesFrequencyFiles: true))
            .write(to: directory.appendingPathComponent("oto.ini"))
        let high = directory.appendingPathComponent("F4")
        try sjis(writeSingles(to: high, frequency: 349.2, suffix: "_F4", rows: Array(rows.prefix(2)), writesFrequencyFiles: false))
            .write(to: high.appendingPathComponent("oto.ini"))
        try writeStrings(to: directory.appendingPathComponent("VCV"), frequency: 220)
    }

    /// With `pad` as the separator of "a k" and a presamp.ini that says so, or presamp's defaults.
    public static func writeCVVC(to directory: URL, pad: String? = nil) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try sjis("name=合成テスト音源 CVVC\r\n").write(to: directory.appendingPathComponent("character.txt"))
        if let pad {
            try sjis(presampINI(pad: pad)).write(to: directory.appendingPathComponent("presamp.ini"))
        }
        let pad = pad ?? " "
        var oto = try writeSingles(to: directory, frequency: 220, suffix: "", rows: rows, writesFrequencyFiles: false)
        func add(_ name: String, _ voice: Voice, _ aliases: [String], offset: Double, boundary: Double, length: Double, overlap: Double) throws {
            try voice.file.data().write(to: directory.appendingPathComponent("\(name).wav"))
            for alias in aliases {
                let preutter = boundary * 1000 - offset
                oto += "\(name).wav=\(alias),\(rounded(offset)),\(rounded(preutter + 15)),\(rounded(-(preutter + length))),\(rounded(preutter)),\(overlap)\r\n"
            }
        }
        for (v, vowel) in vowels.enumerated() {
            let kana = rows[0].kana
            var voice = Voice(frequency: 220, seed: UInt64(200 + v))
            voice.silence(lead)
            voice.vowel(vowel.formants, seconds: 0.5)
            try add("_-\(vowel.letter)", voice, ["- \(kana[v])"], offset: 40, boundary: lead, length: 400, overlap: 5)
            for (w, other) in vowels.enumerated() {
                voice = Voice(frequency: 220, seed: UInt64(300 + v * 5 + w))
                voice.silence(lead)
                voice.vowel(vowel.formants, seconds: 0.4)
                let boundary = voice.seconds
                voice.vowel(other.formants, seconds: 0.5)
                try add("_\(vowel.letter)\(other.letter)", voice, ["\(vowel.letter) \(kana[w])"], offset: boundary * 1000 - 120, boundary: boundary,
                        length: 400, overlap: 60)
            }
            for (c, consonant) in ["k", "s", "t", "n", "m", "r"].enumerated() {
                voice = Voice(frequency: 220, seed: UInt64(400 + v * 6 + c))
                voice.silence(lead)
                voice.vowel(vowel.formants, seconds: 0.4)
                let boundary = voice.seconds
                _ = voice.consonant(consonant, into: vowel.formants)
                _ = voice.consonant(consonant, into: vowel.formants)
                try add("_\(vowel.letter)\(consonant)", voice, ["\(vowel.letter)\(pad)\(consonant)"] + (consonant == "s" ? ["\(vowel.letter)\(pad)sh"] : []),
                        offset: boundary * 1000 - 100, boundary: boundary, length: 60, overlap: 50)
            }
        }
        for (c, consonant) in ["s", "n", "m"].enumerated() {
            var voice = Voice(frequency: 220, seed: UInt64(500 + c))
            voice.silence(lead)
            _ = voice.consonant(consonant, into: vowels[0].formants)
            _ = voice.consonant(consonant, into: vowels[0].formants)
            try add("_-\(consonant)", voice, ["- \(consonant)"] + (consonant == "s" ? ["- sh"] : []), offset: 30, boundary: lead + 0.01, length: 100, overlap: 5)
        }
        try sjis(oto).write(to: directory.appendingPathComponent("oto.ini"))
    }

    private static func presampINI(pad: String) -> String {
        """
        [VERSION]
        1.7
        [VOWEL]
        a=あ=あ,か,さ,た,な,ま,ら,ゃ=100
        i=い=い,き,し,ち,に,み,り=100
        u=う=う,く,す,つ,ぬ,む,る=100
        e=え=え,け,せ,て,ね,め,れ=100
        o=お=お,こ,そ,と,の,も,ろ=100
        [CONSONANT]
        k=か,き,く,け,こ=1
        s=さ,す,せ,そ=0
        sh=し=0
        t=た,ち,つ,て,と=1
        n=な,に,ぬ,ね,の=0
        m=ま,み,む,め,も=0
        r=ら,り,る,れ,ろ=1
        [PRIORITY]
        k,t,r,n
        [REPLACE]
        ka=か
        sya=し
        [ALIAS]
        VCPAD=\(pad)
        [NUM]
        @UNDERBAR@
        2
        [MUSTVC]
        1
        [CFLAGS]
        g0
        """.replacingOccurrences(of: "\n", with: "\r\n")
    }

    // MARK: Files

    /// Returns the lines for oto.ini.
    private static func writeSingles(to folder: URL, frequency: Double, suffix: String, rows: [(consonant: String, kana: [String])],
                                     writesFrequencyFiles: Bool) throws -> String {
        var oto = ""
        for (r, row) in rows.enumerated() {
            for (v, kana) in row.kana.enumerated() {
                var voice = Voice(frequency: frequency, seed: UInt64(r * 5 + v + 1))
                voice.silence(lead)
                let consonant = voice.consonant(row.consonant, into: vowels[v].formants)
                voice.vowel(vowels[v].formants, seconds: 0.7)
                voice.silence(0.05)
                try voice.file.data().write(to: folder.appendingPathComponent("\(kana).wav"))
                if writesFrequencyFiles, r % 2 == 1 {
                    try voice.frequencyFile.write(to: folder.appendingPathComponent("\(kana)_wav.frq"))
                }
                let preutter = consonant * 1000 + 15.5
                // Half of the entries give the cutoff from the end, half the length from the offset.
                let cutoff = v % 2 == 0 ? 80 : -(consonant * 1000 + 640)
                oto += "\(kana).wav=\(suffix.isEmpty ? "" : kana + suffix),\(lead * 1000 - 10),\(preutter + 60.25),\(cutoff),\(preutter),\(row.consonant.isEmpty ? 20 : 12.125)\r\n"
            }
        }
        return oto
    }

    private static func writeStrings(to folder: URL, frequency: Double) throws {
        var oto = ""
        for (r, row) in rows.enumerated() {
            // Every vowel leads into every other: a-a-i-a-u-e-a and so on.
            let order = [0, 0, 1, 0, 2, 3, 0, 4, 1, 1, 2, 2, 1, 3, 3, 1, 4, 4, 2, 4, 3, 2, 0, 3, 4, 0]
            var voice = Voice(frequency: frequency, seed: UInt64(100 + r))
            voice.silence(lead)
            let file = "_" + order.prefix(3).map { row.kana[$0] }.joined() + ".wav"
            var previous: Int?
            var seen: Set<String> = []
            for v in order {
                let boundary = voice.seconds
                let consonant = voice.consonant(row.consonant, into: vowels[v].formants)
                voice.vowel(vowels[v].formants, seconds: 0.45)
                let alias = "\(previous.map { vowels[$0].letter } ?? "-") \(row.kana[v])"
                if seen.insert(alias).inserted {
                    let offset = previous == nil ? boundary * 1000 - 10 : boundary * 1000 - 120
                    let preutter = (boundary + consonant) * 1000 - offset
                    let overlap = previous == nil ? 5 : 60
                    oto += "\(file)=\(alias),\(rounded(offset)),\(rounded(preutter + 80)),\(rounded(-(preutter + 330))),\(rounded(preutter)),\(overlap)\r\n"
                }
                previous = v
            }
            voice.silence(0.05)
            try voice.file.data().write(to: folder.appendingPathComponent(file))
        }
        try sjis(oto).write(to: folder.appendingPathComponent("oto.ini"))
    }

    private static func rounded(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }

    static func sjis(_ text: String) -> Data { text.data(using: .shiftJIS)! }

    private static func name(of tone: Int) -> String {
        ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"][tone % 12] + "\(tone / 12 - 1)"
    }
}

/// A source-filter synthesizer, just good enough to give analysis something voice-like.
private struct Voice {
    private static let rate = 44100.0
    private var samples: [Double] = []
    private var pitches: [Double] = []
    private var state = [(Double, Double)](repeating: (0, 0), count: 4)
    private var formants: [Double]?
    private var phase = 0.0
    private var random: UInt64
    private let frequency: Double

    init(frequency: Double, seed: UInt64) {
        self.frequency = frequency
        random = seed &* 0x9E37_79B9_7F4A_7C15
    }

    var seconds: Double { Double(samples.count) / Self.rate }

    var file: WaveFile {
        let peak = samples.map(abs).max() ?? 1
        return WaveFile(samples: samples.map { Float($0 / peak * 0.6) })
    }

    var frequencyFile: Data {
        let hop = 256
        var data = Data("FREQ0003".utf8)
        func append(_ value: some Any) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        append(Int32(hop))
        append(frequency)
        append((UInt64(0), UInt64(0)))
        append(Int32(samples.count / hop))
        for i in 0..<samples.count / hop {
            append(pitches[i * hop])
            append(samples[i * hop..<(i + 1) * hop].map(abs).reduce(0, +) / Double(hop))
        }
        return data
    }

    mutating func silence(_ seconds: Double) {
        let count = Int(seconds * Self.rate)
        for _ in 0..<count {
            append(voicing: 0, noise: 0.0005, formants: formants ?? [500, 1500, 2500, 3500])
        }
    }

    /// Returns its length in seconds.
    mutating func consonant(_ letter: String, into target: [Double]) -> Double {
        let start = samples.count
        switch letter {
        case "k", "t":
            for _ in 0..<Int(0.045 * Self.rate) { append(voicing: 0, noise: 0.0005, formants: target) }
            let burst: [Double] = letter == "k" ? [1500, 1800, 2600, 3600] : [2800, 3600, 4400, 5600]
            for i in 0..<Int(0.025 * Self.rate) { append(voicing: 0, noise: 0.5 * exp(-Double(i) / 400), formants: burst) }
        case "s":
            let count = Int(0.1 * Self.rate)
            for i in 0..<count {
                append(voicing: 0, noise: 0.35 * sin(.pi * Double(i) / Double(count)), formants: [4800, 5800, 7000, 8500])
            }
        case "n", "m":
            let murmur = [250, letter == "n" ? 1500.0 : 1000.0, 2300, 3300]
            for _ in 0..<Int(0.065 * Self.rate) { append(voicing: 0.4, noise: 0.002, formants: murmur) }
        case "r":
            for _ in 0..<Int(0.03 * Self.rate) { append(voicing: 0.25, noise: 0.002, formants: [350, 1500, 2100, 3300]) }
        default: break
        }
        return Double(samples.count - start) / Self.rate
    }

    mutating func vowel(_ target: [Double], seconds: Double) {
        let from = formants ?? target
        let glide = 0.05 * Self.rate
        for i in 0..<Int(seconds * Self.rate) {
            let t = min(1, Double(i) / glide)
            append(voicing: 1, noise: 0.01, formants: zip(from, target).map { $0 + ($1 - $0) * t })
        }
        formants = target
    }

    private mutating func append(voicing: Double, noise: Double, formants: [Double]) {
        let vibrato = 1 + 0.004 * sin(2 * .pi * 5.3 * Double(samples.count) / Self.rate)
        phase += frequency * vibrato / Self.rate
        var source = 0.0
        if phase >= 1 {
            phase -= 1
            source = 40 * voicing
        }
        // xorshift64
        random ^= random << 13
        random ^= random >> 7
        random ^= random << 17
        source += noise * (Double(random >> 11) / Double(1 << 53) * 2 - 1) * 8
        for (k, formant) in formants.enumerated() {
            let radius = exp(-.pi * (70 + 30 * Double(k)) / Self.rate)
            let y = source * (1 - radius) + 2 * radius * cos(2 * .pi * formant / Self.rate) * state[k].0 - radius * radius * state[k].1
            state[k] = (y, state[k].0)
            source = y
        }
        samples.append(source)
        pitches.append(voicing > 0 ? frequency * vibrato : 0)
    }
}
