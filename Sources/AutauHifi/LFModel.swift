// Ported from OpenUtau (MIT, Copyright (c) 2014 StAkira): Analysis/LfModel.cs, which is ported from ciglet
// (https://github.com/Sleepwalking/ciglet): cig_lfmodel_from_rd,
// lfparam_from_lfmodel, cig_lfmodel_spectrum and cig_fzero, translated to C# and then to Swift.
//
// ciglet
// ===
//
// Copyright (c) 2016-2019, Kanru Hua
// All rights reserved.
//
// Redistribution and use in source and binary forms, with or without modification,
// are permitted provided that the following conditions are met:
//
// 1. Redistributions of source code must retain the above copyright notice, this
// list of conditions and the following disclaimer.
//
// 2. Redistributions in binary form must reproduce the above copyright notice,
// this list of conditions and the following disclaimer in the documentation and/or
// other materials provided with the distribution.
//
// 3. Neither the name of the copyright holder nor the names of its contributors
// may be used to endorse or promote products derived from this software without
// specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
// ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
// WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR
// ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
// LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
// ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
// SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
import Foundation

/// The model of the glottal flow derivative by Liljencrants and Fant, with an excitation of 1.
struct LFModel {
    private let period, te, ta, scale: Double
    private let angular, sine, cosine: Double
    private let e, a, e0: Double

    init(rd: Double, period: Double) {
        let rap = rd < 0.21 ? 1e-6 : (rd < 2.7 ? (-1 + 4.8 * rd) / 100 : 0.323 / rd)
        let rkp, rgp: Double
        if rd < 2.7 {
            rkp = (22.4 + 11.8 * rd) / 100
            rgp = 0.25 * rkp / ((0.11 * rd) / (0.5 + 1.2 * rkp) - rap)
        } else {
            let upper = 1 - 1 / (2.17 * rd)
            rgp = 9.3552e-3 + 5.96 / (7.96 - 2 * upper)
            rkp = 2 * rgp * upper - 1.0428
        }
        // Higher pitches are taken as this one, with its spectrum scaled.
        let highest = 800.0
        scale = max(1, 1 / period / highest)
        let t0 = max(period, 1 / highest)
        let tp = t0 / (2 * rgp)
        let te = tp * (rkp + 1), ta = t0 * rap
        let angular = .pi / tp
        let sine = sin(angular * te), cosine = cos(angular * te)

        let e = Self.root(from: 1, to: 2 / (ta + 1e-9)) { 1 - exp((te - t0) * $0) - ta * $0 }
        let decay = exp(e * (te - t0))
        let area = (1 - decay) / (e * e * ta) + (te - t0) * decay / (e * ta)
        // By Newton.
        var a = 0.0
        for _ in 0..<8 {
            let value = sine * area * a * a + sine * a + angular * exp(-a * te) + angular * angular * sine * area - angular * cosine
            a -= value / (2 * sine * area * a + sine - angular * te * exp(-a * te))
        }
        (self.period, self.te, self.ta, self.angular, self.sine, self.cosine, self.e, self.a) = (t0, te, ta, angular, sine, cosine, e, a)
        e0 = -1 / (exp(a * te) * sine)
    }

    private struct Complex {
        var re, im: Double
        static func + (a: Self, b: Self) -> Self { .init(re: a.re + b.re, im: a.im + b.im) }
        static func * (a: Self, b: Self) -> Self { .init(re: a.re * b.re - a.im * b.im, im: a.re * b.im + a.im * b.re) }
        static func / (a: Self, b: Self) -> Self {
            let square = b.re * b.re + b.im * b.im
            return .init(re: (a.re * b.re + a.im * b.im) / square, im: (a.im * b.re - a.re * b.im) / square)
        }
        static func exp(_ z: Self) -> Self {
            let size = Foundation.exp(z.re)
            return .init(re: size * cos(z.im), im: size * sin(z.im))
        }
    }

    /// Magnitudes at some frequencies, in Hz.
    func spectrum(at frequencies: [Double]) -> [Double] {
        frequencies.map { hz in
            let omega = 2 * .pi * hz / scale
            let s = Complex(re: a, im: -omega)
            let opening = Complex(re: e0, im: 0) / (s * s + Complex(re: angular * angular, im: 0))
                * (Complex(re: angular, im: 0) + Complex.exp(Complex(re: a * te, im: -omega * te)) * Complex(re: a * sine - angular * cosine, im: -omega * sine))
            let factor = e * (1 - e * ta)
            var rest = Complex(re: 0, im: -e * ta * omega)
            // It is not stable for small ones.
            if factor >= 1 {
                let turn = Complex.exp(Complex(re: 0, im: -omega * (period - te)))
                rest = rest + Complex(re: factor * (1 - turn.re), im: -factor * turn.im)
            }
            let closing = Complex.exp(Complex(re: 0, im: -omega * te)) / (Complex(re: 0, im: e * ta * omega) * Complex(re: e, im: omega)) * rest
            let sum = opening + closing
            let magnitude = hypot(sum.re, sum.im)
            return magnitude.isNaN ? 0 : magnitude
        }
    }

    /// Where a function is 0, by Brent.
    private static func root(from: Double, to: Double, of function: (Double) -> Double) -> Double {
        let precision = 1e-8
        var (a, b) = (from, to)
        var (fa, fb) = (function(a), function(b))
        if fa * fb >= 0 { return (a + b) / 2 }
        if abs(fa) < abs(fb) { (a, b, fa, fb) = (b, a, fb, fa) }
        var (c, fc, d) = (a, fa, 0.0)
        var bisected = true
        while abs(fb) > precision && abs(a - b) > precision {
            var s: Double
            if fa != fc && fb != fc {
                s = a * fb * fc / (fa - fb) / (fa - fc)
                s += b * fa * fc / (fb - fa) / (fb - fc)
                s += c * fa * fb / (fc - fa) / (fc - fb)
            } else {
                s = b - fb * (b - a) / (fb - fa)
            }
            let last = bisected ? abs(b - c) : abs(c - d)
            bisected = s < (3 * a + b) / 4 || s > b || abs(s - b) >= last * 0.5 || last < precision
            if bisected {
                s = (a + b) / 2
                if s == b || s == a { break }
            }
            let fs = function(s)
            (d, c, fc) = (c, b, fb)
            if fa * fs < 0 { (b, fb) = (s, fs) } else { (a, fa) = (s, fs) }
            if abs(fa) < abs(fb) { (a, b, fa, fb) = (b, a, fb, fa) }
        }
        return b
    }
}
