// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Classic/VoicebankLoader.cs, Classic/ClassicSinger.cs
import Foundation
import Yams

/// A UTAU voicebank folder.
public struct Voicebank: Sendable {
    public let directory: URL
    public private(set) var name: String
    public private(set) var author: String?
    public private(set) var voice: String?
    public private(set) var web: String?
    public private(set) var version: String?
    /// Icon, relative to `directory`.
    public private(set) var image: String?
    /// Every usable alias, in file order.
    public private(set) var otos: [Oto] = []
    public private(set) var subbanks: [Subbank] = []
    /// In the order of OpenUtau, which has the main one, "", first.
    public private(set) var voiceColors: [String] = []
    /// Whether any of the colors has other sounds for other pitches.
    public private(set) var hasPitches = false
    /// The highest number that sounds have behind their name where there is one without, as in "か" and "か2"; 0 without any.
    public private(set) var alternateCount = 0
    /// Lines and files that could not be used, for showing to the user.
    public private(set) var problems: [String] = []

    private(set) var presamp = Presamp.standard
    private var otoByAlias: [String: Oto] = [:]

    public init(directory: URL) throws {
        self.directory = directory
        name = directory.lastPathComponent
        guard let entries = DirectoryListing(directory) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: directory])
        }

        var config = Config()
        if let file = entries.file(named: "character.yaml") {
            do {
                config = try YAMLDecoder().decode(Config.self, from: TextDecoding.decode(Data(contentsOf: file), as: .utf8))
            } catch {
                problems.append("character.yaml: \(error)")
            }
        }
        let encoding = config.textFileEncoding.flatMap(TextDecoding.encoding(named:)) ?? .shiftJIS
        if let file = entries.file(named: "character.txt") {
            readCharacterText(try TextDecoding.decode(Data(contentsOf: file), as: encoding))
        }
        name = config.name?.nonEmpty ?? name
        author = config.author?.nonEmpty ?? author
        voice = config.voice?.nonEmpty ?? voice
        web = config.web?.nonEmpty ?? web
        version = config.version?.nonEmpty ?? version
        image = config.image?.nonEmpty ?? image

        subbanks = (config.subbanks ?? []).map { subbank in
            Subbank(color: subbank.color ?? "", prefix: subbank.prefix ?? "", suffix: subbank.suffix ?? "",
                    tones: Set((subbank.toneRanges ?? []).compactMap(MusicMath.toneRange).joined()))
        }
        if subbanks.isEmpty {
            if let file = entries.file(named: "prefix.map") {
                subbanks += try Self.readPrefixMap(TextDecoding.decode(Data(contentsOf: file), as: encoding), color: "")
            }
            // One more map per voice color, as presamp has it.
            if let folder = entries.folder(named: "prefix"), let maps = DirectoryListing(folder) {
                for file in maps.files where file.pathExtension.lowercased() == "map" {
                    subbanks += try Self.readPrefixMap(TextDecoding.decode(Data(contentsOf: file), as: encoding),
                                                       color: file.deletingPathExtension().lastPathComponent)
                }
            }
        }
        if subbanks.isEmpty {
            subbanks = [Subbank(color: "", prefix: "", suffix: "", tones: [])]
        }
        // The longest prefix and suffix match first, or the bare bank would take every alias.
        subbanks = subbanks.enumerated().sorted {
            let lengths = ($0.element.affixLength, $1.element.affixLength)
            return lengths.0 != lengths.1 ? lengths.0 > lengths.1 : $0.offset < $1.offset
        }.map(\.element)

        if let file = entries.file(named: "presamp.ini") {
            // Newer ones are in UTF-8, whatever the rest of the voicebank uses.
            let data = try Data(contentsOf: file)
            presamp = Presamp(TextDecoding.decode(data, as: String(data: data, encoding: .utf8) == nil ? encoding : .utf8))
        }

        readOtos(in: directory, listing: entries, encoding: encoding, useFilenameAsAlias: config.useFilenameAsAlias ?? false)
        for oto in otos where otoByAlias[oto.alias] == nil {
            otoByAlias[oto.alias] = oto
        }
        voiceColors = Set(subbanks.map(\.color)).sorted()
        hasPitches = Dictionary(grouping: subbanks, by: \.color).values.contains { $0.count > 1 }
        let phonetics = Set(otos.map(\.phonetic))
        for name in phonetics where name.last?.isASCII == true && name.last!.isNumber {
            let digits = name.reversed().prefix { $0.isASCII && $0.isNumber }.count
            if let number = Int(name.suffix(digits)), Self.alternates.contains(number), phonetics.contains(String(name.dropLast(digits))) {
                alternateCount = max(alternateCount, number)
            }
        }
    }

    private static let alternates = 1...Int(NoteExpression.alternate.range.upperBound)

    // MARK: Lookup

    public func oto(alias: String) -> Oto? { otoByAlias[alias] }

    /// The alias for a lyric at a pitch: that of the color's subbank, else the main one's, else the lyric itself.
    public func oto(lyric: String, tone: Int, color: String = "") -> Oto? {
        for color in color.isEmpty ? [""] : [color, ""] {
            if let subbank = subbanks.first(where: { $0.color == color && $0.tones.contains(tone) }),
               let oto = otoByAlias[subbank.prefix + lyric + subbank.suffix] {
                return oto
            }
        }
        return otoByAlias[lyric]
    }

    // MARK: Reading

    /// The parts of character.yaml that are used.
    private struct Config: Decodable {
        struct Subbank: Decodable {
            var color: String?, prefix: String?, suffix: String?
            var toneRanges: [String]?
            enum CodingKeys: String, CodingKey {
                case color, prefix, suffix
                case toneRanges = "tone_ranges"
            }
        }
        var name: String?, author: String?, voice: String?, web: String?, version: String?, image: String?
        var textFileEncoding: String?
        var subbanks: [Subbank]?
        var useFilenameAsAlias: Bool?
        enum CodingKeys: String, CodingKey {
            case name, author, voice, web, version, image, subbanks
            case textFileEncoding = "text_file_encoding"
            case useFilenameAsAlias = "use_filename_as_alias"
        }
    }

    private mutating func readCharacterText(_ text: String) {
        var hasName = false
        for line in text.iniLines {
            let line = line.trimmed
            guard let (key, value) = line.splitOnce("=") ?? line.splitOnce(":") ?? line.splitOnce("：") else { continue }
            let trimmed = value.trimmed
            switch key.trimmed.lowercased() {
            case "name":
                name = trimmed.nonEmpty ?? name
                hasName = true
            case "名前" where !hasName: name = trimmed.nonEmpty ?? name
            case "image": image = trimmed
            case "author", "created by": author = trimmed
            case "web": web = trimmed
            case "version": version = trimmed
            case let key where key.hasPrefix("voice") || key == "cv": voice = trimmed
            default: break
            }
        }
    }

    private static func readPrefixMap(_ text: String, color: String) -> [Subbank] {
        var subbanks: [Subbank] = []
        for line in text.iniLines {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 3, let tone = MusicMath.tone(named: fields[0]), (0..<MusicMath.toneCount).contains(tone) else { continue }
            let suffix = color + fields[2]
            if let index = subbanks.firstIndex(where: { $0.prefix == fields[1] && $0.suffix == suffix }) {
                subbanks[index].tones.insert(tone)
            } else {
                subbanks.append(Subbank(color: color, prefix: fields[1], suffix: suffix, tones: [tone]))
            }
        }
        return subbanks
    }

    private mutating func readOtos(in folder: URL, listing: DirectoryListing, encoding: String.Encoding, useFilenameAsAlias: Bool) {
        if let file = listing.file(named: "oto.ini"), let data = try? Data(contentsOf: file) {
            let place = folder == directory ? "oto.ini" : folder.lastPathComponent + "/oto.ini"
            var found: [Oto] = []
            for (number, line) in TextDecoding.decode(data, as: Self.declaredEncoding(of: data) ?? encoding).iniLines.enumerated() {
                let line = line.trimmed
                if line.isEmpty || line.hasPrefix("#") {
                    continue
                }
                guard var oto = parseOto(line, in: folder) else {
                    problems.append("\(place):\(number + 1): \(line)")
                    continue
                }
                guard let wav = listing.file(named: oto.file.lastPathComponent) else {
                    problems.append("\(place):\(number + 1): \(oto.file.lastPathComponent) is missing")
                    continue
                }
                oto.file = wav
                found.append(oto)
            }
            let listed = Set(found.map(\.file))
            // UTAU also plays files that oto.ini does not mention, by name and whole.
            for wav in listing.files where wav.pathExtension.lowercased() == "wav" && !listed.contains(wav) {
                let alias = wav.deletingPathExtension().lastPathComponent
                found.append(Oto(alias: alias, phonetic: alias, file: wav, offset: 0, consonant: 0, cutoff: 0, preutter: 0, overlap: 0))
            }
            if useFilenameAsAlias {
                let aliases = Set(found.map(\.alias))
                var seen: Set<URL> = []
                for file in found.map(\.file) where seen.insert(file).inserted {
                    let alias = file.deletingPathExtension().lastPathComponent
                    if !aliases.contains(alias), var oto = found.filter({ $0.file == file }).min(by: { $0.offset < $1.offset }) {
                        oto.alias = alias
                        found.append(oto)
                    }
                }
            }
            for var oto in found {
                if let (subbank, phonetic) = subbanks.lazy.compactMap({ s in s.phonetic(of: oto.alias).map { (s, $0) } }).first {
                    oto.phonetic = phonetic
                    oto.colors = Set(subbanks.filter { $0.prefix == subbank.prefix && $0.suffix == subbank.suffix }.map(\.color))
                }
                otos.append(oto)
            }
        }
        for subfolder in listing.folders {
            if let listing = DirectoryListing(subfolder) {
                readOtos(in: subfolder, listing: listing, encoding: encoding, useFilenameAsAlias: useFilenameAsAlias)
            }
        }
    }

    /// oto.ini can name its own encoding in a `#Charset:` line near the top.
    private static func declaredEncoding(of data: Data) -> String.Encoding? {
        for line in String(decoding: data.prefix(4096), as: UTF8.self).iniLines.prefix(10) {
            let line = line.trimmed
            if line.hasPrefix("#Charset:") {
                return TextDecoding.encoding(named: String(line.dropFirst("#Charset:".count)))
            }
        }
        return nil
    }

    /// `<wav>=<alias>,<offset>,<consonant>,<cutoff>,<preutter>,<overlap>`
    private func parseOto(_ line: String, in folder: URL) -> Oto? {
        guard let (wav, rest) = line.splitOnce("="), !wav.trimmed.isEmpty else { return nil }
        let fields = rest.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        let numbers = (1...5).map { $0 < fields.count ? parseNumber(fields[$0]) : 0 }
        guard let offset = numbers[0], let consonant = numbers[1], let cutoff = numbers[2],
              let preutter = numbers[3], let overlap = numbers[4] else { return nil }
        let file = folder.appendingPathComponent(wav.trimmed)
        let alias = fields[0].nonEmpty ?? file.deletingPathExtension().lastPathComponent
        // Notes grow by these, so a missing comma must not make one last for days.
        let longest = 60_000.0
        return Oto(alias: alias, phonetic: alias, file: file,
                   offset: max(0, offset.roundedToThousandth), consonant: consonant.roundedToThousandth.clamped(to: 0...longest),
                   cutoff: cutoff.roundedToThousandth, preutter: preutter.roundedToThousandth.clamped(to: 0...longest),
                   overlap: overlap.roundedToThousandth.clamped(to: -longest...longest))
    }
}

