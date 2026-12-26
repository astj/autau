// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): OpenUtau.Plugin.Builtin/JapanesePresampPhonemizer.cs
import Foundation

/// Sings Japanese lyrics with whatever the voicebank has: joined kana ("a か", 連続音), kana with consonants
/// leading into them ("a k" + "か", CVVC), or single kana (単独音). Lyrics that already are aliases stay as they are.
public struct JapanesePhonemizer: Phonemizer {
    /// Consonants to try when a voicebank lacks one.
    private static let substitutes = [
        "ty": "t", "ch": "t", "ts": "t", "j": "d", "dy": "d", "gy": "g", "ky": "k", "py": "p", "ny": "n", "ry": "r",
        "my": "m", "hy": "h", "f": "h", "by": "b", "v": "b", "dz": "z", "l": "r", "ly": "l",
    ]
    private static let glottalStop = "・"
    /// Consonants get at least this many ticks.
    private static let minimumLength = 30.0

    public init() {}

    public func phonemes(for context: PhonemizerContext) -> [PhonemizedAlias] {
        let (main, startsPhrase, isWhole) = mainAlias(context)
        var result = [PhonemizedAlias(alias: main)]
        if isWhole {
            return result
        }
        if startsPhrase, let oto = context.voicebank.oto(alias: main), let consonant = leadingConsonant(context, before: oto) {
            result.insert(consonant, at: 0)
        }
        if let consonant = trailingConsonant(context) {
            result.append(consonant)
        }
        return result
    }

    // MARK: The note itself

    /// `startsPhrase`: there is no vowel before to join. `isWhole`: nothing goes around it.
    private func mainAlias(_ context: PhonemizerContext) -> (alias: String, startsPhrase: Bool, isWhole: Bool) {
        let note = context.note
        let presamp = context.voicebank.presamp
        let lyric = lyric(of: note, presamp)
        let initial = "-\(presamp.vcvPad)\(lyric)"
        func first(_ tests: [String]) -> String? { find(tests, for: note, in: context)?.alias }

        if note.hint != nil {
            return (first([lyric]) ?? lyric, false, false)
        }
        guard context.followsPrevious, let previous = context.previous else {
            let tests = lyric.contains(Self.glottalStop) ? glottalStarts(lyric, presamp) : [initial, lyric]
            return (first(tests) ?? lyric, true, false)
        }

        let previousLyric = self.lyric(of: previous, presamp)
        if previousLyric == Self.glottalStop || isGlottalVC(previousLyric, presamp) {
            return (first(glottalKana(lyric, presamp) + [initial, lyric, vowelKana(in: lyric)]) ?? lyric, false, false)
        }
        if previousLyric.contains("っ") {
            return (first([lyric, initial]) ?? lyric, false, false)
        }
        guard let previousSound = presamp.sound(of: presamp.bareLyric(previousLyric)) else {
            // After a breath and the like.
            return (first([initial, lyric]) ?? lyric, true, false)
        }
        let vowel = previousSound.vowel

        if lyric.contains(Self.glottalStop) {
            var tests: [String] = []
            if isGlottalVC(lyric, presamp) {
                if let alias = first([lyric]) {
                    return (alias, false, true)
                }
            } else if let vowel {
                if lyric == Self.glottalStop {
                    if let alias = first(["\(vowel)\(presamp.vcPad)\(lyric)", lyric]) {
                        return (alias, false, true)
                    }
                } else {
                    tests = glottalVCV(lyric, after: vowel, presamp)
                }
            }
            tests += glottalKana(lyric, presamp) + [initial, lyric, vowelKana(in: lyric)]
            return (first(tests) ?? lyric, false, false)
        }
        if presamp.sound(of: lyric)?.isPriority == true {
            return (first([lyric, initial]) ?? lyric, false, false)
        }
        guard let vowel else {
            return (first([lyric, initial]) ?? lyric, false, false)
        }
        let vcv = "\(vowel)\(presamp.vcvPad)\(lyric)"
        let vc = "\(vowel)\(presamp.vcPad)\(lyric)"
        if lyric == "っ", context.leadsIntoNext, let next = context.next {
            // The closing of the consonant that follows, held for the length of the note.
            var tests = [vcv, vc]
            if let consonant = presamp.sound(of: presamp.bareLyric(self.lyric(of: next, presamp)))?.consonant {
                tests.append("\(vowel)\(presamp.vcPad)\(consonant)")
            }
            if let alias = first(tests + [lyric]) {
                return (alias, false, true)
            }
            return (lyric, false, false)
        }
        return (first([vcv, vc, "*\(presamp.vcPad)\(lyric)", lyric]) ?? lyric, false, false)
    }

    // MARK: Consonants around it

    /// "- k" before a "か" that follows a rest.
    private func leadingConsonant(_ context: PhonemizerContext, before oto: Oto) -> PhonemizedAlias? {
        let note = context.note
        let presamp = context.voicebank.presamp
        guard !oto.alias.contains(presamp.vcvPad),
              let consonant = presamp.sound(of: presamp.bareLyric(lyric(of: note, presamp)))?.consonant,
              !presamp.priorities.contains(consonant),
              let found = find(["-\(presamp.vcvPad)\(consonant)"], for: note, in: context, isAround: true) else { return nil }
        var length = max(Self.minimumLength, Double(ticks(oto.preutter, before: note.end, context.timeAxis)) * note.consonantStretch)
        if let previous = context.previous {
            length = min(length, Double(context.followsPrevious ? previous.duration / 2 : note.position - previous.end))
        }
        return PhonemizedAlias(alias: found.alias, position: -Int(clamping: length.roundedToEven), isMain: false,
                               expressions: presamp.consonantFlags.lowercased() == "p0" ? [.normalize: 0] : [:])
    }

