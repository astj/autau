import Foundation

public enum MIDIFileError: Error, Equatable {
    case notMIDI
    case truncated
    /// Its times are in seconds instead of beats.
    case noBeats
}

/// Reads melodies from Standard MIDI Files.
public enum MIDIFile {
    private static let defaultLyric = "あ"

    /// A score for each track that has notes, or for each channel when there is only one track. Of notes that sound at
    /// the same time only one is kept, since a voice sings one at a time: the highest of a chord, else the last to start.
    public static func parse(_ data: Data) throws -> [Score] {
        var reader = Reader(bytes: [UInt8](data)[...])
        guard (try? reader.take(4))?.elementsEqual("MThd".utf8) == true else { throw MIDIFileError.notMIDI }
        var header = Reader(bytes: try reader.take(try reader.integer(4)))
        _ = try header.integer(2)
        let trackCount = try header.integer(2)
        let division = try header.integer(2)
        guard division > 0, division < 0x8000 else { throw MIDIFileError.noBeats }

        var tracks: [Track] = []
        while tracks.count < trackCount, !reader.bytes.isEmpty {
            let id = try reader.take(4)
            let size = try reader.integer(4)
            // Some programs leave a wrong size in the last chunk.
            let body = try reader.take(min(size, reader.bytes.count))
            if id.elementsEqual("MTrk".utf8) {
                tracks.append(try Track(Reader(bytes: body), ticksPerQuarter: division))
            }
        }

        // Tempos apply to all tracks, wherever they are written.
        var tempos = tracks.flatMap(\.tempos).sorted { $0.position < $1.position }
        if tempos.first?.position != 0 {
            tempos.insert(TempoChange(position: 0, bpm: 120), at: 0)
        }
        var scores: [Score] = []
        for track in tracks {
            let channels = tracks.count == 1 ? Dictionary(grouping: track.notes, by: \.channel).sorted { $0.key < $1.key }.map(\.value) : [track.notes]
            for notes in channels where !notes.isEmpty {
                scores.append(Score(name: track.name, tempos: tempos, notes: melody(of: notes, lyrics: track.lyrics)))
            }
        }
        return scores
    }

    private struct PlayedNote {
        var channel: Int
        var tone: Int
        var start: Int
        var end: Int
    }

    private static func melody(of played: [PlayedNote], lyrics: [Int: String]) -> [Note] {
        var notes: [Note] = []
        var hasLyric = false
        for note in played.sorted(by: { ($0.start, $1.tone) < ($1.start, $0.tone) }) {
            var lyric = lyrics[note.start]
            if var last = notes.popLast() {
                // Chords are rarely played at exactly the same time.
                if note.start - last.position < NoteLayout.minimumDuration {
                    if note.tone > last.tone {
                        last.tone = note.tone
                        last.duration = max(NoteLayout.minimumDuration, note.end - last.position)
                    }
                    if !hasLyric, let lyric {
                        last.lyric = lyric
                        hasLyric = true
                    }
                    notes.append(last)
                    continue
                }
                // A syllable goes on without a gap, however short its notes were played.
                last.duration = lyric == "+" ? note.start - last.position : min(last.duration, note.start - last.position)
                notes.append(last)
            } else if lyric == "+" {
                lyric = nil
            }
            hasLyric = lyric != nil
            notes.append(Note(position: note.start, duration: max(NoteLayout.minimumDuration, note.end - note.start), tone: note.tone,
                              lyric: lyric ?? defaultLyric))
        }
        return notes
    }

    private struct Track {
        var name = ""
        var tempos: [TempoChange] = []
        var lyrics: [Int: String] = [:]
        var notes: [PlayedNote] = []

        init(_ reader: Reader, ticksPerQuarter: Int) throws {
            var reader = reader
            var time = 0
            var noteStatus = 0
            /// Notes that sound, by channel and tone; the same one may be played again before it ends.
            var sounding: [Int: [Int]] = [:]
            var position: Int { (time * TimeAxis.ticksPerQuarter + ticksPerQuarter / 2) / ticksPerQuarter }

            events: while !reader.bytes.isEmpty {
                time += try reader.variableLength()
                // A status byte may be left out when it is the same as before. Some files do so even after a lyric.
                var status = noteStatus
                if let byte = reader.bytes.first, byte >= 0x80 {
                    status = try reader.integer(1)
                    if status < 0xF0 { noteStatus = status }
                }
                switch status {
                case 0xFF:
                    let type = try reader.integer(1)
                    let body = try reader.take(try reader.variableLength())
                    switch type {
                    case 0x03 where name.isEmpty: name = Self.text(body)
                    case 0x05:
                        let lyric = Self.text(body).trimmed
                        if !lyric.isEmpty {
                            // A hyphen is how notation programs continue a syllable.
                            lyrics[position] = lyric == "-" || lyric == "ー" ? "+" : lyric
                        }
                    case 0x2F: break events
                    case 0x51 where body.count == 3:
                        let microseconds = body.reduce(0) { $0 << 8 | Int($1) }
                        if microseconds > 0 {
                            tempos.append(TempoChange(position: position, bpm: 60_000_000 / Double(microseconds)))
                        }
                    default: break
                    }
                case 0xF0, 0xF7:
                    _ = try reader.take(try reader.variableLength())
                case 0x80..<0xF0:
                    let data1 = try reader.integer(1)
                    let data2 = (0xC0..<0xE0).contains(status) ? 0 : try reader.integer(1)
                    let key = (status & 0x0F) << 8 | data1
                    if status & 0xF0 == 0x90, data2 > 0 {
                        sounding[key, default: []].append(position)
                    } else if status & 0xE0 == 0x80, let start = sounding[key]?.first {
                        sounding[key]!.removeFirst()
                        notes.append(PlayedNote(channel: status & 0x0F, tone: data1, start: start, end: position))
                    }
                default:
                    throw MIDIFileError.truncated
                }
            }
            // Recordings that were cut off lack the ends of their last notes.
            for (key, starts) in sounding {
                notes += starts.map { PlayedNote(channel: key >> 8, tone: key & 0xFF, start: $0, end: position) }
            }
        }

        private static func text(_ bytes: ArraySlice<UInt8>) -> String {
            // The format does not say which encoding.
            String(bytes: bytes, encoding: .utf8) ?? TextDecoding.decode(Data(bytes), as: .shiftJIS)
        }
    }

    private struct Reader {
        var bytes: ArraySlice<UInt8>

        mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count <= bytes.count else { throw MIDIFileError.truncated }
            defer { bytes = bytes.dropFirst(count) }
            return bytes.prefix(count)
        }

        mutating func integer(_ size: Int) throws -> Int { try take(size).reduce(0) { $0 << 8 | Int($1) } }

        mutating func variableLength() throws -> Int {
            var value = 0
            for _ in 0..<4 {
                let byte = try integer(1)
                value = value << 7 | byte & 0x7F
                if byte < 0x80 { return value }
            }
            throw MIDIFileError.truncated
        }
    }
}
