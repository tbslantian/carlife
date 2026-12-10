// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftProtobuf

/// Public CarLife service identifiers, from Baidu's Apache-2.0 vehicle SDK.
/// These are not a capability claim for any particular Samsung phone version.
public enum CarLifeMessageID: UInt32, Sendable {
    case huProtocolVersion = 0x00018001
    case mdProtocolVersionMatchStatus = 0x00010002
    case huInfo = 0x00018003
    case mdInfo = 0x00010004
    case huVideoEncoderInit = 0x00018007
    case mdVideoEncoderInitDone = 0x00010008
    case huVideoEncoderStart = 0x00018009
    case huVideoEncoderPause = 0x0001800A
    case huVideoEncoderReset = 0x0001800B
    case mdVideoEncoderRequest = 0x0001000F
    case huStatisticsInfo = 0x00018027
    // Observed after feature configuration on the tested Samsung legacy engine.
    // This historically also identifies VR audio initialization; it is only
    // used as an initialization barrier by the explicit Samsung session mode.
    case mdFeatureConfigDone = 0x00010022
    case mdConnectException = 0x00010037
    case huAuthRequest = 0x00018048
    case mdAuthResponse = 0x00010049
    case huAuthResult = 0x0001804A
    case mdAuthResult = 0x0001004B
    case huAuthAck = 0x0001804C
    case mdFeatureConfigRequest = 0x00010051
    case huFeatureConfigResponse = 0x00018052
    case mdExit = 0x00010059
    case mdRSAKeyRequest = 0x0001006A
    case mdAESKeyRequest = 0x0001006C
    case mdEncryptReady = 0x0001006E
    case videoData = 0x00020001
    case videoHeartbeat = 0x00020002
    case touchAction = 0x00068001
    case hardKey = 0x00068008
}

public enum CarLifeKeyCode {
    public static let home: UInt32 = 0x01
    public static let back: UInt32 = 0x0E
}

public enum CarLifeTouchAction: UInt32, Sendable {
    case down = 0
    case up = 1
    case move = 2
    case cancel = 3
}

extension CarLifeFrame {
    init<M: SwiftProtobuf.Message>(channel: CarLifeChannel = .command,
                                  id: CarLifeMessageID, message: M) throws {
        self.init(channel: channel, messageID: id.rawValue,
                  payload: try message.serializedData())
    }
}