    /// "a k" at the end of an "あ" that leads into a "か".
    private func trailingConsonant(_ context: PhonemizerContext) -> PhonemizedAlias? {
        let note = context.note
        let presamp = context.voicebank.presamp
        guard context.leadsIntoNext, let next = context.next, next.hint == nil else { return nil }
        // Measured at the start of the song, as OpenUtau does.
        if !presamp.needsVC, context.timeAxis.milliseconds(atTick: note.duration) < 100 {
            return nil
        }
        let nextLyric = lyric(of: next, presamp)
        guard let vowel = presamp.sound(of: presamp.bareLyric(lyric(of: note, presamp)))?.vowel, !isJoined(nextLyric, presamp) else { return nil }

        let tests: [String]
        if nextLyric.contains(Self.glottalStop) {
            let joined = glottalVCV(nextLyric, after: vowel, presamp)
            let others = glottalKana(nextLyric, presamp) + ["-\(presamp.vcvPad)\(lyric(of: note, presamp))", nextLyric, vowelKana(in: nextLyric)]
            guard nextLyric != Self.glottalStop,
                  find(joined + others, for: next, in: context)?.alias.contains("\(vowel)\(presamp.vcvPad)") != true else { return nil }
            tests = ["\(vowel)\(presamp.vcPad)\(Self.glottalStop)"]
        } else {
            let bare = presamp.bareLyric(nextLyric)
            guard let sound = presamp.sound(of: bare), let consonant = sound.consonant else { return nil }
            if !sound.isPriority,
               let oto = find(["\(vowel)\(presamp.vcvPad)\(bare)", "\(vowel)\(presamp.vcPad)\(bare)", bare], for: next, in: context),
               isJoined(oto.alias, presamp) {
                return nil
            }
            tests = [consonant, Self.substitutes[consonant]].compactMap { $0 }.map { "\(vowel)\(presamp.vcPad)\($0)" }
        }
        guard let found = find(tests, for: note, in: context, isAround: true) else { return nil }

        // It lasts until the next sound starts.
        var length = 120.0
        if let oto = context.oto(lyric: nextLyric, for: next, alternate: 0) {
            length = Double(ticks(oto.preutter - min(0, oto.overlap), before: note.end, context.timeAxis))
        }
        length = min(Double(note.duration / 2), max(Self.minimumLength, length * next.consonantStretch))
        return PhonemizedAlias(alias: found.alias, position: note.duration - Int(clamping: length.roundedToEven), isMain: false)
    }

    // MARK: Lyrics

    private func lyric(of note: PhonemizerContext.Note, _ presamp: Presamp) -> String {
        note.hint ?? presamp.replacing(note.lyric)
    }

    /// Whether it has a vowel in front, as in "a か" and "a k".
    private func isJoined(_ alias: String, _ presamp: Presamp) -> Bool {
        "aiueonN".contains { alias.contains("\($0)\(presamp.vcvPad)") || alias.contains("\($0)\(presamp.vcPad)") }
    }

    /// "a ・"
    private func isGlottalVC(_ lyric: String, _ presamp: Presamp) -> Bool {
        "aiueonN".contains { lyric.hasSuffix("\($0)\(presamp.vcPad)\(Self.glottalStop)") }
    }

    private func vowelKana(in lyric: String) -> String {
        lyric.first { "あいうえおんン".contains($0) }.map(String.init) ?? ""
    }

    // Voicebanks write a vowel after a glottal stop in many ways.

    private func glottalKana(_ lyric: String, _ presamp: Presamp) -> [String] {
        let vowel = vowelKana(in: lyric)
        return ["・\(presamp.vcPad)\(vowel)", "・\(vowel)", "\(vowel)・", "-\(presamp.vcvPad)\(vowel)・", "-\(presamp.vcvPad)\(vowel)"]
    }

    private func glottalStarts(_ lyric: String, _ presamp: Presamp) -> [String] {
        let vowel = vowelKana(in: lyric)
        return ["-\(presamp.vcvPad)\(vowel)・", "・\(presamp.vcPad)\(vowel)", "\(vowel)・", "・\(vowel)", "-\(presamp.vcvPad)\(vowel)",
                "-\(presamp.vcvPad)\(lyric)", lyric]
    }

    private func glottalVCV(_ lyric: String, after previous: String, _ presamp: Presamp) -> [String] {
        let vowel = vowelKana(in: lyric)
        return [lyric, "\(vowel)・", "・\(vowel)"].map { "\(previous)\(presamp.vcvPad)\($0)" }
    }

    // MARK: Lookup

    /// The first alias that exists, those of the note's voice color before those of others.
    /// - Parameter isAround: for a consonant around the note, which is left out rather than taken from another color.
    private func find(_ tests: [String], for note: PhonemizerContext.Note, in context: PhonemizerContext, isAround: Bool = false) -> Oto? {
        let found = tests.compactMap { context.oto(lyric: $0, for: note, alternate: isAround ? context.alternate : nil) }
        return found.first { $0.colors.contains(note.voiceColor) } ?? (isAround ? nil : found.first)
    }

    private func ticks(_ milliseconds: Double, before tick: Int, _ timeAxis: TimeAxis) -> Int {
        let end = timeAxis.milliseconds(atTick: tick)
        return timeAxis.tick(atMilliseconds: end) - timeAxis.tick(atMilliseconds: end - milliseconds)
    }
}
