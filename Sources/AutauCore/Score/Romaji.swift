/// Romaji as people type it for an input method, for lyrics where none reaches the text field, as in some hosts.
public enum Romaji {
    /// The kana for `text`, or nil when any of it is no romaji. Capital letters are none, as voicebanks name breaths and
    /// the like with them.
    public static func kana(_ text: String) -> String? {
        guard let first = text.first, first.isASCII, first.isLowercase else { return nil }
        var rest = Substring(text), kana = ""
        while let letter = rest.first {
            if letter == "-" {
                kana += "ー"
                rest.removeFirst()
            } else if let length = (1...4).reversed().first(where: { rest.count >= $0 && table[String(rest.prefix($0))] != nil }) {
                kana += table[String(rest.prefix(length))]!
                rest.removeFirst(length)
            } else if letter == "n" {
                rest.removeFirst()
                kana += "ん"
                // "nn" and "n'" are the same, but the second "n" of "konna" belongs to the vowel.
                if rest.first == "'" || rest.first == "n" && !startsSyllable(rest) { rest.removeFirst() }
            } else if letter.isASCII, letter.isLowercase, !"aiueo".contains(letter), rest.dropFirst().first == letter || rest.hasPrefix("tch") {
                kana += "っ"
                rest.removeFirst()
            } else {
                return nil
            }
        }
        return kana
    }

    private static func startsSyllable(_ text: Substring) -> Bool {
        (2...3).contains { text.count >= $0 && table[String(text.prefix($0))] != nil }
    }

    private static let table: [String: String] = {
        var table: [String: String] = [:]
        // In the order of "aiueo"; "." where there is none.
        let rows = """
            _ あ い う え お|k か き く け こ|s さ し す せ そ|t た ち つ て と|n な に ぬ ね の|h は ひ ふ へ ほ|m ま み む め も
            y や . ゆ いぇ よ|r ら り る れ ろ|w わ うぃ . うぇ を|g が ぎ ぐ げ ご|z ざ じ ず ぜ ぞ|d だ ぢ づ で ど|b ば び ぶ べ ぼ
            p ぱ ぴ ぷ ぺ ぽ|f ふぁ ふぃ ふ ふぇ ふぉ|v ヴぁ ヴぃ ヴ ヴぇ ヴぉ|j じゃ じ じゅ じぇ じょ
            ky きゃ . きゅ きぇ きょ|sy しゃ . しゅ しぇ しょ|sh しゃ し しゅ しぇ しょ|ty ちゃ . ちゅ ちぇ ちょ|ch ちゃ ち ちゅ ちぇ ちょ
            cy ちゃ . ちゅ ちぇ ちょ|ny にゃ . にゅ にぇ にょ|hy ひゃ . ひゅ ひぇ ひょ|my みゃ . みゅ みぇ みょ|ry りゃ . りゅ りぇ りょ
            gy ぎゃ . ぎゅ ぎぇ ぎょ|zy じゃ . じゅ じぇ じょ|jy じゃ . じゅ じぇ じょ|dy ぢゃ . ぢゅ ぢぇ ぢょ|by びゃ . びゅ びぇ びょ
            py ぴゃ . ぴゅ ぴぇ ぴょ|fy . . ふゅ . .|vy . . ヴゅ . .|ts つぁ つぃ つ つぇ つぉ|th てゃ てぃ てゅ てぇ てょ
            dh でゃ でぃ でゅ でぇ でょ|tw . . とぅ . .|dw . . どぅ . .|wh うぁ うぃ う うぇ うぉ|kw くぁ くぃ . くぇ くぉ|gw ぐぁ . . . .
            x ぁ ぃ ぅ ぇ ぉ|l ぁ ぃ ぅ ぇ ぉ|xy ゃ . ゅ . ょ|ly ゃ . ゅ . ょ|xt . . っ . .|lt . . っ . .|xts . . っ . .
            """
        for row in rows.split(whereSeparator: { $0 == "|" || $0 == "\n" }) {
            let fields = row.split(separator: " ").map(String.init)
            for (vowel, kana) in zip("aiueo", fields.dropFirst()) where kana != "." {
                table[(fields[0] == "_" ? "" : fields[0]) + String(vowel)] = kana
            }
        }
        return table
    }()
}
