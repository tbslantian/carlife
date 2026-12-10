// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
import SwiftProtobuf
@testable import CarLifeCore

final class SessionTests: XCTestCase {
    private final class Clock {
        var value: TimeInterval = 100
    }

    private func incoming<M: SwiftProtobuf.Message>(_ id: CarLifeMessageID,
                                                    _ message: M) throws -> CarLifeFrame {
        try CarLifeFrame(id: id, message: message)
    }

    private func match(_ session: CarLifeSession) throws {
        var status = CLProtocolVersionMatchStatus()
        status.matchStatus = 1
        session.receive(try incoming(.mdProtocolVersionMatchStatus, status))
    }

    private func negotiate(_ session: CarLifeSession, width: Int32 = 1280,
                           height: Int32 = 720) throws {
        try match(session)
        session.receive(try incoming(.mdInfo, CLDeviceInfo()))
        var reply = CLVideoEncoderInfo()
        reply.width = width
        reply.height = height
        reply.frameRate = 30
        session.receive(try incoming(.mdVideoEncoderInitDone, reply))
    }

    private func firstVideo(_ session: CarLifeSession) {
        session.receive(CarLifeFrame(channel: .video,
                                     messageID: CarLifeMessageID.videoData.rawValue,
                                     timestamp: 123, payload: Data([0, 0, 0, 1, 0x65, 0x88])))
    }

