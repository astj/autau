import Foundation

/// Text files of the UTAU world: Shift-JIS (CP932) unless something says otherwise.
enum TextDecoding {
    /// The encoding a `Charset=` line or `text_file_encoding` names; nil for an unknown name.
    static func encoding(named name: String) -> String.Encoding? {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "shift_jis", "shift-jis", "sjis", "x-sjis", "cp932", "ms932", "windows-31j", "932": return .shiftJIS
        case "utf-8", "utf8": return .utf8
        case "utf-16", "utf-16le", "unicode": return .utf16LittleEndian
        case "utf-16be": return .utf16BigEndian
        case "euc-jp": return .japaneseEUC
        case "us-ascii", "ascii": return .ascii
        case "iso-8859-1", "latin1": return .isoLatin1
        case "windows-1252": return .windowsCP1252
        default: return nil
        }
    }

    /// Decodes `data`; a byte order mark wins over `encoding`. Never fails: bytes that are not valid
    /// become U+FFFD, so that one broken line does not lose the file.
    static func decode(_ data: Data, as encoding: String.Encoding) -> String {
        let bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(decoding: bytes.dropFirst(3), as: UTF8.self)
        }
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            let encoding: String.Encoding = bytes[0] == 0xFF ? .utf16LittleEndian : .utf16BigEndian
            return String(data: Data(bytes.dropFirst(2)), encoding: encoding) ?? ""
        }
        if encoding == .utf8 {
            return String(decoding: bytes, as: UTF8.self)
        }
        if let text = String(data: Data(bytes), encoding: encoding) {
            return text
        }
        return encoding == .shiftJIS ? decodeLossyShiftJIS(bytes) : String(decoding: bytes, as: UTF8.self)
    }

    private static func decodeLossyShiftJIS(_ bytes: [UInt8]) -> String {
        var text = ""
        var i = 0
        while i < bytes.count {
            let byte = bytes[i]
            let isLead = (0x81...0x9F).contains(byte) || (0xE0...0xFC).contains(byte)
            let length = isLead && i + 1 < bytes.count ? 2 : 1
            if byte < 0x80 {
                text.unicodeScalars.append(Unicode.Scalar(byte))
            } else if let decoded = String(bytes: bytes[i..<i + length], encoding: .shiftJIS) {
                text += decoded
            } else {
                text += "\u{FFFD}"
                if length == 2, bytes[i + 1] < 0x80 {
                    // Most likely a stray byte; keep the ASCII (often a separator or a newline) after it.
                    i += 1
                    continue
                }
            }
            i += length
        }
        return text
    }
}

extension String {
    /// Lines as UTAU tools break them: CR, LF or CRLF only.
    var iniLines: [String] {
        var lines: [String] = []
        var current = String.UnicodeScalarView()
        var previousWasCR = false
        for scalar in unicodeScalars {
            switch scalar {
            case "\r":
                lines.append(String(current))
                current = .init()
            case "\n":
                if !previousWasCR {
                    lines.append(String(current))
                    current = .init()
                }
            default:
                current.append(scalar)
            }
            previousWasCR = scalar == "\r"
        }
        if !current.isEmpty {
            lines.append(String(current))
        }
        return lines
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Splits at the first `separator`; nil when there is none.
    func splitOnce(_ separator: Character) -> (String, String)? {
        guard let index = firstIndex(of: separator) else { return nil }
        return (String(self[..<index]), String(self[self.index(after: index)...]))
    }
}

/// Numbers as UTAU files write them. An empty field counts as 0; nil when it is not a number. No field has a use for
/// numbers beyond 32 bits, so damaged ones stop there.
func parseNumber(_ text: some StringProtocol) -> Double? {
    let trimmed = String(text).trimmed
    if trimmed.isEmpty {
        return 0
    }
    guard trimmed.utf8.allSatisfy({ (0x30...0x39).contains($0) || "+-.eE".utf8.contains($0) }),
          let value = Double(trimmed), value.isFinite else { return nil }
    return value.clamped(to: -2_147_483_648...2_147_483_647)
}

extension Int {
    /// Truncates, saturating instead of trapping.
    package init(clamping value: Double) {
        if value.isNaN {
            self = 0
        } else {
            self = Int(Swift.min(Swift.max(value, -2_147_483_648), 2_147_483_647))
        }
    }

    init(clamping value: Float) { self.init(clamping: Double(value)) }
}
