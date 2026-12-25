// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Classic/Ust.cs, Classic/UstNote.cs, Classic/Flags
import Foundation

public enum USTError: Error, Equatable {
    /// The file has no `[#…]` block at all.
    case notUST
}

/// Reads UTAU Sequence Text.
public enum UST {
    public static func load(contentsOf url: URL) throws -> Score {
        var score = try parse(Data(contentsOf: url))
        if score.name.isEmpty {
            score.name = url.deletingPathExtension().lastPathComponent
        }
        return score
    }

    public static func parse(_ data: Data) throws -> Score {
        try parse(TextDecoding.decode(data, as: declaredEncoding(of: data)))
    }

    /// A `Charset=` line near the top names the encoding; plain UTAU files are Shift-JIS.
    private static func declaredEncoding(of data: Data) -> String.Encoding {
        let head = String(decoding: data.prefix(4096), as: UTF8.self)
        for line in head.iniLines.prefix(10) {
            let line = line.trimmed
            if line.hasPrefix("Charset=") {
                return TextDecoding.encoding(named: String(line.dropFirst("Charset=".count))) ?? .shiftJIS
            }
        }
        return .shiftJIS
    }

    private struct Block {
        var header: String
        var lines: [String] = []
        /// `key=value` lines; others are ignored.
        var fields: [(key: String, value: String)] {
            lines.compactMap { line in line.splitOnce("=").map { ($0.0.trimmed, $0.1) } }
        }
    }

    static func parse(_ text: String) throws -> Score {
        var blocks: [Block] = []
        for line in text.iniLines {
            let line = line.trimmed
            if line.hasPrefix("[#"), let end = line.firstIndex(of: "]") {
                blocks.append(Block(header: String(line[line.index(line.startIndex, offsetBy: 2)..<end])))
            } else if !line.isEmpty, !blocks.isEmpty {
                blocks[blocks.count - 1].lines.append(line)
            }
        }
        if blocks.isEmpty {
            throw USTError.notUST
        }

        var score = Score()
        var tuningFlagUnit = 10
        for (key, value) in blocks.first(where: { $0.header == "SETTING" })?.fields ?? [] {
            switch key {
            case "Tempo":
                if let bpm = parseNumber(value) {
                    score.tempos[0].bpm = Double(Float(bpm))
                }
            case "ProjectName": score.name = value.trimmed
            case "VoiceDir": score.voiceDirectory = value.trimmed
            case "Tool2": tuningFlagUnit = tuningUnit(ofResampler: value.trimmed)
            case "Flags":
                for flag in parseFlags(value.trimmed) {
                    if let expression = NoteExpression(flag: flag.key) {
                        score.defaultExpressions[expression] = Float(flag.value).clamped(to: expression.range)
                    }
                }
            default: break
            }
        }

        // Some files carry a broken song tempo (UTAU's "500k" bug) and the real one on the first note that has any.
        var needsTempoFix = score.tempos[0].bpm <= 0 || score.tempos[0].bpm > 1000
        var lastPosition = 0
        var lastEnd = 0
        // PREV and NEXT, which plugins see, are not notes of the song.
        for block in blocks where Int(block.header) != nil {
            var note = Note(position: lastEnd, duration: 0, tone: 0, lyric: "a")
            var tempo: Double?
            parseNote(block.fields, into: &note, tempo: &tempo, lastPosition: lastPosition, lastEnd: lastEnd,
                      tuningFlagUnit: tuningFlagUnit, defaults: score.defaultExpressions)
            lastPosition = note.position
            lastEnd = note.end
            if note.lyric.lowercased() != "r" {
                score.notes.append(note)
            }
            if let tempo {
                if needsTempoFix {
                    score.tempos[0].bpm = tempo
                    needsTempoFix = false
                } else {
                    score.tempos.append(TempoChange(position: note.position, bpm: tempo))
                }
            }
        }
        for i in score.notes.indices where i == 0 || score.notes[i].position > score.notes[i - 1].end {
            score.notes[i].snapsFirstPitchPoint = false
        }
        return score
    }

