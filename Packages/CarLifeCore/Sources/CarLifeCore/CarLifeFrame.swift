// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

public enum CarLifeChannel: Int, CaseIterable, Sendable {
    case command = 1, video = 2, media = 3, tts = 4, voice = 5, touch = 6, data = 7

    public var port: UInt16 {
        switch self {
        case .command: return 7240
        case .video: return 8240
        case .media: return 9240
        case .tts: return 9241
        case .voice: return 9242
        case .touch: return 9340
        case .data: return 9440
        }
    }

    public var headerSize: Int { self == .command || self == .touch ? 8 : 12 }

    public var maximumPayload: Int {
        switch self {
        case .command, .touch: return Int(UInt16.max)
        case .video: return 8 * 1024 * 1024
        case .media, .tts, .voice, .data: return 1024 * 1024
        }
    }
}

public struct CarLifeFrame: Equatable, Sendable {
    public let channel: CarLifeChannel
    public let messageID: UInt32
    public let timestamp: UInt32
    public let payload: Data

    public init(channel: CarLifeChannel, messageID: UInt32,
                timestamp: UInt32 = 0, payload: Data = Data()) {
        self.channel = channel
        self.messageID = messageID
        self.timestamp = timestamp
        self.payload = payload
    }
}
