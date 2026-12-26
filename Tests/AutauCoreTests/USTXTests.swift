import Foundation
import Testing
@testable import AutauCore

struct YAMLTests {
    private func parse(_ text: String) throws -> YAML { try YAML.parse(Data(text.utf8)) }
    private func plain(_ text: String) -> YAML { .scalar(text, isQuoted: false) }

    @Test func blocks() throws {
        let text = "\u{FEFF}# made by hand\r\n---\r\na: 1 # one\r\nb:\r\n- x\r\n-\r\n- k: v\r\n  l:\r\n    - 2\r\n- - 3\r\n  - 4\r\nc:\r\nd:\r\n  e: f g\r\n   h\r\n...\r\n"
        #expect(try parse(text) == .mapping([
            "a": plain("1"),
            "b": .sequence([plain("x"), .null, .mapping(["k": plain("v"), "l": .sequence([plain("2")])]), .sequence([plain("3"), plain("4")])]),
            "c": .null, "d": .mapping(["e": plain("f g h")]),
        ]))
    }

    @Test func flow() throws {
        #expect(try parse("a: {x: -5, 'y': \"0\", z: , w}\nb: [1, [2, 3],\n  {k: v}, ]\nc: []") == .mapping([
            "a": .mapping(["x": plain("-5"), "y": .scalar("0", isQuoted: true), "z": .null, "w": .null]),
            "b": .sequence([plain("1"), .sequence([plain("2"), plain("3")]), .mapping(["k": plain("v")])]), "c": .sequence([]),
        ]))
    }

    @Test(arguments: [
        (#"あ"#, "あ"), (#""-@""#, "-@"), (#"'it''s'"#, "it's"), (#""\t- a\"\\""#, "\t- a\"\\"), (#""\u3042\x41\uD83D\uDE00""#, "あA😀"), (#"a#b"#, "a#b"),
        (#"a:b"#, "a:b"), (#""null""#, "null"), ("\"one\n  two\n\n  three\"", "one two\nthree"), ("|-\n  one\n    two\n\n  three", "one\n  two\n\nthree"),
        (">\n  one\n  two\n", "one two"), (#""""#, ""), ("-,", "-,"), ("+~", "+~"),
    ]) func scalars(written: String, text: String) throws {
        #expect(try parse("lyric: \(written)\nnext: 1") == .mapping(["lyric": .scalar(text, isQuoted: "\"'|>".contains(written.first!)), "next": plain("1")]))
        let nested = try parse("- lyric: \(written.replacingOccurrences(of: "\n", with: "\n  "))\n  next: 1")
        #expect(nested.items.first?["next"]?.integer == 1 && (nested.items.first?["lyric"]?.text ?? "") == text)
    }

    @Test func meanings() throws {
        let values = try parse("a: null\nb: ~\nc: 'null'\nd: 1.5\ne: 1e400\nf: true\ng: x")
        #expect(values["a"] == nil && values["b"] == nil && values["c"]?.text == "null")
        #expect(values["d"]?.number == 1.5 && values["d"]?.integer == 1 && values["e"]?.number == nil)
        #expect(values["f"]?.bool == true && values["g"]?.number == nil && values["g"]?["h"] == nil)
    }

    @Test(arguments: ["a: 1\n  b: 2", "a: [1", "a: {b: 1", "a: \"x", "- a\nb: 1", "a: 1\nb", "a: 'x' y", "[1 [2]]", #"a: "\q""#, #"a: "\u12""#])
    func mistakes(_ text: String) {
        #expect(throws: YAMLError.self) { try parse(text) }
    }

    @Test func depth() {
        #expect(throws: YAMLError.tooDeep) { try parse(String(repeating: "[", count: 100_000)) }
        #expect(throws: YAMLError.tooDeep) { try parse(String(repeating: "- ", count: 100_000)) }
        #expect(throws: YAMLError.tooDeep) { try parse((0..<1000).map { String(repeating: " ", count: $0) + "a:\n" }.joined()) }
    }
}

struct USTXTests {
    /// Laid out as OpenUtau writes it.
    static let sample = """
    name: New Project
    comment: ''
    output_dir: Vocal
    cache_dir: UCache
    ustx_version: "0.10"
    key: 0
    expressions:
      vel:
        name: velocity
        abbr: vel
        type: Numerical
        min: 0
        max: 200
        default_value: 100
        is_flag: false
        flag: ''
      bre:
        name: breath
        abbr: bre
        type: Numerical
        min: 0
        max: 100
        default_value: 0
        is_flag: true
        flag: B
      gen:
        name: gender
        abbr: gen
        default_value: 0
        custom_default_value: 12
        is_flag: true
        flag: g
    exp_selectors:
    - dyn
    - pitd
    exp_primary: 0
    time_signatures:
    - bar_position: 0
      beat_per_bar: 4
      beat_unit: 4
    tempos:
    - position: 0
      bpm: 136
    - position: 1920
      bpm: 90.5
    tracks:
    - singer: 'C:\\Voices\\x'
      phonemizer: OpenUtau.Plugin.Builtin.JapaneseVCVPhonemizer
      renderer_settings:
        renderer: WORLDLINE-R
      track_name: 主旋律
      track_expressions: []
      voice_color_names:
      - ''
    - track_name: ハモリ
      track_expressions:
      - name: gender
        abbr: gen
        default_value: -20
    voice_parts:
    - duration: 1920
      name: New Part
      comment: ''
      track_no: 0
      position: 480
      notes:
      - position: 0
        duration: 480
        tone: 60
        lyric: か
        pitch:
          data:
          - {x: 25, y: 0, shape: l}
          - {x: -40, y: -3.5, shape: io}
          snap_first: false
        vibrato: {length: 60, period: 180, depth: 30, in: 20, out: 15, shift: 5, drift: -10, vol_link: 0}
        tuning: 7
        phoneme_expressions:
        - {index: 1, abbr: vel, value: 80}
        - {index: 0, abbr: vel, value: 140}
        - {index: 0, abbr: bre, value: 30}
        phoneme_overrides: []
      - position: 480
        duration: 240
        tone: 62
        lyric: "+~"
        pitch:
          data:
          - {x: -40, y: 0, shape: io}
          - {x: 40, y: 0, shape: io}
          snap_first: true
        vibrato: {length: 0, period: 175, depth: 25, in: 10, out: 10, shift: 0, drift: 0, vol_link: 0}
        tuning: 0
        phoneme_expressions: []
        phoneme_overrides: []
      curves: []
    - duration: 1920
      name: New Part
      track_no: 1
      position: 0
      notes:
      - position: 240
        duration: 480
        tone: 64
        lyric: ら
    - duration: 960
      name: earlier
      track_no: 0
      position: 0
      notes:
      - position: 0
        duration: 480
        tone: 59
        lyric: null
    wave_parts: []

    """

    @Test func readsTracks() throws {
        let song = try USTX.parse(Data(Self.sample.utf8))
        #expect(song.omissions.isEmpty)
        #expect(song.parts.map(\.name) == ["主旋律", "ハモリ"])
        #expect(song.parts.map(\.defaultExpressions) == [[.gender: 12], [.gender: -20]])
        let main = song.parts[0]
        #expect(main.tempos == [TempoChange(position: 0, bpm: 136), TempoChange(position: 1920, bpm: 90.5)])
        #expect(main.notes == [
            Note(position: 0, duration: 480, tone: 59, lyric: ""),
            Note(position: 480, duration: 480, tone: 60, lyric: "か", tuning: 7,
                 pitchPoints: [PitchPoint(x: -40, y: -3.5), PitchPoint(x: 25, y: 0, shape: .linear)], snapsFirstPitchPoint: false,
                 vibrato: Vibrato(length: 60, period: 180, depth: 30, fadeIn: 20, fadeOut: 15, shift: 5, drift: -10),
                 expressions: [.velocity: 140, .breath: 30]),
            Note(position: 960, duration: 240, tone: 62, lyric: "+~"),
        ])
        #expect(song.singing == [SongFile.Singing(renderer: "WORLDLINE-R", usesLyricsAsAliases: false), SongFile.Singing()])
        #expect(song.parts[1].notes == [Note(position: 240, duration: 480, tone: 64, lyric: "ら")])
    }

    @Test func readsOldVersions() throws {
        let old = "ustx_version: 0.4\nbpm: 95\nvoice_parts:\n- track_no: 0\n  notes:\n  - {position: 0, duration: 480, tone: 60, lyric: ...}\n"
        let song = try USTX.parse(Data(old.utf8))
        #expect(song.parts[0].tempos == [TempoChange(position: 0, bpm: 95)])
        #expect(song.parts[0].notes.map(\.lyric) == ["+"])
    }

    @Test func readsThePitchOfAllParts() throws {
        let text = """
        ustx_version: "0.7"
        voice_parts:
        - track_no: 0
          position: 480
          notes:
          - {position: 0, duration: 480, tone: 60, lyric: a}
          curves:
          - xs: [0, 100]
            ys: [0, 40]
            abbr: pitd
        - track_no: 0
          position: 1920
          notes:
          - {position: 0, duration: 480, tone: 60, lyric: a}
          curves:
          - xs: [10, 20]
            ys: [-30, 0]
            abbr: pitd
        """
        let curve = try USTX.parse(Data(text.utf8)).parts[0].pitchDeviation
        #expect([480, 530, 580, 581, 1000, 1929, 1930, 1935, 1940].map(curve.value) == [0, 20, 40, 0, 0, 0, -30, -15, 0])
    }

    @Test func saysWhatIsLeftOut() throws {
        let start = "ustx_version: \"0.7\"\nvoice_parts:\n- track_no: 0\n"
        func omissions(_ rest: String) throws -> Set<SongFile.Omission> { try USTX.parse(Data((start + rest).utf8)).omissions }
        #expect(try omissions("  curves:\n  - xs: [0, 5]\n    ys: [0, 20]\n    abbr: pitd\n  - xs: [0]\n    ys: [3]\n    abbr: shfc") == [.otherCurves])
        #expect(try omissions("  curves:\n  - xs: [0]\n    ys: [0]\n    abbr: pitd").isEmpty)
        #expect(try omissions("  notes:\n  - lyric: a\n    phoneme_expressions:\n    - {index: 0, abbr: clr, value: 2}") == [.voiceColor])
    }

    @Test func readsCurvesAndPhonemes() throws {
        let text = """
        ustx_version: "0.7"
        voice_parts:
        - track_no: 0
          position: 480
          notes:
          - position: 0
            duration: 480
            tone: 60
            lyric: a
            vibrato: {length: 50, period: 175, depth: 25, in: 10, out: 10, shift: 0, drift: 0, vol_link: -40}
            phoneme_overrides:
            - {index: 1, offset: -30, preutter_delta: 12.5, overlap_delta: -4}
            - {index: 0, phoneme: " あ ", attack_time_delta: 3, release_time_delta: 7}
            - {index: 0, offset: 99}
            - {index: 2}
          curves:
          - {abbr: dyn, xs: [0, 100], ys: [-240, 20]}
          - {abbr: voic, xs: [0, 10], ys: [100, 40]}
          - {abbr: genc, xs: [0, 10], ys: [0, 0]}
          - {abbr: grwc, xs: [0, 10], ys: [0, 50]}
        """
        let song = try USTX.parse(Data(text.utf8)), score = song.parts[0]
        #expect(song.omissions.isEmpty)
        #expect(score.notes[0].vibrato.volumeLink == 40)
        #expect(score.notes[0].phonemeChanges == [PhonemeChange(index: 1, offset: -30, preutter: 12.5, overlap: -4),
                                                  PhonemeChange(index: 0, alias: "あ", attackTime: 3, releaseTime: 7)])
        #expect([479, 480, 530, 580, 581].map(score[.dynamics].value) == [0, -240, -110, 20, 0])
        #expect([480, 485, 490, 491].map(score[.voicing].value) == [0, -30, -60, 0])
        #expect(Set(score.curves.keys) == [.dynamics, .voicing, .growl])
        #expect([480, 485, 490, 491].map(score[.growl].value) == [0, 25, 50, 0])
        let read = try JSONDecoder().decode(Score.self, from: JSONEncoder().encode(score))
        #expect(read == score)
    }

    /// What picks the recording of a consonant is not for the note's own sound.
    @Test func expressionsOfConsonants() throws {
        let expressions = [("dir", 1), ("shft", 3), ("alt", 2), ("clr", 1), ("gen", 20)].map { "{index: 1, abbr: \($0.0), value: \($0.1)}" }
        let text = "ustx_version: '0.7'\ntracks:\n- voice_color_names: ['', 強]\nvoice_parts:\n- track_no: 0\n  notes:\n"
            + "  - {position: 0, duration: 480, tone: 60, lyric: a, phoneme_expressions: [\(expressions.joined(separator: ", "))]}\n"
        let note = try USTX.parse(Data(text.utf8)).parts[0].notes[0]
        #expect(note.expressions == [.gender: 20] && note.voiceColor == nil)
    }

    @Test func readsWhatSings() throws {
        let text = "ustx_version: '0.7'\ntracks:\n- phonemizer: OpenUtau.Core.DefaultPhonemizer\n  renderer_settings: {renderer: CLASSIC, resampler: hifisampler, wavtool: ''}\n"
            + "voice_parts:\n- track_no: 0\n  notes:\n  - {position: 0, duration: 480, tone: 60, lyric: a}\n"
        #expect(try USTX.parse(Data(text.utf8)).singing == [SongFile.Singing(renderer: "CLASSIC", resampler: "hifisampler", usesLyricsAsAliases: true)])
    }

    @Test func readsVoiceColors() throws {
        let text = """
        ustx_version: "0.7"
        tracks:
        - voice_color_names: ['', 強, 囁]
          track_expressions:
          - {abbr: clr, type: Options, default_value: 0, custom_default_value: 2}
          - {abbr: shft, default_value: 0, custom_default_value: -3}
        voice_parts:
        - track_no: 0
          notes:
          - {position: 0, duration: 480, tone: 60, lyric: a}
          - lyric: b
            position: 480
            phoneme_expressions:
            - {index: 1, abbr: clr, value: 0}
            - {index: 0, abbr: clr, value: 1}
            - {index: 0, abbr: alt, value: 2}
          - lyric: c
            position: 960
            phoneme_expressions:
            - {index: 0, abbr: clr, value: 0}
        """
        let song = try USTX.parse(Data(text.utf8))
        #expect(song.omissions.isEmpty && song.parts[0].voiceColor == "囁" && song.parts[0].defaultExpressions == [.toneShift: -3])
        #expect(song.parts[0].notes.map(\.voiceColor) == [nil, "強", ""] && song.parts[0].notes[1].expressions == [.alternate: 2])
    }

    @Test func refusesOtherFiles() throws {
        #expect(throws: USTXError.notUSTX) { try USTX.parse(Data("a: 1".utf8)) }
        #expect(throws: USTXError.notUSTX) { try USTX.parse(Data()) }
        #expect(throws: (any Error).self) { try USTX.parse(Data([0xFF, 0, 0x5B])) }
    }

    @Test func namesOfFiles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).ustx")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("name: New Project\nustx_version: 0.6\nvoice_parts:\n- notes:\n  - {position: 0, duration: 480, tone: 60, lyric: a}".utf8).write(to: url)
        #expect(try SongFile.load(contentsOf: url).parts.map(\.name) == [url.deletingPathExtension().lastPathComponent])
        try Data("ustx_version: 0.6\nvoice_parts: []".utf8).write(to: url)
        #expect(throws: SongFile.Failure.self) { try SongFile.load(contentsOf: url) }
    }
}
