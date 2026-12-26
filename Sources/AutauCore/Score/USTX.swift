// The format is that of OpenUtau (MIT, Copyright (c) 2014 StAkira): Format/USTx.cs, Ustx/UProject.cs, Ustx/UNote.cs
import Foundation

public enum USTXError: Error, Equatable {
    case notUSTX
}

/// Reads projects of OpenUtau.
enum USTX {
    /// A score for each track that has notes.
    static func parse(_ data: Data) throws -> SongFile.Song {
        let project = try YAML.parse(data)
        guard project["ustx_version"] != nil || project["voice_parts"] != nil else { throw USTXError.notUSTX }
        // "0.10" comes after "0.9".
        let version = (project["ustx_version"]?.text ?? "0.6").split(separator: ".").map { Int($0) ?? 0 }
        func isBefore(_ minor: Int) -> Bool { version.lexicographicallyPrecedes([0, minor]) }

        var tempos = (project["tempos"]?.items ?? []).compactMap { tempo in
            tempo["bpm"]?.number.map { TempoChange(position: tempo["position"]?.integer ?? 0, bpm: $0) }
        }
        if tempos.isEmpty {
            tempos = [TempoChange(position: 0, bpm: project["bpm"]?.number ?? 120)]
        }

        let tracks = project["tracks"]?.items ?? []
        func track(_ number: Int) -> YAML { tracks.indices.contains(number) ? tracks[number] : .null }
        /// What the numbers of voice colors stand for.
        func colors(of number: Int) -> [String] { (track(number)["voice_color_names"]?.items ?? []).map { $0.text ?? "" } }

        var omissions: Set<SongFile.Omission> = []
        var notes: [Int: [Note]] = [:]
        var drawn: [Int: [DrawnCurve.Point]] = [:]
        var curves: [Int: [CurveExpression: [DrawnCurve.Point]]] = [:]
        for part in project["voice_parts"]?.items ?? [] {
            let start = part["position"]?.integer ?? 0
            let number = part["track_no"]?.integer ?? 0
            for item in part["notes"]?.items ?? [] {
                notes[number, default: []].append(note(from: item, start: start, isOld: isBefore(5), colors: colors(of: number), omissions: &omissions))
            }
            for curve in part["curves"]?.items ?? [] {
                let name = curve["abbr"]?.text ?? "", expression = Self.curves[name], usual = expression?.usual ?? 0
                guard curve["ys"]?.items.contains(where: { $0.number ?? 0 != Double(usual) }) == true else { continue }
                guard name == "pitd" || expression != nil else {
                    omissions.insert(.otherCurves)
                    continue
                }
                let points = zip(curve["xs"]?.items ?? [], curve["ys"]?.items ?? []).map { x, y in
                    DrawnCurve.Point(tick: start + (x.integer ?? 0), value: (y.integer ?? 0).clamped(to: -10_000...10_000) - usual)
                }
                // Ends each part's curve before that of the next one.
                if let expression {
                    curves[number, default: [:]][expression, default: []] += DrawnCurve(points).points
                } else {
                    drawn[number, default: []] += DrawnCurve(points).points
                }
            }
        }

        // What OpenUtau calls a project that was given no name.
        let name = project["name"]?.text.flatMap { $0 == "New Project" ? nil : $0 } ?? ""
        let parts = notes.sorted { $0.key < $1.key }.map { number, trackNotes in
            let track = track(number)
            var score = Score(name: notes.count == 1 ? name : track["track_name"]?.text ?? "", tempos: tempos,
                              notes: trackNotes.sorted { $0.position < $1.position }, pitchDeviation: DrawnCurve(drawn[number] ?? []))
            for (expression, points) in curves[number] ?? [:] { score[expression] = DrawnCurve(points) }
            let ofTrack = (track["track_expressions"]?.items ?? []).compactMap { item in item["abbr"]?.text.map { ($0, item) } }
            for (abbreviation, descriptor) in (project["expressions"]?.entries ?? [:]).map({ ($0.key, $0.value) }) + ofTrack {
                guard let value = descriptor["custom_default_value"]?.number ?? descriptor["default_value"]?.number else { continue }
                if abbreviation == "clr" {
                    score.voiceColor = color(Int(clamping: Float(value)), of: colors(of: number), omissions: &omissions) ?? ""
                }
                guard let expression = expressions[abbreviation] else { continue }
                // OpenUtau's usual breath is 0, which stands for no change.
                let usual = expression == .breath ? 0 : expression.defaultValue
                score.defaultExpressions[expression] = Float(value) == usual ? nil : Float(value).clamped(to: expression.range)
            }
            return score
        }
        return SongFile.Song(parts: parts, omissions: omissions, singing: notes.keys.sorted().map { singing(of: track($0)) })
    }

