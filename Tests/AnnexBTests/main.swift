import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

func expectError(_ bytes: Data) {
    do {
        _ = try AnnexBAccessUnit(data: bytes)
        fatalError("Expected malformed Annex B to fail")
    } catch { /* expected */ }
}

let mixed = Data([0, 0, 0, 1, 0x67, 0x42, 0, 0x1f,
                  0, 0, 1, 0x68, 0xce,
                  0, 0, 0, 1, 0x65, 0xaa])
let parsed = try AnnexBAccessUnit(data: mixed)
check(parsed.units.map(\.type) == [7, 8, 5], "Mixed 3/4-byte start codes")
check(parsed.containsIDR && parsed.containsPicture, "IDR classification")
check(parsed.pictureSampleData() == Data([0, 0, 0, 2, 0x65, 0xaa]), "AVCC sample excludes SPS/PPS")
let padded = try AnnexBAccessUnit(data: Data([0]) + mixed + Data([0, 0]))
check(padded.units.map(\.bytes) == parsed.units.map(\.bytes), "Leading/trailing zero bytes")
expectError(Data())
expectError(Data([0x65, 0x80]))
expectError(Data([8, 0, 0, 1, 0x65, 0x80]))
expectError(Data([0, 0, 1, 0xe5, 0x80]))
expectError(Data([0, 0, 1, 0, 0, 1, 0x65, 0x80]))
expectError(Data(repeating: 0, count: AnnexBAccessUnit.maximumBytes + 1))
print("PASS: Annex B parsing, AVCC conversion, and malformed-input cases")
