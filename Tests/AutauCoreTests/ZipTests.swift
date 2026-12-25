import AutauTestKit
import Foundation
import Testing
@testable import AutauCore

struct ZipTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("autau-\(UUID().uuidString)")
    private static let text = String(repeating: "かえるのうたが きこえてくるよ ", count: 40)
    /// `text` as zlib compresses it, with codes of its own and with the fixed ones.
    private static let compressed = [
        "e9zY/bix43ETkFz3uLHtceP8x409Co8bex83TgZJNC573NgPkm7qAIqOqh1VO6p2VO2o2lG1Q0MtAA==",
        "e9zY/bix43ETkFz3uLHtceP8x409Co8bex83TgZJNC573NgPkm7qAIqOqh1VO6p2VO2o2lG1Q0MtAA==",
    ].map { Data(base64Encoded: $0)! }

    private struct File {
        var name: Data
        var body: Data
        var contents: Data
        var method = 0
        var flags = 0
    }

    private static func stored(_ name: String, _ contents: Data, encoding: String.Encoding = .shiftJIS) -> File {
        File(name: name.data(using: encoding)!, body: contents, contents: contents)
    }

    private static func zip(_ files: [File], comment: String = "") -> Data {
        var data = Data(), directory = Data()
        func append(_ value: Int, _ bytes: Int, to data: inout Data) {
            for i in 0..<bytes { data.append(UInt8(truncatingIfNeeded: value >> (8 * i))) }
        }
        for file in files {
            let offset = data.count
            func header(_ data: inout Data) {
                for value in [20, file.flags, file.method, 0, 0] { append(value, 2, to: &data) }
                for value in [Int(ZipArchive.crc(of: file.contents)), file.body.count, file.contents.count] { append(value, 4, to: &data) }
                append(file.name.count, 2, to: &data)
                append(0, 2, to: &data)
            }
            append(0x0403_4B50, 4, to: &data)
            header(&data)
            data += file.name + file.body
            append(0x0201_4B50, 4, to: &directory)
            append(20, 2, to: &directory)
            header(&directory)
            append(0, 6, to: &directory)
            append(0, 4, to: &directory)
            append(offset, 4, to: &directory)
            directory += file.name
        }
        let start = data.count
        data += directory
        append(0x0605_4B50, 4, to: &data)
        append(0, 4, to: &data)
        append(files.count, 2, to: &data)
        append(files.count, 2, to: &data)
        append(directory.count, 4, to: &data)
        append(start, 4, to: &data)
        append(comment.utf8.count, 2, to: &data)
        return data + Data(comment.utf8)
    }

    /// For damaging: one file of each kind.
    static let sample = zip([
        File(name: Data("a.txt".utf8), body: compressed[0], contents: Data(text.utf8), method: 8),
        File(name: Data("c.txt".utf8), body: compressed[1], contents: Data(text.utf8), method: 8), stored("b", Data([1, 2])),
    ])

    @Test func inflates() throws {
        for data in Self.compressed {
            #expect(try Inflate.inflate(data, size: 1760) == [UInt8](Self.text.utf8))
            #expect(throws: (any Error).self) { try Inflate.inflate(data, size: 1759) }
            #expect(throws: (any Error).self) { try Inflate.inflate(data, size: 1761) }
            #expect(throws: (any Error).self) { try Inflate.inflate(data.dropLast(8), size: 1760) }
            #expect(throws: (any Error).self) { try Inflate.inflate(data, size: 1 << 40) }
        }
        #expect(throws: (any Error).self) { try Inflate.inflate(Data(), size: 0) }
    }

    @Test func readsNames() throws {
        let archive = try ZipArchive(Self.zip([
            Self.stored("音源\\ソ.wav", Data([1])), Self.stored("音源/が.wav", Data([2]), encoding: .utf8),
            Self.stored("__MACOSX/a", Data()), Self.stored("../a", Data()), Self.stored("a/../../b", Data()), Self.stored("/c", Data([3])),
        ], comment: "PK"))
        #expect(archive.entries.map(\.path) == [["音源", "ソ.wav"], ["音源", "が.wav"], ["c"]])
        #expect(try archive.contents(of: archive.entries[1]) == Data([2]))
    }

    @Test func refuses() throws {
        #expect(throws: ZipError.notZip) { try ZipArchive(Data("RIFF".utf8)) }
        var file = Self.stored("a", Data([1]))
        file.flags = 1
        #expect(throws: ZipError.encrypted) { try ZipArchive(Self.zip([file])) }
        file.flags = 0
        file.method = 12
        let archive = try ZipArchive(Self.zip([file]))
        #expect(throws: ZipError.unsupported("a")) { try archive.contents(of: archive.entries[0]) }
    }

    @Test func survivesDamage() throws {
        let zip = Self.sample
        #expect(try ZipArchive(zip).entries.map { try ZipArchive(zip).contents(of: $0).count } == [1760, 1760, 2])
        for index in zip.indices {
            for value: UInt8 in [0, 1, 0x7F, 0xFF] {
                var damaged = zip
                damaged[index] = value
                guard let archive = try? ZipArchive(damaged) else { continue }
                for entry in archive.entries { _ = try? archive.contents(of: entry) }
            }
            _ = try? ZipArchive(zip.prefix(index)).entries
        }
    }

    @Test func installsVoicebanks() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source"), library = folder.appendingPathComponent("library")
        try SyntheticVoicebank.writeCVVC(to: source.appendingPathComponent("うた"))
        // A zip with a folder and a text around the voicebank.
        var files = [Self.stored("配布/読んでね.txt", Data())]
        for name in try FileManager.default.contentsOfDirectory(atPath: source.appendingPathComponent("うた").path) {
            files.append(Self.stored("配布/うた/" + name, try Data(contentsOf: source.appendingPathComponent("うた/" + name))))
        }
        let zip = folder.appendingPathComponent("a.zip")
        try Self.zip(files).write(to: zip)
        let installed = try VoicebankInstaller.install(zip, into: library)
        #expect(installed.map(\.lastPathComponent) == ["うた"])
        #expect(try Voicebank(directory: installed[0]).name == "合成テスト音源 CVVC")
        #expect(try VoicebankInstaller.install(source.appendingPathComponent("うた"), into: library).map(\.lastPathComponent) == ["うた 2"])

        try Self.zip([Self.stored("a.txt", Data())]).write(to: zip)
        #expect(throws: VoicebankInstaller.Failure.noVoicebank) { try VoicebankInstaller.install(zip, into: library) }
        try Data().write(to: zip)
        #expect(throws: ZipError.notZip) { try VoicebankInstaller.install(zip, into: library) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: library.path).sorted() == ["うた", "うた 2"])
    }

    @Test func installsAllVoicebanksOfAnArchive() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source"), library = folder.appendingPathComponent("library")
        for name in ["弱", "強"] { try SyntheticVoicebank.writeCVVC(to: source.appendingPathComponent("配布/" + name)) }
        try FileManager.default.createDirectory(at: source.appendingPathComponent("配布/絵"), withIntermediateDirectories: true)
        #expect(Set(try VoicebankInstaller.install(source, into: library).map(\.lastPathComponent)) == ["弱", "強"])

        // One that does not describe itself, with a folder that does.
        let outer = folder.appendingPathComponent("外")
        try SyntheticVoicebank.writeCVVC(to: outer)
        try SyntheticVoicebank.writeCVVC(to: outer.appendingPathComponent("中"))
        for name in ["character.txt", "character.yaml"] { try? FileManager.default.removeItem(at: outer.appendingPathComponent(name)) }
        #expect(try VoicebankInstaller.install(outer, into: library).map(\.lastPathComponent) == ["外"])
    }

    @Test func removesLeftovers() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in [".incoming-1", "うた"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        VoicebankInstaller.removeLeftovers(in: folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["うた"])
    }

    @Test func refusesHugeFiles() {
        var zip = Self.zip([Self.stored("a", Data([1]))])
        // The size in the directory, which starts after 30 bytes, the name and the file.
        zip.replaceSubrange(32 + 24..<32 + 28, with: [0, 0, 0, 0x7F])
        #expect(throws: ZipError.tooLarge) { try ZipArchive(zip) }
    }

    @Test func uniqueNames() {
        #expect(folder.appendingUniqueName("a/b:c", extension: "x").lastPathComponent == "a_b_c.x")
        #expect(folder.appendingUniqueName("..").lastPathComponent == "名称未設定")
    }
}
