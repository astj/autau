import Foundation

enum YAMLError: Error, Equatable {
    case malformed(line: Int)
    /// Collections within collections, beyond anything a song has.
    case tooDeep
}

/// The part of YAML that programs write for plain data: block and flow collections and all kinds of scalars,
/// without tags, anchors and several documents in a file.
indirect enum YAML: Equatable {
    /// Unquoted text can mean a number or nothing at all; quoted text is always text.
    case scalar(String, isQuoted: Bool)
    case sequence([YAML])
    case mapping([String: YAML])

    static let null = YAML.scalar("", isQuoted: false)

    static func parse(_ data: Data) throws -> YAML {
        var parser = Parser(bytes: [UInt8](data))
        return try parser.document()
    }

    /// Of a mapping; nil for what is not there or null.
    subscript(key: String) -> YAML? {
        guard case .mapping(let values) = self, let value = values[key], !value.isNull else { return nil }
        return value
    }

    private var isNull: Bool {
        guard case .scalar(let text, isQuoted: false) = self else { return false }
        return ["", "~", "null", "Null", "NULL"].contains(text)
    }

    var items: [YAML] {
        guard case .sequence(let items) = self else { return [] }
        return items
    }

    var entries: [String: YAML] {
        guard case .mapping(let values) = self else { return [:] }
        return values
    }

    var text: String? {
        guard case .scalar(let text, _) = self, !isNull else { return nil }
        return text
    }

    /// Finite, and small enough for arithmetic.
    var number: Double? { text.flatMap { $0.trimmed.isEmpty ? nil : parseNumber($0) } }
    var integer: Int? { number.map { Int(clamping: $0) } }
    var bool: Bool? { text.flatMap { ["true": true, "false": false][$0.lowercased()] } }
}

private struct Parser {
    let bytes: [UInt8]
    private var position = 0
    private var lineStart = 0
    private var line = 1
    private var depth = 0

    /// Projects stay below 10. Threads other than the main one have little stack.
    private static let maximumDepth = 24