    func testProtocolVersionUsesActualProto2Tags() throws {
        var sent: [CarLifeFrame] = []
        let session = CarLifeSession()
        session.onSend = { sent.append($0) }
        session.start(width: 1280, height: 720, fps: 30)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent[0].channel, .command)
        XCTAssertEqual(sent[0].messageID, 0x18001)
        XCTAssertEqual(sent[0].payload, Data([0x08, 0x01, 0x10, 0x00]))
        XCTAssertEqual(session.state, .negotiating)
    }

    func testHandshakeWaitsForDeviceInfoThenRealEncoderAckAndVideo() throws {
        var sent: [UInt32] = []
        var formats: [(Int32, Int32)] = []
        var timestamps: [UInt32] = []
        let session = CarLifeSession()
        session.onSend = { sent.append($0.messageID) }
        session.onVideoFormat = { formats.append(($0, $1)) }
        session.onVideo = { _, timestamp in timestamps.append(timestamp) }
        session.start(width: 1280, height: 720, fps: 30)
        firstVideo(session)
        XCTAssertTrue(timestamps.isEmpty)
        try match(session)
        XCTAssertEqual(sent, [0x18001, 0x18027])
        session.receive(try incoming(.mdInfo, CLDeviceInfo()))
        XCTAssertEqual(sent, [0x18001, 0x18027, 0x18003, 0x18007])
        firstVideo(session)
        XCTAssertTrue(timestamps.isEmpty)
        var reply = CLVideoEncoderInfo()
        reply.width = 1920
        reply.height = 1080
        reply.frameRate = 30
        session.receive(try incoming(.mdVideoEncoderInitDone, reply))
        XCTAssertEqual(sent.last, 0x18009)
        XCTAssertEqual(session.state, .awaitingVideo)
        XCTAssertEqual(formats.count, 1)
        XCTAssertEqual(formats[0].0, 1920)
        XCTAssertEqual(formats[0].1, 1080)
        firstVideo(session)
        XCTAssertEqual(session.state, .streaming)
        XCTAssertEqual(timestamps, [123])
    }

    func testTouchIncludesExplicitZeroAndClampsToNegotiatedDimensions() throws {
        var sent: [CarLifeFrame] = []
        let session = CarLifeSession()
        session.onSend = { sent.append($0) }
        session.start(width: 1280, height: 720, fps: 30)
        try negotiate(session, width: 800, height: 480)
        session.sendTouch(action: 0, x: 1, y: 1)
        XCTAssertNotEqual(sent.last?.messageID, 0x68001)
        firstVideo(session)
        session.sendTouch(action: 0, x: 0, y: 0)
        XCTAssertEqual(sent.last?.payload, Data([0x08, 0, 0x10, 0, 0x18, 0]))
        session.sendTouch(action: 2, x: 2000, y: -5)
        let touch = try CLTouchAction(serializedBytes: XCTUnwrap(sent.last).payload)
        XCTAssertEqual(touch.action, 2)
        XCTAssertEqual(touch.x, 799)
        XCTAssertEqual(touch.y, 0)
        session.sendTouch(action: 3, x: 20, y: 30)
        XCTAssertEqual(try CLTouchAction(serializedBytes: XCTUnwrap(sent.last).payload).action, 3)
        XCTAssertEqual(sent.last?.channel, .touch)
    }

    func testHomeAndBackAreCarLifeCodesRatherThanAndroidCodes() throws {
        var sent: [CarLifeFrame] = []
        let session = CarLifeSession()
        session.onSend = { sent.append($0) }
        session.start(width: 1280, height: 720, fps: 30)
        try negotiate(session)
        firstVideo(session)
        session.sendKey(CarLifeKeyCode.home)
        XCTAssertEqual(sent.last?.messageID, 0x68008)
        XCTAssertEqual(sent.last?.payload, Data([0x08, 0x01]))
        session.sendKey(CarLifeKeyCode.back)
        XCTAssertEqual(sent.last?.payload, Data([0x08, 0x0E]))
    }

    func testVersionMismatchFailsWithoutStartingEncoder() throws {
        var sent: [CarLifeFrame] = []
        var failures: [String] = []
        let session = CarLifeSession()
        session.onSend = { sent.append($0) }
        session.onFailure = { failures.append($0) }
        session.start(width: 1280, height: 720, fps: 30)
        var status = CLProtocolVersionMatchStatus()
        status.matchStatus = 2
        session.receive(try incoming(.mdProtocolVersionMatchStatus, status))
        firstVideo(session)
        XCTAssertEqual(session.state, .failed)
        XCTAssertEqual(failures.count, 1)
        XCTAssertEqual(sent.count, 1)
    }

    func testMalformedRequiredFieldsFailClosed() throws {
        let session = CarLifeSession()
        var failures = 0
        session.onFailure = { _ in failures += 1 }
        session.start(width: 1280, height: 720, fps: 30)
        session.receive(CarLifeFrame(channel: .command, messageID: 0x10002, payload: Data()))
        XCTAssertEqual(failures, 1)
        XCTAssertEqual(session.state, .failed)
        XCTAssertThrowsError(try CLVideoEncoderInfo(serializedBytes: Data([0x08, 0x01])))
    }

    func testEncryptionRequestReportsUnsupportedWithoutFalseSuccess() throws {
        var sent: [CarLifeFrame] = []
        var failure = ""
        let session = CarLifeSession()
        session.onSend = { sent.append($0) }
        session.onFailure = { failure = $0 }
        session.start(width: 1280, height: 720, fps: 30)
        try match(session)
        session.receive(CarLifeFrame(channel: .command, messageID: 0x1006A))
        firstVideo(session)
        XCTAssertEqual(session.state, .failed)
        XCTAssertTrue(failure.contains("加密"))
        XCTAssertFalse(sent.contains { $0.messageID == 0x1806B || $0.messageID == 0x18009 })
    }

    func testFeaturesDeclareNoEncryptionAndNoAudioPlayback() throws {
        var sent: [CarLifeFrame] = []
        let session = CarLifeSession()
        session.onSend = { sent.append($0) }
        session.start(width: 1280, height: 720, fps: 30)
        try match(session)
        session.receive(CarLifeFrame(channel: .command, messageID: 0x10051))
        let reply = try CLFeatureConfigList(serializedBytes: XCTUnwrap(sent.last).payload)
        XCTAssertEqual(sent.last?.messageID, 0x18052)
        XCTAssertEqual(reply.cnt, Int32(reply.featureConfig.count))
        XCTAssertEqual(reply.featureConfig.first { $0.key == "CONTENT_ENCRYPTION" }?.value, 0)
        XCTAssertEqual(reply.featureConfig.first { $0.key == "CONNECT_TYPE" }?.value, 5)
        XCTAssertFalse(reply.huBtAudioSupport)
    }

    func testHeartbeatDoesNotOverrideHandshakeDeadline() throws {
        let clock = Clock()
        var sent: [CarLifeFrame] = []
        var failures = 0
        let session = CarLifeSession(now: { clock.value })
        session.onSend = { sent.append($0) }
        session.onFailure = { _ in failures += 1 }
        session.start(width: 1280, height: 720, fps: 30)
        try match(session)
        clock.value += 1
        session.tick()
        XCTAssertEqual(sent.last?.channel, .video)
        XCTAssertEqual(sent.last?.messageID, 0x20002)
        clock.value += 14
        session.receive(CarLifeFrame(channel: .media, messageID: 0x30006, payload: Data([0])))
        session.tick()
        XCTAssertEqual(failures, 1)
        XCTAssertEqual(session.state, .failed)
    }

    func testStreamingSilenceTimesOutAndStopSuppressesAllOutput() throws {
        let clock = Clock()
        let session = CarLifeSession(now: { clock.value })
        var sent = 0
        session.onSend = { _ in sent += 1 }
        session.start(width: 1280, height: 720, fps: 30)
        try negotiate(session)
        firstVideo(session)
        clock.value += 15
        session.tick()
        XCTAssertEqual(session.state, .failed)
        session.stop()
        let count = sent
        session.tick()
        session.requestKeyframe()
        session.sendKey(1)
        session.sendTouch(action: 0, x: 0, y: 0)
        firstVideo(session)
        XCTAssertEqual(sent, count)
        XCTAssertEqual(session.state, .idle)
    }

    func testReentrantStopDoesNotSendEncoderStart() throws {
        var sent: [CarLifeFrame] = []
        let session = CarLifeSession()
        session.onSend = { sent.append($0) }
        session.onVideoFormat = { _, _ in session.stop() }
        session.start(width: 1280, height: 720, fps: 30)
        try negotiate(session)
        XCTAssertEqual(session.state, .idle)
        XCTAssertFalse(sent.contains { $0.messageID == 0x18009 })
    }

    func testVideoRequestIsNotMisinterpretedAsEncoderAck() throws {
        var sent: [CarLifeFrame] = []
        let session = CarLifeSession()
        session.onSend = { sent.append($0) }
        session.start(width: 1280, height: 720, fps: 30)
        try match(session)
        session.receive(try incoming(.mdInfo, CLDeviceInfo()))
        session.receive(CarLifeFrame(channel: .command, messageID: 0x1000F))
        XCTAssertEqual(session.state, .negotiating)
        XCTAssertFalse(sent.contains { $0.messageID == 0x18009 })
    }

    func testEncoderResetRequiresANewAcknowledgment() throws {
        var sent: [CarLifeFrame] = []
        let session = CarLifeSession()
        session.onSend = { sent.append($0) }
        session.start(width: 1280, height: 720, fps: 30)
        try negotiate(session)
        firstVideo(session)
        session.requestKeyframe()
        XCTAssertEqual(Array(sent.suffix(2).map(\.messageID)), [0x1800B, 0x18007])
        XCTAssertEqual(session.state, .negotiating)
        firstVideo(session)
        XCTAssertEqual(session.state, .negotiating)
    }

    func testEncoderRestartReleasesHeldFingerBeforeDisablingTouches() throws {
        var sent: [CarLifeFrame] = []
        let session = CarLifeSession()
        session.onSend = { sent.append($0) }
        session.start(width: 1280, height: 720, fps: 30)
        try negotiate(session)
        firstVideo(session)
        session.sendTouch(action: 0, x: 400, y: 200)
        session.requestKeyframe()
        let sequence = Array(sent.suffix(3))
        XCTAssertEqual(sequence.map(\.messageID), [0x68001, 0x1800B, 0x18007])
        let cancel = try CLTouchAction(serializedBytes: sequence[0].payload)
        XCTAssertEqual(cancel.action, 3)
        XCTAssertEqual(cancel.x, 400)
        XCTAssertEqual(cancel.y, 200)
        let count = sent.count
        session.sendTouch(action: 1, x: 401, y: 201)
        XCTAssertEqual(sent.count, count)
    }

    func testMoveWithoutDownCannotCreateAStuckGesture() throws {
        var sent: [CarLifeFrame] = []
        let session = CarLifeSession()
        session.onSend = { sent.append($0) }
        session.start(width: 1280, height: 720, fps: 30)
        try negotiate(session)
        firstVideo(session)
        let count = sent.count
        session.sendTouch(action: 2, x: 400, y: 200)
        XCTAssertEqual(sent.count, count)
    }

    func testStopFromCancelSendDoesNotRestartNegotiation() throws {
        var sent: [CarLifeFrame] = []
        let session = CarLifeSession()
        session.onSend = { sent.append($0) }
        session.start(width: 1280, height: 720, fps: 30)
        try negotiate(session)
        firstVideo(session)
        session.sendTouch(action: 0, x: 400, y: 200)
        session.onSend = { frame in
            sent.append(frame)
            if frame.messageID == 0x68001 { session.stop() }
        }
        session.receive(CarLifeFrame(channel: .command, messageID: 0x1000F))
        XCTAssertEqual(session.state, .idle)
        XCTAssertEqual(sent.last?.messageID, 0x68001)
    }
}
