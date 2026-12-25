import Foundation

public enum ZipError: Error, Equatable {
    case notZip
    case damaged(String)
    case encrypted
    case unsupported(String)
    case tooLarge
}

/// Reads zip files, with names as Japanese Windows programs write them.
struct ZipArchive {
    struct Entry {
        /// Folders and name, without any that lead out of the archive.
        var path: [String]
        var isFolder: Bool
        fileprivate var method: Int
        fileprivate var crc: UInt32
        fileprivate var compressedSize: Int
        fileprivate var size: Int
        fileprivate var offset: Int
    }

    /// Voicebanks are far from it.
    private static let maximumSize = 4 << 30
    /// Files are unpacked in memory. A recording takes a few megabytes.
    private static let maximumFileSize = 256 << 20

    private(set) var entries: [Entry] = []
    private let data: Data

    init(_ data: Data) throws {
        // Indices from 0.
        self.data = data.startIndex == 0 ? data : Data(data)
        guard let end = findEnd() else { throw ZipError.notZip }
        let count = u16(end + 10)
        var position = u32(end + 16)
        var total = 0
        for _ in 0..<count {
            guard position + 46 <= data.count, u32(position) == 0x0201_4B50 else { throw ZipError.damaged("") }
            let flags = u16(position + 8)
            let nameLength = u16(position + 28)
            guard position + 46 + nameLength <= data.count else { throw ZipError.damaged("") }
            let name = Self.decode(self.data.subdata(in: position + 46..<position + 46 + nameLength), isUTF8: flags & 0x800 != 0)
            let parts = name.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init).filter { $0 != "." }
            let entry = Entry(path: parts, isFolder: name.hasSuffix("/") || name.hasSuffix("\\"), method: u16(position + 10), crc: UInt32(u32(position + 16)),
                              compressedSize: u32(position + 20), size: u32(position + 24), offset: u32(position + 42))
            position += 46 + nameLength + u16(position + 30) + u16(position + 32)
            if parts.isEmpty || parts.contains("..") || parts[0] == "__MACOSX" || parts.last == ".DS_Store" || name.contains("\0") {
                continue
            }
            if flags & 1 != 0 { throw ZipError.encrypted }
            total += entry.size
            guard total <= Self.maximumSize, max(entry.size, entry.compressedSize) <= Self.maximumFileSize else { throw ZipError.tooLarge }
            entries.append(entry)
        }
    }

    func contents(of entry: Entry) throws -> Data {
        let name = entry.path.joined(separator: "/")
        guard entry.offset + 30 <= data.count, u32(entry.offset) == 0x0403_4B50 else { throw ZipError.damaged(name) }
        let start = entry.offset + 30 + u16(entry.offset + 26) + u16(entry.offset + 28)
        guard start + entry.compressedSize <= data.count else { throw ZipError.damaged(name) }
        let body = data.subdata(in: start..<start + entry.compressedSize)
        let contents: Data
        switch entry.method {
        case 0: contents = body
        case 8:
            do {
                contents = Data(try Inflate.inflate(body, size: entry.size))
            } catch {
                throw ZipError.damaged(name)
            }
        default: throw ZipError.unsupported(name)
        }
        guard contents.count == entry.size, Self.crc(of: contents) == entry.crc else { throw ZipError.damaged(name) }
        return contents
    }

    /// Writes everything into a folder.
    func extract(to folder: URL) throws {
        let files = FileManager.default
        var made: Set<[String]> = []
        for entry in entries {
            let parent = entry.isFolder ? entry.path : Array(entry.path.dropLast())
            let place = parent.reduce(folder) { $0.appendingPathComponent($1, isDirectory: true) }
            if made.insert(parent).inserted {
                try files.createDirectory(at: place, withIntermediateDirectories: true)
            }
            if !entry.isFolder {
                try contents(of: entry).write(to: place.appendingPathComponent(entry.path.last!))
            }
        }
    }

    private func u16(_ i: Int) -> Int { Int(data[i]) | Int(data[i + 1]) << 8 }
    private func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }

    /// The end record, which a comment may follow.
    private func findEnd() -> Int? {
        guard data.count >= 22 else { return nil }
        return stride(from: data.count - 22, through: max(0, data.count - 22 - 0xFFFF), by: -1).first { u32($0) == 0x0605_4B50 }
    }

    /// Many programs do not say that names are in UTF-8, and Shift-JIS is hardly ever valid as such.
    private static func decode(_ name: Data, isUTF8: Bool) -> String {
        TextDecoding.decode(name, as: isUTF8 || String(data: name, encoding: .utf8) != nil ? .utf8 : .shiftJIS)
    }

    private static let crcTable: [UInt32] = (0..<256).map { byte in
        (0..<8).reduce(UInt32(byte)) { value, _ in value & 1 == 1 ? value >> 1 ^ 0xEDB8_8320 : value >> 1 }
    }

    static func crc(of data: Data) -> UInt32 {
        crcTable.withUnsafeBufferPointer { table in
            data.withUnsafeBytes { bytes in
                ~bytes.reduce(~0) { $0 >> 8 ^ table[Int(UInt8(truncatingIfNeeded: $0) ^ $1)] }
            }
        }
    }
}
