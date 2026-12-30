import Foundation

/// Cauchy Reed-Solomon erasure decoding compatible with Chiaki's PS5 FEC.
/// PS5 video frames are split into k source units and m Cauchy parity units in
/// GF(2^8); any k of the k+m units are enough to reconstruct the source units.
enum PSFEC {
    private static let primitivePolynomial = 0x11d

    private static let (expTable, logTable): ([UInt8], [UInt8]) = {
        var exp = [UInt8](repeating: 0, count: 512)
        var log = [UInt8](repeating: 0, count: 256)
        var x = 1
        for i in 0..<255 {
            exp[i] = UInt8(x)
            log[x] = UInt8(i)
            x <<= 1
            if x & 0x100 != 0 {
                x ^= primitivePolynomial
            }
        }
        for i in 255..<512 {
            exp[i] = exp[i - 255]
        }
        log[0] = 0
        return (exp, log)
    }()

    @inline(__always)
    static func multiply(_ a: UInt8, _ b: UInt8) -> UInt8 {
        guard a != 0, b != 0 else { return 0 }
        return expTable[Int(logTable[Int(a)]) + Int(logTable[Int(b)])]
    }

    static func inverse(_ value: UInt8) -> UInt8 {
        guard value != 0 else { return 0 }
        return expTable[255 - Int(logTable[Int(value)])]
    }

    static func divide(_ numerator: UInt8, _ denominator: UInt8) -> UInt8 {
        guard numerator != 0, denominator != 0 else { return 0 }
        var diff = Int(logTable[Int(numerator)]) - Int(logTable[Int(denominator)])
        if diff < 0 { diff += 255 }
        return expTable[diff]
    }

    /// Matches jerasure's cauchy_original_coding_matrix(k, m, 8):
    /// M[i, j] = 1 / (i ^ (m + j)) in GF(2^8).
    static func cauchyMatrix(k: Int, m: Int) -> [UInt8] {
        guard k > 0, m > 0 else { return [] }
        var matrix = [UInt8](repeating: 0, count: k * m)
        for i in 0..<m {
            for j in 0..<k {
                let denominator = UInt8(truncatingIfNeeded: i ^ (m + j))
                matrix[i * k + j] = inverse(denominator)
            }
        }
        return matrix
    }

    /// Encodes k padded source units into m parity units (used by tests).
    static func encode(sourceUnits: [[UInt8]], m: Int, unitSize: Int) -> [[UInt8]] {
        let k = sourceUnits.count
        guard k > 0, m > 0 else { return [] }
        let matrix = cauchyMatrix(k: k, m: m)
        var parity = [[UInt8]](repeating: [UInt8](repeating: 0, count: unitSize), count: m)
        for p in 0..<m {
            var out = [UInt8](repeating: 0, count: unitSize)
            for j in 0..<k {
                let coeff = matrix[p * k + j]
                guard coeff != 0 else { continue }
                let source = sourceUnits[j]
                for b in 0..<unitSize {
                    out[b] ^= multiply(coeff, b < source.count ? source[b] : 0)
                }
            }
            parity[p] = out
        }
        return parity
    }

    /// Reconstructs erased source units in-place inside `frameBuffer`.
    /// Units are stored contiguously at `index * stride`; each unit is `unitSize` bytes.
    static func decode(
        frameBuffer: inout [UInt8],
        unitSize: Int,
        stride: Int,
        k: Int,
        m: Int,
        erasures: [Int]
    ) -> Bool {
        let total = k + m
        guard k > 0, m > 0, unitSize > 0, stride >= unitSize,
              erasures.count <= m, frameBuffer.count >= total * stride else { return false }
        let erasureSet = Set(erasures)
        guard erasureSet.allSatisfy({ $0 >= 0 && $0 < total }) else { return false }

        let available = (0..<total).filter { !erasureSet.contains($0) }
        guard available.count >= k else { return false }
        let chosen = Array(available.prefix(k))

        let cauchy = cauchyMatrix(k: k, m: m)
        var subMatrix = [UInt8](repeating: 0, count: k * k)
        for (row, unitIndex) in chosen.enumerated() {
            if unitIndex < k {
                subMatrix[row * k + unitIndex] = 1
            } else {
                let p = unitIndex - k
                for col in 0..<k {
                    subMatrix[row * k + col] = cauchy[p * k + col]
                }
            }
        }
        guard let inverseMatrix = invert(subMatrix, size: k) else { return false }

        for erased in erasures where erased < k {
            var recovered = [UInt8](repeating: 0, count: unitSize)
            for row in 0..<k {
                let coeff = inverseMatrix[erased * k + row]
                guard coeff != 0 else { continue }
                let sourceOffset = chosen[row] * stride
                for byte in 0..<unitSize {
                    recovered[byte] ^= multiply(coeff, frameBuffer[sourceOffset + byte])
                }
            }
            let destination = erased * stride
            for byte in 0..<unitSize {
                frameBuffer[destination + byte] = recovered[byte]
            }
        }
        return true
    }

    private static func invert(_ matrix: [UInt8], size: Int) -> [UInt8]? {
        guard size > 0, matrix.count == size * size else { return nil }
        let width = size * 2
        var augmented = [UInt8](repeating: 0, count: size * width)
        for row in 0..<size {
            for col in 0..<size {
                augmented[row * width + col] = matrix[row * size + col]
            }
            augmented[row * width + size + row] = 1
        }

        for col in 0..<size {
            var pivot = col
            while pivot < size, augmented[pivot * width + col] == 0 {
                pivot += 1
            }
            guard pivot < size else { return nil }
            if pivot != col {
                for c in 0..<width {
                    augmented.swapAt(col * width + c, pivot * width + c)
                }
            }
            let pivotValue = augmented[col * width + col]
            let pivotInverse = inverse(pivotValue)
            for c in 0..<width {
                augmented[col * width + c] = multiply(augmented[col * width + c], pivotInverse)
            }
            for row in 0..<size where row != col {
                let factor = augmented[row * width + col]
                guard factor != 0 else { continue }
                for c in 0..<width {
                    augmented[row * width + c] ^= multiply(factor, augmented[col * width + c])
                }
            }
        }

        var result = [UInt8](repeating: 0, count: size * size)
        for row in 0..<size {
            for col in 0..<size {
                result[row * size + col] = augmented[row * width + size + col]
            }
        }
        return result
    }
}