    private static func singing(of track: YAML) -> SongFile.Singing {
        func name(_ key: String) -> String? { track["renderer_settings"]?[key]?.text.flatMap { $0.trimmed.isEmpty ? nil : $0.trimmed } }
        // Those for Japanese come to the same here, and there are none for other languages.
        let phonemizer = track["phonemizer"]?.text ?? ""
        let usesAliases: Bool? = phonemizer.hasSuffix("DefaultPhonemizer") ? true : phonemizer.contains("Japanese") ? false : nil
        return SongFile.Singing(renderer: name("renderer"), resampler: name("resampler"), wavtool: name("wavtool"), usesLyricsAsAliases: usesAliases)
    }

    private static let expressions: [String: NoteExpression] = [
        "vel": .velocity, "vol": .volume, "atk": .attack, "acc": .attack, "dec": .decay, "mod": .modulation,
        "gen": .gender, "bre": .breath, "lpf": .lowpass, "norm": .normalize, "shft": .toneShift, "alt": .alternate, "dir": .direct,
    ]

    private static let curves: [String: CurveExpression] = [
        "dyn": .dynamics, "genc": .gender, "tenc": .tension, "brec": .breathiness, "voic": .voicing, "grwc": .growl,
    ]

    private static func color(_ index: Int, of colors: [String], omissions: inout Set<SongFile.Omission>) -> String? {
        if colors.indices.contains(index) { return colors[index] }
        if index != 0 { omissions.insert(.voiceColor) }
        return nil
    }

    private static func note(from item: YAML, start: Int, isOld: Bool, colors: [String], omissions: inout Set<SongFile.Omission>) -> Note {
        var lyric = item["lyric"]?.text ?? ""
        if isOld, lyric.hasPrefix("...") {
            lyric = lyric.replacingOccurrences(of: "...", with: "+")
        }
        var note = Note(position: start + (item["position"]?.integer ?? 0), duration: item["duration"]?.integer ?? 0,
                        tone: item["tone"]?.integer ?? 0, lyric: lyric, tuning: item["tuning"]?.integer ?? 0,
                        snapsFirstPitchPoint: item["pitch"]?["snap_first"]?.bool ?? true)

        let points = (item["pitch"]?["data"]?.items ?? []).map { point in
            // Splines ("sp") are drawn as the usual curve.
            let shape: PitchPoint.Shape = switch point["shape"]?.text {
            case "l": .linear
            case "i": .sineIn
            case "o": .sineOut
            default: .sineInOut
            }
            return PitchPoint(x: Float(point["x"]?.number ?? 0), y: Float(point["y"]?.number ?? 0), shape: shape)
        }
        if points.count > 1 {
            note.pitchPoints = points.sorted { $0.x < $1.x }
        }

        if let vibrato = item["vibrato"] {
            func value(_ key: String, _ usual: Float) -> Float { vibrato[key]?.number.map { Float($0) } ?? usual }
            note.vibrato = Vibrato(length: value("length", 0), period: value("period", 175), depth: value("depth", 25), fadeIn: value("in", 10),
                                   fadeOut: value("out", 10), shift: value("shift", 0), drift: value("drift", 0),
                                   volumeLink: value("vol_link", 0))
        }

        // These are for each phoneme of the note. The first one stands for all, but what picks the recording of a consonant
        // is not for the note's own sound.
        let phonemes = (item["phoneme_expressions"]?.items ?? []).sorted { $0["index"]?.integer ?? 0 < $1["index"]?.integer ?? 0 }
        for phoneme in phonemes {
            guard let abbreviation = phoneme["abbr"]?.text, let value = phoneme["value"]?.number else { continue }
            let isMain = phoneme["index"]?.integer ?? 0 == 0
            if let expression = expressions[abbreviation] {
                guard isMain || ![.direct, .toneShift, .alternate].contains(expression) else { continue }
                note.expressions[expression] = note.expressions[expression] ?? Float(value).clamped(to: expression.range)
            } else if abbreviation == "clr", isMain {
                note.voiceColor = note.voiceColor ?? color(Int(clamping: Float(value)), of: colors, omissions: &omissions)
            }
        }
        for change in item["phoneme_overrides"]?.items ?? [] {
            func value(_ key: String) -> Float { change[key]?.number.map { Float($0) } ?? 0 }
            let index = change["index"]?.integer ?? 0, alias = change["phoneme"]?.text?.trimmed ?? ""
            let read = PhonemeChange(index: index, alias: alias.isEmpty ? nil : alias, offset: change["offset"]?.integer ?? 0,
                                     preutter: value("preutter_delta"), overlap: value("overlap_delta"),
                                     attackTime: value("attack_time_delta"), releaseTime: value("release_time_delta")).limited
            if !read.isEmpty, !note.phonemeChanges.contains(where: { $0.index == index }) { note.phonemeChanges.append(read) }
        }
        return note
    }
}
