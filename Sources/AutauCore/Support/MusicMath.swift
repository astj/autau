// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Util/MusicMath.cs
import Foundation

enum MusicMath {
    static let toneCount = 12 * 11
    private static let semitone = pow(2, 1.0 / 12)

    static func toneToFrequency(_ tone: Double) -> Double {
        440 * pow(semitone, tone - 69)
    }

    /// MIDI note number of a name such as "C4", "F#3" or "Bb2"; nil when it is not one.
    static func tone(named name: String) -> Int? {
        let scalars = Array(name.unicodeScalars)
        guard scalars.count >= 2 else { return nil }
        let offsets: [Unicode.Scalar: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        guard var tone = offsets[scalars[0]] else { return nil }
        var octaveStart = 1
        if scalars[1] == "#", scalars[0] != "E", scalars[0] != "B" {
            tone += 1
            octaveStart = 2
        } else if scalars[1] == "b", scalars[0] != "C", scalars[0] != "F" {
            tone -= 1
            octaveStart = 2
        }
        var octaveText = String.UnicodeScalarView()
        octaveText.append(contentsOf: scalars[octaveStart...])
        guard let octave = Int(String(octaveText).trimmed), (-100...100).contains(octave) else { return nil }
        return 12 * (octave + 1) + tone
    }

    /// The tones of "C1-C4" or "C4"; empty when it is neither.
    static func toneRange(_ text: String) -> ClosedRange<Int>? {
        if let single = tone(named: text), single >= 0 {
            return single...single
        }
        for index in text.indices.dropFirst() where text[index] == "-" {
            if let start = tone(named: String(text[..<index])), let end = tone(named: String(text[text.index(after: index)...])),
               start >= 0, end >= start {
                return start...end
            }
        }
        return nil
    }

    /// The value at `x` on the way from (x0, y0) to (x1, y1).
    static func interpolate(_ shape: PitchPoint.Shape, _ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double, at x: Double) -> Double {
        if x1 - x0 < 0.001 {
            return y1
        }
        let t = (x - x0) / (x1 - x0)
        switch shape {
        case .sineInOut: return y0 + (y1 - y0) * (1 - cos(t * .pi)) / 2
        case .sineIn: return y0 + (y1 - y0) * (1 - cos(t * .pi / 2))
        case .sineOut: return y0 + (y1 - y0) * sin(t * .pi / 2)
        case .linear: return y0 + (y1 - y0) * (x - x0) / (x1 - x0)
        }
    }
}

extension Double {
    /// Half to even, as .NET's Math.Round.
    var roundedToEven: Double { rounded(.toNearestOrEven) }
    /// Three decimals, as OpenUtau keeps oto values.
    var roundedToThousandth: Double { (self * 1000).roundedToEven / 1000 }
}
