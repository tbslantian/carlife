// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// One complete H.264 access unit after transport framing/decryption.
/// TCP chunks must be reassembled by the transport before reaching this parser.
struct AnnexBAccessUnit {
    struct NALUnit {
        let bytes: Data
        let type: UInt8

        var isPicture: Bool { (1...5).contains(type) }
        var isIDR: Bool { type == 5 }
        var isParameterSet: Bool { type == 7 || type == 8 }
    }

    enum ParseError: Error, LocalizedError {
        case empty, tooLarge, missingStartCode, invalidPrefix, emptyNAL, invalidNAL

        var errorDescription: String? {
            switch self {
            case .empty: return "H.264 access unit is empty."
            case .tooLarge: return "H.264 access unit exceeds the size limit."
            case .missingStartCode: return "H.264 payload has no Annex B start code."
            case .invalidPrefix: return "Unexpected bytes precede the first H.264 start code."
            case .emptyNAL: return "H.264 access unit contains an empty NAL unit."
            case .invalidNAL: return "H.264 NAL header is invalid."
            }
        }
    }

    static let maximumBytes = 8 * 1024 * 1024
    let units: [NALUnit]

    var containsPicture: Bool { units.contains(where: \.isPicture) }
    var containsIDR: Bool { units.contains(where: \.isIDR) }

    init(data: Data) throws {
        guard !data.isEmpty else { throw ParseError.empty }
        guard data.count <= Self.maximumBytes else { throw ParseError.tooLarge }
        let bytes = [UInt8](data)
        var boundaries: [(offset: Int, length: Int)] = []
        var cursor = 0

        while cursor + 2 < bytes.count {
            if bytes[cursor] == 0, bytes[cursor + 1] == 0 {
                if cursor + 3 < bytes.count, bytes[cursor + 2] == 0, bytes[cursor + 3] == 1 {
                    boundaries.append((cursor, 4))
                    cursor += 4
                    continue
                }
                if bytes[cursor + 2] == 1 {
                    boundaries.append((cursor, 3))
                    cursor += 3
                    continue
                }
            }
            cursor += 1
        }

        guard let first = boundaries.first else { throw ParseError.missingStartCode }
        guard bytes[..<first.offset].allSatisfy({ $0 == 0 }) else { throw ParseError.invalidPrefix }

        var parsed: [NALUnit] = []
        parsed.reserveCapacity(boundaries.count)
        for index in boundaries.indices {
            let start = boundaries[index].offset + boundaries[index].length
            var end = index + 1 < boundaries.count ? boundaries[index + 1].offset : bytes.count
            // Annex B allows trailing_zero_8bits outside the NAL unit. This also
            // excludes optional CABAC padding from the length-prefixed sample.
            while end > start, bytes[end - 1] == 0 { end -= 1 }
            guard end > start else { throw ParseError.emptyNAL }
            let header = bytes[start]
            let type = header & 0x1f
            guard header & 0x80 == 0, (1...23).contains(type) else { throw ParseError.invalidNAL }
            parsed.append(NALUnit(bytes: Data(bytes[start..<end]), type: type))
        }
        units = parsed
    }

    /// VideoToolbox accepts AVCC: a big-endian 32-bit length before each NAL.
    /// SPS/PPS live in CMVideoFormatDescription rather than the picture sample.
    func pictureSampleData() -> Data {
        let pictureUnits = units.filter { !$0.isParameterSet }
        var output = Data()
        output.reserveCapacity(pictureUnits.reduce(0) { $0 + $1.bytes.count + 4 })
        for unit in pictureUnits {
            let size = UInt32(unit.bytes.count)
            output.append(UInt8(truncatingIfNeeded: size >> 24))
            output.append(UInt8(truncatingIfNeeded: size >> 16))
            output.append(UInt8(truncatingIfNeeded: size >> 8))
            output.append(UInt8(truncatingIfNeeded: size))
            output.append(unit.bytes)
        }
        return output
    }
}
