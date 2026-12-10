import Foundation
import XCTest
@testable import CarLifeCore

final class FrameCodecTests: XCTestCase {
    func testCommandGoldenHeaderIsUInt16LengthAndReserved() throws {
        let frame = CarLifeFrame(channel: .command, messageID: 0x00018001,
                                 payload: Data([0x08, 0x01, 0x10, 0x00]))
        XCTAssertEqual(try CarLifeFrameCodec.encode(frame),
                       Data([0, 4, 0, 0, 0, 1, 0x80, 1, 0x08, 1, 0x10, 0]))
    }

    func testEverySplitPointAndCoalescedPackets() throws {
        let expected = CarLifeFrame(channel: .video, messageID: 0x20001,
                                   timestamp: 0x10203040, payload: Data([0, 0, 1, 0x65, 0x88]))
        let bytes = try CarLifeFrameCodec.encode(expected)
        for split in 0...bytes.count {
            var parser = CarLifeFrameParser(channel: .video)
            var frames = try parser.append(Data(bytes.prefix(split)))
            frames += try parser.append(Data(bytes.dropFirst(split)) + bytes)
            XCTAssertEqual(frames, [expected, expected], "split \(split)")
            XCTAssertEqual(parser.bufferedByteCount, 0)
        }
    }

    func testOneByteAtATimeAndEmptyHeartbeat() throws {
        let expected = CarLifeFrame(channel: .video, messageID: 0x20002)
        var parser = CarLifeFrameParser(channel: .video)
        var frames: [CarLifeFrame] = []
        for byte in try CarLifeFrameCodec.encode(expected) {
            frames += try parser.append(Data([byte]))
        }
        XCTAssertEqual(frames, [expected])
    }

    func testRejectsFourByteControlLengthLayout() {
        var parser = CarLifeFrameParser(channel: .command)
        // A 32-bit length of 4 would place 4 in the reserved field.
        XCTAssertThrowsError(try parser.append(Data([0, 0, 0, 4, 0, 1, 0x80, 1]))) {
            XCTAssertEqual($0 as? CarLifeFrameError, .nonzeroReserved(4))
        }
    }

    func testOversizedVideoIsRejectedBeforePayloadArrives() {
        var parser = CarLifeFrameParser(channel: .video)
        XCTAssertThrowsError(try parser.append(Data([0xff, 0xff, 0xff, 0xff, 0, 0, 0, 0, 0, 2, 0, 1])))
    }

    func testResetDiscardsIncompleteOldSession() throws {
        var parser = CarLifeFrameParser(channel: .touch)
        _ = try parser.append(Data([0, 12, 0]))
        parser.reset()
        let frame = CarLifeFrame(channel: .touch, messageID: 0x68001, payload: Data([8, 0]))
        XCTAssertEqual(try parser.append(CarLifeFrameCodec.encode(frame)), [frame])
    }
}