    private static func parseNote(_ fields: [(key: String, value: String)], into note: inout Note, tempo: inout Double?,
                                  lastPosition: Int, lastEnd: Int, tuningFlagUnit: Int, defaults: [NoteExpression: Float]) {
        var length: Int?, delta: Int?, duration: Int?
        var pbs = "", pbw = "", pby = "", pbm = ""
        var flags = ""

        func set(_ expression: NoteExpression, _ value: Int) {
            let value = Float(value)
            if value != defaults[expression] ?? expression.defaultValue {
                note.expressions[expression] = value.clamped(to: expression.range)
            } else {
                note.expressions[expression] = nil
            }
        }

        for (key, value) in fields {
            let number = parseNumber(value).map { Int(clamping: Float($0)) }
            switch key {
            case "Length": length = number ?? length
            case "Delta": delta = number ?? delta
            case "Duration": duration = number ?? duration
            case "Lyric":
                note.lyric = value.hasPrefix("?") ? String(value.dropFirst()) : value
                if note.lyric.hasPrefix("!") {
                    note.lyric = "[\(note.lyric.dropFirst())]"
                }
            case "NoteNum": note.tone = number ?? note.tone
            case "Velocity": number.map { set(.velocity, $0) }
            case "Intensity": number.map { set(.volume, $0) }
            case "Modulation": number.map { set(.modulation, $0) }
            case "PBS": pbs = value
            case "PBW": pbw = value
            case "PBY": pby = value
            case "PBM": pbm = value
            case "VBR": note.vibrato = parseVibrato(value)
            case "Tempo": tempo = parseNumber(value).map { Double(Float($0)) } ?? tempo
            case "Flags": flags = value
            default: break
            }
        }

        // Up to UST 1.2 notes and rests follow each other. In 2.0, Delta is the distance from the start of the
        // note before and Duration the sounding part of Length.
        if let delta, let duration, length != nil {
            note.position = lastPosition + delta
            note.duration = duration
        } else if let length {
            note.position = lastEnd
            note.duration = length
        }

        for flag in parseFlags(flags) {
            if flag.key == "t" {
                note.tuning = flag.value * tuningFlagUnit
            } else if let expression = NoteExpression(flag: flag.key) {
                set(expression, flag.value)
            }
        }
        if let points = parsePitchBend(start: pbs, widths: pbw, heights: pby, modes: pbm, from: note.pitchPoints) {
            note.pitchPoints = points
        }
    }

    /// Resamplers disagree on the unit of the `t` flag: a cent, or ten.
    private static func tuningUnit(ofResampler name: String) -> Int {
        ["resampler", "doppeltler", "f2resamp", "moresampler"].contains { name.hasPrefix($0) } ? 1 : 10
    }

    private static func parsePitchBend(start: String, widths: String, heights: String, modes: String,
                                       from defaults: [PitchPoint]) -> [PitchPoint]? {
        func numbers(_ text: String) -> [Float] {
            text.trimmed.isEmpty ? [] : text.split(separator: ",", omittingEmptySubsequences: false).map { Float(parseNumber($0) ?? 0) }
        }
        var points = defaults
        if !start.trimmed.isEmpty {
            let parts = start.split(separator: start.contains(";") ? ";" : ",", omittingEmptySubsequences: false)
                .map { Float(parseNumber($0) ?? 0) }
            points[0] = PitchPoint(x: parts[0], y: parts.count > 1 ? parts[1] : 0)
        }
        var x = points[0].x
        let w = numbers(widths)
        let y = numbers(heights)
        if !w.isEmpty, y.isEmpty, w.count == points.count - 1 {
            for i in w.indices {
                x += w[i]
                points[i + 1].x = x
            }
        } else if w.isEmpty, !y.isEmpty, y.count == points.count - 1 {
            for i in y.indices {
                points[i + 1].y = y[i]
            }
        } else if !w.isEmpty || !y.isEmpty {
            points.removeSubrange(1...)
            for i in w.indices {
                x += w[i]
                points.append(PitchPoint(x: x, y: i < y.count ? y[i] : 0))
            }
        }
        if !modes.trimmed.isEmpty {
            for (i, mode) in modes.split(separator: ",", omittingEmptySubsequences: false).enumerated() where i < points.count {
                points[i].shape = switch mode {
                case "s": .linear
                case "r": .sineOut
                case "j": .sineIn
                default: .sineInOut
                }
            }
        }
        return points.count > 1 ? points : nil
    }

    private static func parseVibrato(_ text: String) -> Vibrato {
        let values = text.split(separator: ",", omittingEmptySubsequences: false).map { Float(parseNumber($0) ?? 0) }
        func value(_ index: Int, _ fallback: Float) -> Float { index < values.count ? values[index] : fallback }
        return Vibrato(length: value(0, 0), period: value(1, 175), depth: value(2, 25), fadeIn: value(3, 10),
                       fadeOut: value(4, 10), shift: value(5, 0), drift: value(6, 0))
    }

    /// Splits a flag string such as "g-5B30Y0" into names and values. `N`, `e` and `u` never take a value.
    static func parseFlags(_ text: String) -> [(key: String, value: Int)] {
        var flags: [(key: String, value: Int)] = []
        var key = "", value = ""
        func flush() {
            if !key.isEmpty {
                flags.append((key, (Int(value) ?? 0).clamped(to: -1_000_000...1_000_000)))
            }
            key = ""
            value = ""
        }
        for character in text {
            if character == "-" || character == "+" || character.isASCII && character.isNumber {
                value.append(character)
            } else if character.isLetter || character == "/" {
                if !value.isEmpty {
                    flush()
                }
                if key.isEmpty, "Neu".contains(character) {
                    flags.append((String(character), 0))
                } else {
                    key.append(character)
                }
            }
        }
        flush()
        return flags
    }
}