    init(bytes: [UInt8]) {
        self.bytes = bytes
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            position = 3
            lineStart = 3
        }
    }

    private var column: Int { position - lineStart }
    private var current: UInt8? { position < bytes.count ? bytes[position] : nil }
    private var malformed: YAMLError { .malformed(line: line) }

    private func byte(at index: Int) -> UInt8? { bytes.indices.contains(index) ? bytes[index] : nil }
    private func isBlank(_ byte: UInt8?) -> Bool { byte == nil || byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") || isBreak(byte) }
    private func isBreak(_ byte: UInt8?) -> Bool { byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") }

    mutating func document() throws -> YAML {
        skipBlank()
        while current == UInt8(ascii: "%"), column == 0 { skipLine() }
        if isMarker("---") {
            position += 3
            skipBlank()
        }
        let value = try node(parent: -1)
        skipBlank()
        guard current == nil || isMarker("...") else { throw malformed }
        return value
    }

    private func isMarker(_ text: StaticString) -> Bool {
        column == 0 && bytes[position...].prefix(3).elementsEqual(text.withUTF8Buffer { Array($0) }) && isBlank(byte(at: position + 3))
    }

    // MARK: Blank space

    private mutating func skipLine() {
        while let byte = current, !isBreak(byte) { position += 1 }
        skipBlank()
    }

    private mutating func skipSpaces() {
        while current == UInt8(ascii: " ") || current == UInt8(ascii: "\t") { position += 1 }
    }

    private mutating func advanceLine() {
        if current == UInt8(ascii: "\r"), byte(at: position + 1) == UInt8(ascii: "\n") { position += 1 }
        position += 1
        lineStart = position
        line += 1
    }

    /// To the next content, over comments and lines.
    private mutating func skipBlank() {
        while true {
            skipSpaces()
            if current == UInt8(ascii: "#"), position == lineStart || isBlank(byte(at: position - 1)) {
                while let byte = current, !isBreak(byte) { position += 1 }
            }
            guard isBreak(current) else { return }
            advanceLine()
        }
    }

    /// Whether only a comment is left on the line.
    private mutating func isAtLineEnd() -> Bool {
        skipSpaces()
        return current == nil || isBreak(current) || current == UInt8(ascii: "#")
    }

    // MARK: Blocks

    private var isAtDash: Bool { current == UInt8(ascii: "-") && isBlank(byte(at: position + 1)) }

    /// Reads what starts here. Lines indented no further than `parent` do not belong to it.
    private mutating func node(parent: Int) throws -> YAML {
        depth += 1
        defer { depth -= 1 }
        guard depth <= Self.maximumDepth else { throw YAMLError.tooDeep }
        guard let first = current, column > parent else { return .null }
        if isAtDash { return try sequence(column: column) }
        switch first {
        case UInt8(ascii: "{"), UInt8(ascii: "["): return try flow()
        case UInt8(ascii: "|"), UInt8(ascii: ">"): return try literal(parent: parent)
        default: break
        }
        let start = (position, lineStart, line)
        if try key() != nil {
            (position, lineStart, line) = start
            return try mapping(column: column)
        }
        (position, lineStart, line) = start
        return try scalar(parent: parent)
    }

    private mutating func sequence(column: Int) throws -> YAML {
        var items: [YAML] = []
        while self.column == column, isAtDash {
            position += 1
            let isEmpty = isAtLineEnd()
            skipBlank()
            items.append(isEmpty && self.column <= column ? .null : try node(parent: column))
            skipBlank()
        }
        if current != nil, self.column > column { throw malformed }
        return .sequence(items)
    }

    private mutating func mapping(column: Int) throws -> YAML {
        var values: [String: YAML] = [:]
        while current != nil, self.column == column, !isAtDash, !isMarker("...") {
            guard let key = try key() else { throw malformed }
            if isAtLineEnd() {
                skipBlank()
                // Sequences are not indented further than their keys.
                values[key] = self.column == column && isAtDash ? try sequence(column: column) : try node(parent: column)
            } else {
                values[key] = switch current {
                case UInt8(ascii: "{"), UInt8(ascii: "["): try flow()
                case UInt8(ascii: "|"), UInt8(ascii: ">"): try literal(parent: column)
                default: try scalar(parent: column)
                }
            }
            skipBlank()
        }
        if current != nil, self.column > column { throw malformed }
        return .mapping(values)
    }

    /// Reads a key on this line with its colon; nil if there is none.
    private mutating func key() throws -> String? {
        if let quote = current, quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
            let start = line
            let text = try quoted(quote)
            skipSpaces()
            guard line == start, current == UInt8(ascii: ":"), isBlank(byte(at: position + 1)) else { return nil }
            position += 1
            return text
        }
        let start = position
        while let byte = current, !isBreak(byte) {
            if byte == UInt8(ascii: ":"), isBlank(self.byte(at: position + 1)) {
                position += 1
                return text(start..<position - 1)
            }
            if byte == UInt8(ascii: "#"), position > start, isBlank(self.byte(at: position - 1)) { return nil }
            position += 1
        }
        return nil
    }

    // MARK: Scalars

    private func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self).trimmed }

    private mutating func scalar(parent: Int) throws -> YAML {
        if let quote = current, quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
            let text = try quoted(quote)
            guard isAtLineEnd() else { throw malformed }
            return .scalar(text, isQuoted: true)
        }
        var lines: [String] = []
        repeat {
            let start = position
            while let byte = current, !isBreak(byte), byte != UInt8(ascii: "#") || !isBlank(self.byte(at: position - 1)) {
                // A key that is indented too far.
                if byte == UInt8(ascii: ":"), isBlank(self.byte(at: position + 1)) { throw malformed }
                position += 1
            }
            lines.append(text(start..<position))
            skipBlank()
        } while current != nil && column > parent
        return .scalar(lines.joined(separator: " "), isQuoted: false)
    }

    private mutating func quoted(_ quote: UInt8) throws -> String {
        var result: [UInt8] = []
        position += 1
        while let byte = current {
            if byte == quote {
                position += 1
                guard quote == UInt8(ascii: "'"), current == quote else { return String(decoding: result, as: UTF8.self) }
                result.append(quote)
                position += 1
            } else if byte == UInt8(ascii: "\\"), quote == UInt8(ascii: "\"") {
                position += 1
                if isBreak(current) {
                    advanceLine()
                    skipSpaces()
                } else {
                    result += try escaped().utf8
                }
            } else if isBreak(byte) {
                // One break is a space, more are one fewer.
                while result.last == UInt8(ascii: " ") || result.last == UInt8(ascii: "\t") { result.removeLast() }
                var breaks = 0
                while isBreak(current) {
                    advanceLine()
                    skipSpaces()
                    breaks += 1
                }
                result += breaks == 1 ? [UInt8(ascii: " ")] : [UInt8](repeating: UInt8(ascii: "\n"), count: breaks - 1)
            } else {
                result.append(byte)
                position += 1
            }
        }
        throw malformed
    }

    private mutating func escaped() throws -> String {
        guard let byte = current else { throw malformed }
        position += 1
        func hex(_ count: Int) throws -> UInt32 {
            let digits = bytes[min(position, bytes.count)...].prefix(count)
            guard digits.count == count, digits.allSatisfy({ isxdigit(Int32($0)) != 0 }),
                  let value = UInt32(String(decoding: digits, as: UTF8.self), radix: 16) else { throw malformed }
            position += count
            return value
        }
        func character(_ value: UInt32) -> String { String(Character(Unicode.Scalar(value) ?? "\u{FFFD}")) }
        switch byte {
        case UInt8(ascii: "n"): return "\n"
        case UInt8(ascii: "t"), UInt8(ascii: "\t"): return "\t"
        case UInt8(ascii: "r"): return "\r"
        case UInt8(ascii: "0"): return "\0"
        case UInt8(ascii: "a"): return "\u{7}"
        case UInt8(ascii: "b"): return "\u{8}"
        case UInt8(ascii: "v"): return "\u{B}"
        case UInt8(ascii: "f"): return "\u{C}"
        case UInt8(ascii: "e"): return "\u{1B}"
        case UInt8(ascii: "N"): return "\u{85}"
        case UInt8(ascii: "_"): return "\u{A0}"
        case UInt8(ascii: "L"): return "\u{2028}"
        case UInt8(ascii: "P"): return "\u{2029}"
        case UInt8(ascii: " "), UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): return character(UInt32(byte))
        case UInt8(ascii: "x"): return character(try hex(2))
        case UInt8(ascii: "U"): return character(try hex(8))
        case UInt8(ascii: "u"):
            let high = try hex(4)
            // Characters beyond 16 bits may be written as two halves.
            guard (0xD800..<0xDC00).contains(high), current == UInt8(ascii: "\\"), self.byte(at: position + 1) == UInt8(ascii: "u") else {
                return character(high)
            }
            position += 2
            let low = try hex(4)
            guard (0xDC00..<0xE000).contains(low) else { return character(high) + character(low) }
            return character(0x10000 + (high - 0xD800) << 10 + (low - 0xDC00))
        default: throw malformed
        }
    }

    /// Text over several lines, as it is after `|` and with its lines joined after `>`.
    private mutating func literal(parent: Int) throws -> YAML {
        let isFolded = current == UInt8(ascii: ">")
        position += 1
        while let byte = current, !isBreak(byte) { position += 1 }
        var lines: [String] = []
        var indent: Int?
        while isBreak(current) {
            let before = (position, lineStart, line)
            advanceLine()
            while current == UInt8(ascii: " "), indent.map({ column < $0 }) ?? true { position += 1 }
            if current == nil || isBreak(current) {
                lines.append("")
                continue
            }
            guard column > parent, column >= indent ?? 0 else {
                (position, lineStart, line) = before
                break
            }
            indent = indent ?? column
            let start = position
            while let byte = current, !isBreak(byte) { position += 1 }
            lines.append(String(decoding: bytes[start..<position], as: UTF8.self))
        }
        while lines.last == "" { lines.removeLast() }
        return .scalar(lines.joined(separator: isFolded ? " " : "\n"), isQuoted: true)
    }

    // MARK: Flow collections

    private mutating func flow() throws -> YAML {
        depth += 1
        defer { depth -= 1 }
        guard depth <= Self.maximumDepth else { throw YAMLError.tooDeep }
        let isMapping = current == UInt8(ascii: "{")
        let end = isMapping ? UInt8(ascii: "}") : UInt8(ascii: "]")
        position += 1
        var values: [String: YAML] = [:]
        var items: [YAML] = []
        while true {
            skipBlank()
            if current == end { break }
            let item = try flowValue()
            skipBlank()
            if isMapping {
                guard case .scalar(let key, _) = item else { throw malformed }
                values[key] = .null
                if current == UInt8(ascii: ":") {
                    position += 1
                    skipBlank()
                    values[key] = current == UInt8(ascii: ",") || current == end ? .null : try flowValue()
                    skipBlank()
                }
            } else {
                items.append(item)
            }
            if current == UInt8(ascii: ",") {
                position += 1
            } else if current != end {
                throw malformed
            }
        }
        position += 1
        return isMapping ? .mapping(values) : .sequence(items)
    }

    private mutating func flowValue() throws -> YAML {
        switch current {
        case UInt8(ascii: "{"), UInt8(ascii: "["): return try flow()
        case UInt8(ascii: "\""), UInt8(ascii: "'"): return .scalar(try quoted(current!), isQuoted: true)
        default: break
        }
        let start = position
        while let byte = current, !isBreak(byte), !",[]{}".utf8.contains(byte) {
            let next = self.byte(at: position + 1)
            if byte == UInt8(ascii: ":"), isBlank(next) || ",[]{}".utf8.contains(next!) { break }
            if byte == UInt8(ascii: "#"), isBlank(self.byte(at: position - 1)) { break }
            position += 1
        }
        guard position > start else { throw malformed }
        return .scalar(text(start..<position), isQuoted: false)
    }
}
