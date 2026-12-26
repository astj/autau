import Foundation

/// The discrete Fourier transform of a power of two of values, in place.
package struct FourierTransform {
    package let count: Int
    private let cosines: [Double]
    private let sines: [Double]

    package init(count: Int) {
        precondition(count > 1 && count & (count - 1) == 0)
        self.count = count
        cosines = (0..<count / 2).map { cos(2 * .pi * Double($0) / Double(count)) }
        sines = (0..<count / 2).map { sin(2 * .pi * Double($0) / Double(count)) }
    }

    package func forward(_ real: inout [Double], _ imaginary: inout [Double]) {
        transform(&real, &imaginary)
    }

    /// Undoes `forward`, scale included.
    package func inverse(_ real: inout [Double], _ imaginary: inout [Double]) {
        // Swapping the parts before and after turns the direction around.
        transform(&imaginary, &real)
        for i in 0..<count {
            real[i] /= Double(count)
            imaginary[i] /= Double(count)
        }
    }

    private func transform(_ real: inout [Double], _ imaginary: inout [Double]) {
        precondition(real.count == count && imaginary.count == count)
        real.withUnsafeMutableBufferPointer { re in
            imaginary.withUnsafeMutableBufferPointer { im in
                var reversed = 0
                for i in 1..<count {
                    var bit = count >> 1
                    while reversed & bit != 0 {
                        reversed ^= bit
                        bit >>= 1
                    }
                    reversed |= bit
                    if i < reversed {
                        re.swapAt(i, reversed)
                        im.swapAt(i, reversed)
                    }
                }
                var half = 1
                while half < count {
                    let step = count / (2 * half)
                    for start in stride(from: 0, to: count, by: 2 * half) {
                        for k in 0..<half {
                            let (c, s) = (cosines[k * step], sines[k * step])
                            let (a, b) = (start + k, start + k + half)
                            let (x, y) = (re[b] * c + im[b] * s, im[b] * c - re[b] * s)
                            (re[b], im[b]) = (re[a] - x, im[a] - y)
                            (re[a], im[a]) = (re[a] + x, im[a] + y)
                        }
                    }
                    half *= 2
                }
            }
        }
    }
}