private extension Subbank {
    var affixLength: Int { prefix.count + suffix.count }

    func phonetic(of alias: String) -> String? {
        guard alias.count >= affixLength, alias.hasPrefix(prefix), alias.hasSuffix(suffix) else { return nil }
        return String(alias.dropFirst(prefix.count).dropLast(suffix.count))
    }
}

/// A folder's entries by name. Voicebanks come zipped from other systems, so the case of a name and its
/// Unicode normalization (a string compare in Swift already ignores the latter) may differ from oto.ini's.
private struct DirectoryListing {
    let files: [URL]
    let folders: [URL]
    private let exact: [String: URL]
    private let caseless: [String: URL]

    init?(_ directory: URL) {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey]) else { return nil }
        // The order of a directory is not defined; which of two equal aliases wins must not depend on it.
        let sorted = entries.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let isFolder = { (url: URL) in (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false }
        folders = sorted.filter(isFolder)
        files = sorted.filter { !isFolder($0) }
        exact = Dictionary(files.map { ($0.lastPathComponent, $0) }) { first, _ in first }
        caseless = Dictionary(files.map { ($0.lastPathComponent.lowercased(), $0) }) { first, _ in first }
    }

    func file(named name: String) -> URL? { exact[name] ?? caseless[name.lowercased()] }
    func folder(named name: String) -> URL? { folders.first { $0.lastPathComponent.lowercased() == name } }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
