// SPDX-License-Identifier: AGPL-3.0-only
// Wire-layout reference: CarWithin App/CarLifeOutput.swift, CarLifeFraming,
// revision 7b3a5b697442d7e59028ff777a72aff5b3e5e0c3 (OpenXPlay, AGPL-3.0-only).
// This incremental receiver uses a bounded buffer and preserves media timestamps.
import Foundation

public enum CarLifeFrameError: Error, Equatable, LocalizedError {
    case oversizedPayload(Int)
    case nonzeroReserved(UInt16)
    case bufferLimit

    public var errorDescription: String? {
        switch self {
        case .oversizedPayload(let size): return "CarLife 数据长度超出上限：\(size) 字节"
        case .nonzeroReserved(let value): return "CarLife 保留字段非零：\(value)；请核实协议版本"
        case .bufferLimit: return "CarLife 接收缓冲区超出上限"
        }
    }
}

public enum CarLifeFrameCodec {
    public static func encode(_ frame: CarLifeFrame) throws -> Data {
        guard frame.payload.count <= frame.channel.maximumPayload else {
            throw CarLifeFrameError.oversizedPayload(frame.payload.count)
        }
        var data = Data(capacity: frame.channel.headerSize + frame.payload.count)
        if frame.channel.headerSize == 8 {
            append(UInt16(frame.payload.count), to: &data)
            append(UInt16(0), to: &data)
        } else {
            append(UInt32(frame.payload.count), to: &data)
            append(frame.timestamp, to: &data)
        }
        append(frame.messageID, to: &data)
        data.append(frame.payload)
        return data
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
    }
}

/// Single-owner incremental parser. Feed from one channel's serial network queue.
/// NWConnection receive calls do not correspond to protocol message boundaries.
public struct CarLifeFrameParser {
    public let channel: CarLifeChannel
    private var storage = Data()
    private var readOffset = 0
    public var bufferedByteCount: Int { storage.count - readOffset }

    public init(channel: CarLifeChannel) { self.channel = channel }

    public mutating func reset() {
        storage.removeAll(keepingCapacity: false)
        readOffset = 0
    }

    public mutating func append(_ incoming: Data) throws -> [CarLifeFrame] {
        // Transport reads are capped at 64 KiB. Allow one maximum incomplete
        // frame plus the next read, never a peer-controlled unbounded allocation.
        guard bufferedByteCount + incoming.count <= channel.maximumPayload + channel.headerSize + 65_536 else {
            throw CarLifeFrameError.bufferLimit
        }
        compactIfNeeded()
        storage.append(incoming)
        var result: [CarLifeFrame] = []
        while bufferedByteCount >= channel.headerSize {
            let length: Int
            let messageID: UInt32
            let timestamp: UInt32
            if channel.headerSize == 8 {
                length = Int(u16(at: readOffset))
                let reserved = u16(at: readOffset + 2)
                guard reserved == 0 else { throw CarLifeFrameError.nonzeroReserved(reserved) }
                messageID = u32(at: readOffset + 4)
                timestamp = 0
            } else {
                length = Int(u32(at: readOffset))
                timestamp = u32(at: readOffset + 4)
                messageID = u32(at: readOffset + 8)
            }
            guard length <= channel.maximumPayload else { throw CarLifeFrameError.oversizedPayload(length) }
            let total = channel.headerSize + length
            guard bufferedByteCount >= total else { break }
            let start = storage.startIndex + readOffset + channel.headerSize
            let body = storage.subdata(in: start..<(start + length))
            result.append(CarLifeFrame(channel: channel, messageID: messageID,
                                       timestamp: timestamp, payload: body))
            readOffset += total
        }
        compactIfNeeded()
        return result
    }

    private func byte(at offset: Int) -> UInt8 { storage[storage.startIndex + offset] }
    private func u16(at offset: Int) -> UInt16 {
        UInt16(byte(at: offset)) << 8 | UInt16(byte(at: offset + 1))
    }
    private func u32(at offset: Int) -> UInt32 {
        UInt32(byte(at: offset)) << 24 | UInt32(byte(at: offset + 1)) << 16 |
        UInt32(byte(at: offset + 2)) << 8 | UInt32(byte(at: offset + 3))
    }
    private mutating func compactIfNeeded() {
        guard readOffset > 0 else { return }
        if readOffset == storage.count {
            storage.removeAll(keepingCapacity: storage.count < 262_144)
            readOffset = 0
        } else if readOffset >= 65_536 {
            storage = Data(storage.dropFirst(readOffset))
            readOffset = 0
        }
    }
}
