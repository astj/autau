// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Classic/SharpWavtool.cs.
// Peak filter based on NWaves (MIT, Copyright (c) 2017 Tim): IirPeak and ZiFilter.ZeroPhase.
import Foundation

/// Phase measurements at the two fades of a resampled phoneme.
struct PhaseWindow: Hashable, Sendable {
    let start: Int
    let frequency: Double

    init(center: Float, offset: Int, sampleCount: Int, frequencyAt: (Int) -> Double) {
        start = max(0, Int(center) - 440)
        let length = min(880, max(0, sampleCount - start))
        frequency = frequencyAt(offset + start + length / 2)
    }

    func phase(in samples: [Float], offset: Int) -> Double? {
        let end = min(samples.count, start + 880)
        guard end - start > 6, frequency > 0, frequency < 22050 else { return nil }
        let window = filtered(Array(samples[start..<end]))
        guard let peak = window.max(), peak <= 10 else { return nil }
        func isPeak(_ i: Int) -> Bool {
            window[i] >= window[i - 1] && window[i] >= window[i + 1]
        }
        let middle = window.count / 2
        let left = (1..<middle).reversed().first(where: isPeak) ?? 0
        guard let right = (middle..<(window.count - 1)).first(where: isPeak),
              abs(frequency - 44100 / Double(right - left)) <= frequency * 0.25 else { return nil }
        let cycles = (Double(offset + start) + Double(left + right) * 0.5) / 44100 * frequency
        return 2 * .pi * (cycles.roundedToEven - cycles)
    }

    /// Zero-phase bandpass at the expected fundamental (Q = 5). Reflect six samples
    /// around either end and start each pass in the steady state for a constant input.
    private func filtered(_ input: [Float]) -> [Float] {
        let omega = 2 * (frequency / 44100) * .pi
        let gain = 1 / (1 + tan(omega / 10))
        let b = Float(1 - gain)
        let a1 = Float(-2 * cos(omega) * gain)
        let a2 = Float(2 * gain - 1)
        var first = Float((gain - 1) * Double(2 * input[0] - input[6]))
        var second = first
        func process(_ x: Float) -> Float {
            let y = b * x + first
            first = second - a1 * y
            second = -b * x - a2 * y
            return y
        }
        for i in (1...6).reversed() { _ = process(2 * input[0] - input[i]) }
        var output = input.map(process)
        let last = input.count - 1
        let edge = (1...6).map { process(2 * input[last] - input[last - $0]) }
        first = Float((gain - 1) * Double(edge[5]))
        second = first
        for x in edge.reversed() { _ = process(x) }
        for i in output.indices.reversed() { output[i] = process(output[i]) }
        return output
    }
}

/// Per-phrase state. The previous shift changes the phase seen by the next head.
struct PhaseAlignment {
    private var tail: Double?
    private var correction = 0

    mutating func shift(head: PhaseWindow, tail: PhaseWindow, samples: [Float], offset: Int) -> Int {
        defer { self.tail = tail.phase(in: samples, offset: offset) }
        guard let previous = self.tail, let current = head.phase(in: samples, offset: offset) else {
            correction = 0
            return 0
        }
        let angle = Double(correction) * 2 * .pi / 44100 * head.frequency
        var difference = (current - (previous - angle)).truncatingRemainder(dividingBy: 2 * .pi)
        if difference < 0 { difference += 2 * .pi }
        if difference > .pi { difference -= 2 * .pi }
        correction = Int(difference / 2 / .pi * 44100 / head.frequency)
        return correction
    }
}
