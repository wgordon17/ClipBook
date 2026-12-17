import Foundation

nonisolated enum Punycode {
    private static let base: UInt32 = 36
    private static let tmin: UInt32 = 1
    private static let tmax: UInt32 = 26
    private static let skew: UInt32 = 38
    private static let damp: UInt32 = 700
    private static let initialBias: UInt32 = 72
    private static let initialN: UInt32 = 128
    private static let maxInputLength = 59
    private static let maxOutputLength = 63

    static func decode(_ label: Substring) -> String? {
        let utf8 = label.utf8
        let byteCount = utf8.count
        guard byteCount <= maxInputLength else {
            return nil
        }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(byteCount)
        var lastDash: Int?

        for rawByte in utf8 {
            guard rawByte < 0x80 else {
                return nil
            }
            let b: UInt8 = (rawByte >= 0x41 && rawByte <= 0x5A) ? (rawByte + 0x20) : rawByte
            if b == 0x2D {
                lastDash = bytes.count
            } else if !((b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x7A)) {
                return nil
            }
            bytes.append(b)
        }

        var output: [UInt32] = []
        output.reserveCapacity(maxOutputLength)
        var index = 0

        if let dash = lastDash {
            for pos in 0..<dash {
                output.append(UInt32(bytes[pos]))
            }
            index = dash + 1
        }

        var n = initialN
        var i: UInt32 = 0
        var bias = initialBias

        while index < bytes.count {
            let oldi = i
            var w: UInt32 = 1
            var k = base

            while true {
                guard index < bytes.count else {
                    return nil
                }
                let b = bytes[index]
                index += 1

                guard let digit = decodeDigit(b) else {
                    return nil
                }

                let (dw, overflow1) = digit.multipliedReportingOverflow(by: w)
                guard !overflow1 else {
                    return nil
                }
                let (newI, overflow2) = i.addingReportingOverflow(dw)
                guard !overflow2 else {
                    return nil
                }
                i = newI

                let t: UInt32
                if k <= bias {
                    t = tmin
                } else if k >= bias + tmax {
                    t = tmax
                } else {
                    t = k - bias
                }

                if digit < t {
                    break
                }

                let (newW, overflow3) = w.multipliedReportingOverflow(by: base - t)
                guard !overflow3 else {
                    return nil
                }
                w = newW

                let (newK, overflow4) = k.addingReportingOverflow(base)
                guard !overflow4 else {
                    return nil
                }
                k = newK
            }

            let outCountPlusOne = UInt32(output.count) + 1
            bias = adapt(delta: i - oldi, numPoints: outCountPlusOne, firstTime: oldi == 0)

            let (newN, overflow5) = n.addingReportingOverflow(i / outCountPlusOne)
            guard !overflow5 else {
                return nil
            }
            n = newN
            i %= outCountPlusOne

            guard n <= 0x10FFFF, UnicodeScalar(n) != nil else {
                return nil
            }
            // Defensive: the 59-byte input cap keeps the output under 63 today.
            guard output.count < maxOutputLength else {
                return nil
            }

            output.insert(n, at: Int(i))
            i += 1
        }

        var result = ""
        result.unicodeScalars.reserveCapacity(output.count)
        for value in output {
            guard let scalar = UnicodeScalar(value) else {
                return nil
            }
            result.unicodeScalars.append(scalar)
        }
        return result
    }

    @inline(__always)
    private static func decodeDigit(_ b: UInt8) -> UInt32? {
        if b >= 0x61 && b <= 0x7A {
            return UInt32(b - 0x61)
        }
        if b >= 0x30 && b <= 0x39 {
            return UInt32(b - 0x30 + 26)
        }
        return nil
    }

    private static func adapt(delta: UInt32, numPoints: UInt32, firstTime: Bool) -> UInt32 {
        var d = firstTime ? (delta / damp) : (delta / 2)
        d += d / numPoints
        var k: UInt32 = 0
        let threshold = ((base - tmin) * tmax) / 2
        while d > threshold {
            d /= (base - tmin)
            k += base
        }
        return k + (((base - tmin + 1) * d) / (d + skew))
    }
}
