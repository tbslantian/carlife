// Wire models generated from carlife.proto by the project's bootstrap generator.
// Compatible with SwiftProtobuf 1.28.2; regenerate with protoc-gen-swift on macOS.
// This file was not produced by an installed protoc-gen-swift executable.
// Schema provenance: Baidu Apollo-DuerOS (Apache-2.0), see carlife.proto.
import Foundation
import SwiftProtobuf

fileprivate struct _CarLifeProtobufAPIVersion: SwiftProtobuf.ProtobufAPIVersionCheck {
    struct _2: SwiftProtobuf.ProtobufAPIVersion_2 {}
    typealias Version = _2
}

public struct CLProtocolVersion: @unchecked Sendable {
    public var majorVersion: Int32 {
        get { _majorVersion ?? 0 }
        set { _majorVersion = newValue }
    }
    public var hasMajorVersion: Bool { _majorVersion != nil }
    public mutating func clearMajorVersion() { _majorVersion = nil }
    fileprivate var _majorVersion: Int32?
    public var minorVersion: Int32 {
        get { _minorVersion ?? 0 }
        set { _minorVersion = newValue }
    }
    public var hasMinorVersion: Bool { _minorVersion != nil }
    public mutating func clearMinorVersion() { _minorVersion = nil }
    fileprivate var _minorVersion: Int32?
    public var unknownFields = SwiftProtobuf.UnknownStorage()
    public init() {}
}

extension CLProtocolVersion: SwiftProtobuf.Message, SwiftProtobuf._MessageImplementationBase, SwiftProtobuf._ProtoNameProviding {
    public static let protoMessageName = "carlife.ProtocolVersion"
    public static let _protobuf_nameMap: SwiftProtobuf._NameMap = [
        1: .same(proto: "majorVersion"),
        2: .same(proto: "minorVersion"),
    ]
    public var isInitialized: Bool {
        if _majorVersion == nil { return false }
        if _minorVersion == nil { return false }
        return true
    }
    public mutating func decodeMessage<D: SwiftProtobuf.Decoder>(decoder: inout D) throws {
        while let fieldNumber = try decoder.nextFieldNumber() {
            switch fieldNumber {
            case 1: try decoder.decodeSingularInt32Field(value: &self._majorVersion)
            case 2: try decoder.decodeSingularInt32Field(value: &self._minorVersion)
            default: break
            }
        }
    }
    public func traverse<V: SwiftProtobuf.Visitor>(visitor: inout V) throws {
        if let value = _majorVersion { try visitor.visitSingularInt32Field(value: value, fieldNumber: 1) }
        if let value = _minorVersion { try visitor.visitSingularInt32Field(value: value, fieldNumber: 2) }
        try unknownFields.traverse(visitor: &visitor)
    }
    public static func ==(lhs: CLProtocolVersion, rhs: CLProtocolVersion) -> Bool {
        if lhs._majorVersion != rhs._majorVersion { return false }
        if lhs._minorVersion != rhs._minorVersion { return false }
        return lhs.unknownFields == rhs.unknownFields
    }
}

public struct CLProtocolVersionMatchStatus: @unchecked Sendable {
    public var matchStatus: Int32 {
        get { _matchStatus ?? 0 }
        set { _matchStatus = newValue }
    }
    public var hasMatchStatus: Bool { _matchStatus != nil }
    public mutating func clearMatchStatus() { _matchStatus = nil }
    fileprivate var _matchStatus: Int32?
    public var carlifeProtocolVersion: Int32 {
        get { _carlifeProtocolVersion ?? 0 }
        set { _carlifeProtocolVersion = newValue }
    }
    public var hasCarlifeProtocolVersion: Bool { _carlifeProtocolVersion != nil }
    public mutating func clearCarlifeProtocolVersion() { _carlifeProtocolVersion = nil }
    fileprivate var _carlifeProtocolVersion: Int32?
    public var unknownFields = SwiftProtobuf.UnknownStorage()
    public init() {}
}

extension CLProtocolVersionMatchStatus: SwiftProtobuf.Message, SwiftProtobuf._MessageImplementationBase, SwiftProtobuf._ProtoNameProviding {
    public static let protoMessageName = "carlife.ProtocolVersionMatchStatus"
    public static let _protobuf_nameMap: SwiftProtobuf._NameMap = [
        1: .same(proto: "matchStatus"),
        2: .same(proto: "carlifeProtocolVersion"),
    ]
    public var isInitialized: Bool {
        if _matchStatus == nil { return false }
        return true
    }
    public mutating func decodeMessage<D: SwiftProtobuf.Decoder>(decoder: inout D) throws {
        while let fieldNumber = try decoder.nextFieldNumber() {
            switch fieldNumber {
            case 1: try decoder.decodeSingularInt32Field(value: &self._matchStatus)
            case 2: try decoder.decodeSingularInt32Field(value: &self._carlifeProtocolVersion)
            default: break
            }
        }
    }
    public func traverse<V: SwiftProtobuf.Visitor>(visitor: inout V) throws {
        if let value = _matchStatus { try visitor.visitSingularInt32Field(value: value, fieldNumber: 1) }
        if let value = _carlifeProtocolVersion { try visitor.visitSingularInt32Field(value: value, fieldNumber: 2) }
        try unknownFields.traverse(visitor: &visitor)
    }
    public static func ==(lhs: CLProtocolVersionMatchStatus, rhs: CLProtocolVersionMatchStatus) -> Bool {
        if lhs._matchStatus != rhs._matchStatus { return false }
        if lhs._carlifeProtocolVersion != rhs._carlifeProtocolVersion { return false }
        return lhs.unknownFields == rhs.unknownFields
    }
}

public struct CLDeviceInfo: @unchecked Sendable {
    public var os: String {
        get { _os ?? String() }
        set { _os = newValue }
    }
    public var hasOs: Bool { _os != nil }
    public mutating func clearOs() { _os = nil }
    fileprivate var _os: String?
    public var board: String {
        get { _board ?? String() }
        set { _board = newValue }
    }
    public var hasBoard: Bool { _board != nil }
    public mutating func clearBoard() { _board = nil }
    fileprivate var _board: String?
    public var bootloader: String {
        get { _bootloader ?? String() }
        set { _bootloader = newValue }
    }
    public var hasBootloader: Bool { _bootloader != nil }
    public mutating func clearBootloader() { _bootloader = nil }
    fileprivate var _bootloader: String?
    public var brand: String {
        get { _brand ?? String() }
        set { _brand = newValue }
    }
    public var hasBrand: Bool { _brand != nil }
    public mutating func clearBrand() { _brand = nil }
    fileprivate var _brand: String?
    public var cpuAbi: String {
        get { _cpuAbi ?? String() }
        set { _cpuAbi = newValue }
    }
    public var hasCpuAbi: Bool { _cpuAbi != nil }
    public mutating func clearCpuAbi() { _cpuAbi = nil }
    fileprivate var _cpuAbi: String?
    public var cpuAbi2: String {
        get { _cpuAbi2 ?? String() }
        set { _cpuAbi2 = newValue }
    }
    public var hasCpuAbi2: Bool { _cpuAbi2 != nil }
    public mutating func clearCpuAbi2() { _cpuAbi2 = nil }
    fileprivate var _cpuAbi2: String?
    public var device: String {
        get { _device ?? String() }
        set { _device = newValue }
    }
    public var hasDevice: Bool { _device != nil }
    public mutating func clearDevice() { _device = nil }
    fileprivate var _device: String?
    public var display: String {
        get { _display ?? String() }
        set { _display = newValue }
    }
    public var hasDisplay: Bool { _display != nil }
    public mutating func clearDisplay() { _display = nil }
    fileprivate var _display: String?
    public var fingerprint: String {
        get { _fingerprint ?? String() }
        set { _fingerprint = newValue }
    }
    public var hasFingerprint: Bool { _fingerprint != nil }
    public mutating func clearFingerprint() { _fingerprint = nil }
    fileprivate var _fingerprint: String?
    public var hardware: String {
        get { _hardware ?? String() }
        set { _hardware = newValue }
    }
    public var hasHardware: Bool { _hardware != nil }
    public mutating func clearHardware() { _hardware = nil }
    fileprivate var _hardware: String?
    public var host: String {
        get { _host ?? String() }
        set { _host = newValue }
    }
    public var hasHost: Bool { _host != nil }
    public mutating func clearHost() { _host = nil }
    fileprivate var _host: String?
    public var cid: String {
        get { _cid ?? String() }
        set { _cid = newValue }
    }
    public var hasCid: Bool { _cid != nil }
    public mutating func clearCid() { _cid = nil }
    fileprivate var _cid: String?
    public var manufacturer: String {
        get { _manufacturer ?? String() }
        set { _manufacturer = newValue }
    }
    public var hasManufacturer: Bool { _manufacturer != nil }
    public mutating func clearManufacturer() { _manufacturer = nil }
    fileprivate var _manufacturer: String?
    public var model: String {
        get { _model ?? String() }
        set { _model = newValue }
    }
    public var hasModel: Bool { _model != nil }
    public mutating func clearModel() { _model = nil }
    fileprivate var _model: String?
    public var product: String {
        get { _product ?? String() }
        set { _product = newValue }
    }
    public var hasProduct: Bool { _product != nil }
    public mutating func clearProduct() { _product = nil }
    fileprivate var _product: String?
    public var serial: String {
        get { _serial ?? String() }
        set { _serial = newValue }
    }
    public var hasSerial: Bool { _serial != nil }
    public mutating func clearSerial() { _serial = nil }
    fileprivate var _serial: String?
    public var codename: String {
        get { _codename ?? String() }
        set { _codename = newValue }
    }
    public var hasCodename: Bool { _codename != nil }
    public mutating func clearCodename() { _codename = nil }
    fileprivate var _codename: String?
    public var incremental: String {
        get { _incremental ?? String() }
        set { _incremental = newValue }
    }
    public var hasIncremental: Bool { _incremental != nil }
    public mutating func clearIncremental() { _incremental = nil }
    fileprivate var _incremental: String?
    public var release: String {
        get { _release ?? String() }
        set { _release = newValue }
    }
    public var hasRelease: Bool { _release != nil }
    public mutating func clearRelease() { _release = nil }
    fileprivate var _release: String?
    public var sdk: String {
        get { _sdk ?? String() }
        set { _sdk = newValue }
    }
    public var hasSdk: Bool { _sdk != nil }
    public mutating func clearSdk() { _sdk = nil }
    fileprivate var _sdk: String?
    public var sdkInt: Int32 {
        get { _sdkInt ?? 0 }
        set { _sdkInt = newValue }
    }
    public var hasSdkInt: Bool { _sdkInt != nil }
    public mutating func clearSdkInt() { _sdkInt = nil }
    fileprivate var _sdkInt: Int32?
    public var token: String {
        get { _token ?? String() }
        set { _token = newValue }
    }
    public var hasToken: Bool { _token != nil }
    public mutating func clearToken() { _token = nil }
    fileprivate var _token: String?
    public var btaddress: String {
        get { _btaddress ?? String() }
        set { _btaddress = newValue }
    }
    public var hasBtaddress: Bool { _btaddress != nil }
    public mutating func clearBtaddress() { _btaddress = nil }
    fileprivate var _btaddress: String?
    public var carlifeversion: String {
        get { _carlifeversion ?? String() }
        set { _carlifeversion = newValue }
    }
    public var hasCarlifeversion: Bool { _carlifeversion != nil }
    public mutating func clearCarlifeversion() { _carlifeversion = nil }
    fileprivate var _carlifeversion: String?
    public var unknownFields = SwiftProtobuf.UnknownStorage()
    public init() {}
}

extension CLDeviceInfo: SwiftProtobuf.Message, SwiftProtobuf._MessageImplementationBase, SwiftProtobuf._ProtoNameProviding {
    public static let protoMessageName = "carlife.DeviceInfo"
    public static let _protobuf_nameMap: SwiftProtobuf._NameMap = [
        1: .same(proto: "os"),
        2: .same(proto: "board"),
        3: .same(proto: "bootloader"),
        4: .same(proto: "brand"),
        5: .standard(proto: "cpu_abi"),
        6: .standard(proto: "cpu_abi2"),
        7: .same(proto: "device"),
        8: .same(proto: "display"),
        9: .same(proto: "fingerprint"),
        10: .same(proto: "hardware"),
        11: .same(proto: "host"),
        12: .same(proto: "cid"),
        13: .same(proto: "manufacturer"),
        14: .same(proto: "model"),
        15: .same(proto: "product"),
        16: .same(proto: "serial"),
        17: .same(proto: "codename"),
        18: .same(proto: "incremental"),
        19: .same(proto: "release"),
        20: .same(proto: "sdk"),
        21: .standard(proto: "sdk_int"),
        22: .same(proto: "token"),
        23: .same(proto: "btaddress"),
        24: .same(proto: "carlifeversion"),
    ]
    public var isInitialized: Bool {
        return true
    }
    public mutating func decodeMessage<D: SwiftProtobuf.Decoder>(decoder: inout D) throws {
        while let fieldNumber = try decoder.nextFieldNumber() {
            switch fieldNumber {
            case 1: try decoder.decodeSingularStringField(value: &self._os)
            case 2: try decoder.decodeSingularStringField(value: &self._board)
            case 3: try decoder.decodeSingularStringField(value: &self._bootloader)
            case 4: try decoder.decodeSingularStringField(value: &self._brand)
            case 5: try decoder.decodeSingularStringField(value: &self._cpuAbi)
            case 6: try decoder.decodeSingularStringField(value: &self._cpuAbi2)
            case 7: try decoder.decodeSingularStringField(value: &self._device)
            case 8: try decoder.decodeSingularStringField(value: &self._display)
            case 9: try decoder.decodeSingularStringField(value: &self._fingerprint)
            case 10: try decoder.decodeSingularStringField(value: &self._hardware)
            case 11: try decoder.decodeSingularStringField(value: &self._host)
            case 12: try decoder.decodeSingularStringField(value: &self._cid)
            case 13: try decoder.decodeSingularStringField(value: &self._manufacturer)
            case 14: try decoder.decodeSingularStringField(value: &self._model)
            case 15: try decoder.decodeSingularStringField(value: &self._product)
            case 16: try decoder.decodeSingularStringField(value: &self._serial)
            case 17: try decoder.decodeSingularStringField(value: &self._codename)
            case 18: try decoder.decodeSingularStringField(value: &self._incremental)
            case 19: try decoder.decodeSingularStringField(value: &self._release)
            case 20: try decoder.decodeSingularStringField(value: &self._sdk)
            case 21: try decoder.decodeSingularInt32Field(value: &self._sdkInt)
            case 22: try decoder.decodeSingularStringField(value: &self._token)
            case 23: try decoder.decodeSingularStringField(value: &self._btaddress)
            case 24: try decoder.decodeSingularStringField(value: &self._carlifeversion)
            default: break
            }
        }
    }
    public func traverse<V: SwiftProtobuf.Visitor>(visitor: inout V) throws {
        if let value = _os { try visitor.visitSingularStringField(value: value, fieldNumber: 1) }
        if let value = _board { try visitor.visitSingularStringField(value: value, fieldNumber: 2) }
        if let value = _bootloader { try visitor.visitSingularStringField(value: value, fieldNumber: 3) }
        if let value = _brand { try visitor.visitSingularStringField(value: value, fieldNumber: 4) }
        if let value = _cpuAbi { try visitor.visitSingularStringField(value: value, fieldNumber: 5) }
        if let value = _cpuAbi2 { try visitor.visitSingularStringField(value: value, fieldNumber: 6) }
        if let value = _device { try visitor.visitSingularStringField(value: value, fieldNumber: 7) }
        if let value = _display { try visitor.visitSingularStringField(value: value, fieldNumber: 8) }
        if let value = _fingerprint { try visitor.visitSingularStringField(value: value, fieldNumber: 9) }
        if let value = _hardware { try visitor.visitSingularStringField(value: value, fieldNumber: 10) }
        if let value = _host { try visitor.visitSingularStringField(value: value, fieldNumber: 11) }
        if let value = _cid { try visitor.visitSingularStringField(value: value, fieldNumber: 12) }
        if let value = _manufacturer { try visitor.visitSingularStringField(value: value, fieldNumber: 13) }
        if let value = _model { try visitor.visitSingularStringField(value: value, fieldNumber: 14) }
        if let value = _product { try visitor.visitSingularStringField(value: value, fieldNumber: 15) }
        if let value = _serial { try visitor.visitSingularStringField(value: value, fieldNumber: 16) }
        if let value = _codename { try visitor.visitSingularStringField(value: value, fieldNumber: 17) }
        if let value = _incremental { try visitor.visitSingularStringField(value: value, fieldNumber: 18) }
        if let value = _release { try visitor.visitSingularStringField(value: value, fieldNumber: 19) }
        if let value = _sdk { try visitor.visitSingularStringField(value: value, fieldNumber: 20) }
        if let value = _sdkInt { try visitor.visitSingularInt32Field(value: value, fieldNumber: 21) }
        if let value = _token { try visitor.visitSingularStringField(value: value, fieldNumber: 22) }
        if let value = _btaddress { try visitor.visitSingularStringField(value: value, fieldNumber: 23) }
        if let value = _carlifeversion { try visitor.visitSingularStringField(value: value, fieldNumber: 24) }
        try unknownFields.traverse(visitor: &visitor)
    }
    public static func ==(lhs: CLDeviceInfo, rhs: CLDeviceInfo) -> Bool {
        if lhs._os != rhs._os { return false }
        if lhs._board != rhs._board { return false }
        if lhs._bootloader != rhs._bootloader { return false }
        if lhs._brand != rhs._brand { return false }
        if lhs._cpuAbi != rhs._cpuAbi { return false }
        if lhs._cpuAbi2 != rhs._cpuAbi2 { return false }
        if lhs._device != rhs._device { return false }
        if lhs._display != rhs._display { return false }
        if lhs._fingerprint != rhs._fingerprint { return false }
        if lhs._hardware != rhs._hardware { return false }
        if lhs._host != rhs._host { return false }
        if lhs._cid != rhs._cid { return false }
        if lhs._manufacturer != rhs._manufacturer { return false }
        if lhs._model != rhs._model { return false }
        if lhs._product != rhs._product { return false }
        if lhs._serial != rhs._serial { return false }
        if lhs._codename != rhs._codename { return false }
        if lhs._incremental != rhs._incremental { return false }
        if lhs._release != rhs._release { return false }
        if lhs._sdk != rhs._sdk { return false }
        if lhs._sdkInt != rhs._sdkInt { return false }
        if lhs._token != rhs._token { return false }
        if lhs._btaddress != rhs._btaddress { return false }
        if lhs._carlifeversion != rhs._carlifeversion { return false }
        return lhs.unknownFields == rhs.unknownFields
    }
}

public struct CLStatisticsInfo: @unchecked Sendable {
    public var cuid: String {
        get { _cuid ?? String() }
        set { _cuid = newValue }
    }
    public var hasCuid: Bool { _cuid != nil }
    public mutating func clearCuid() { _cuid = nil }
    fileprivate var _cuid: String?
    public var versionName: String {
        get { _versionName ?? String() }
        set { _versionName = newValue }
    }
    public var hasVersionName: Bool { _versionName != nil }
    public mutating func clearVersionName() { _versionName = nil }
    fileprivate var _versionName: String?
    public var versionCode: Int32 {
        get { _versionCode ?? 0 }
        set { _versionCode = newValue }
    }
    public var hasVersionCode: Bool { _versionCode != nil }
    public mutating func clearVersionCode() { _versionCode = nil }
    fileprivate var _versionCode: Int32?
    public var channel: String {
        get { _channel ?? String() }
        set { _channel = newValue }
    }
    public var hasChannel: Bool { _channel != nil }
    public mutating func clearChannel() { _channel = nil }
    fileprivate var _channel: String?
    public var connectCount: Int32 {
        get { _connectCount ?? 0 }
        set { _connectCount = newValue }
    }
    public var hasConnectCount: Bool { _connectCount != nil }
    public mutating func clearConnectCount() { _connectCount = nil }
    fileprivate var _connectCount: Int32?
    public var connectSuccessCount: Int32 {
        get { _connectSuccessCount ?? 0 }
        set { _connectSuccessCount = newValue }
    }
    public var hasConnectSuccessCount: Bool { _connectSuccessCount != nil }
    public mutating func clearConnectSuccessCount() { _connectSuccessCount = nil }
    fileprivate var _connectSuccessCount: Int32?
    public var connectTime: Int32 {
        get { _connectTime ?? 0 }
        set { _connectTime = newValue }
    }
    public var hasConnectTime: Bool { _connectTime != nil }
    public mutating func clearConnectTime() { _connectTime = nil }
    fileprivate var _connectTime: Int32?
    public var crashLog: String {
        get { _crashLog ?? String() }
        set { _crashLog = newValue }
    }
    public var hasCrashLog: Bool { _crashLog != nil }
    public mutating func clearCrashLog() { _crashLog = nil }
    fileprivate var _crashLog: String?
    public var unknownFields = SwiftProtobuf.UnknownStorage()
    public init() {}
}

extension CLStatisticsInfo: SwiftProtobuf.Message, SwiftProtobuf._MessageImplementationBase, SwiftProtobuf._ProtoNameProviding {
    public static let protoMessageName = "carlife.StatisticsInfo"
    public static let _protobuf_nameMap: SwiftProtobuf._NameMap = [
        1: .same(proto: "cuid"),
        2: .same(proto: "versionName"),
        3: .same(proto: "versionCode"),
        4: .same(proto: "channel"),
        5: .same(proto: "connectCount"),
        6: .same(proto: "connectSuccessCount"),
        7: .same(proto: "connectTime"),
        8: .same(proto: "crashLog"),
    ]
    public var isInitialized: Bool {
        if _cuid == nil { return false }
        if _versionName == nil { return false }
        if _versionCode == nil { return false }
        if _channel == nil { return false }
        if _connectCount == nil { return false }
        if _connectSuccessCount == nil { return false }
        if _connectTime == nil { return false }
        return true
    }
    public mutating func decodeMessage<D: SwiftProtobuf.Decoder>(decoder: inout D) throws {
        while let fieldNumber = try decoder.nextFieldNumber() {
            switch fieldNumber {
            case 1: try decoder.decodeSingularStringField(value: &self._cuid)
            case 2: try decoder.decodeSingularStringField(value: &self._versionName)
            case 3: try decoder.decodeSingularInt32Field(value: &self._versionCode)
            case 4: try decoder.decodeSingularStringField(value: &self._channel)
            case 5: try decoder.decodeSingularInt32Field(value: &self._connectCount)
            case 6: try decoder.decodeSingularInt32Field(value: &self._connectSuccessCount)
            case 7: try decoder.decodeSingularInt32Field(value: &self._connectTime)
            case 8: try decoder.decodeSingularStringField(value: &self._crashLog)
            default: break
            }
        }
    }
    public func traverse<V: SwiftProtobuf.Visitor>(visitor: inout V) throws {
        if let value = _cuid { try visitor.visitSingularStringField(value: value, fieldNumber: 1) }
        if let value = _versionName { try visitor.visitSingularStringField(value: value, fieldNumber: 2) }
        if let value = _versionCode { try visitor.visitSingularInt32Field(value: value, fieldNumber: 3) }
        if let value = _channel { try visitor.visitSingularStringField(value: value, fieldNumber: 4) }
        if let value = _connectCount { try visitor.visitSingularInt32Field(value: value, fieldNumber: 5) }
        if let value = _connectSuccessCount { try visitor.visitSingularInt32Field(value: value, fieldNumber: 6) }
        if let value = _connectTime { try visitor.visitSingularInt32Field(value: value, fieldNumber: 7) }
        if let value = _crashLog { try visitor.visitSingularStringField(value: value, fieldNumber: 8) }
        try unknownFields.traverse(visitor: &visitor)
    }
    public static func ==(lhs: CLStatisticsInfo, rhs: CLStatisticsInfo) -> Bool {
        if lhs._cuid != rhs._cuid { return false }
        if lhs._versionName != rhs._versionName { return false }
        if lhs._versionCode != rhs._versionCode { return false }
        if lhs._channel != rhs._channel { return false }
        if lhs._connectCount != rhs._connectCount { return false }
        if lhs._connectSuccessCount != rhs._connectSuccessCount { return false }
        if lhs._connectTime != rhs._connectTime { return false }
        if lhs._crashLog != rhs._crashLog { return false }
        return lhs.unknownFields == rhs.unknownFields
    }
}

public struct CLVideoEncoderInfo: @unchecked Sendable {
    public var width: Int32 {
        get { _width ?? 0 }
        set { _width = newValue }
    }
    public var hasWidth: Bool { _width != nil }
    public mutating func clearWidth() { _width = nil }
    fileprivate var _width: Int32?
    public var height: Int32 {
        get { _height ?? 0 }
        set { _height = newValue }
    }
    public var hasHeight: Bool { _height != nil }
    public mutating func clearHeight() { _height = nil }
    fileprivate var _height: Int32?
    public var frameRate: Int32 {
        get { _frameRate ?? 0 }
        set { _frameRate = newValue }
    }
    public var hasFrameRate: Bool { _frameRate != nil }
    public mutating func clearFrameRate() { _frameRate = nil }
    fileprivate var _frameRate: Int32?
    public var unknownFields = SwiftProtobuf.UnknownStorage()
    public init() {}
}

extension CLVideoEncoderInfo: SwiftProtobuf.Message, SwiftProtobuf._MessageImplementationBase, SwiftProtobuf._ProtoNameProviding {
    public static let protoMessageName = "carlife.VideoEncoderInfo"
    public static let _protobuf_nameMap: SwiftProtobuf._NameMap = [
        1: .same(proto: "width"),
        2: .same(proto: "height"),
        3: .same(proto: "frameRate"),
    ]
    public var isInitialized: Bool {
        if _width == nil { return false }
        if _height == nil { return false }
        if _frameRate == nil { return false }
        return true
    }
    public mutating func decodeMessage<D: SwiftProtobuf.Decoder>(decoder: inout D) throws {
        while let fieldNumber = try decoder.nextFieldNumber() {
            switch fieldNumber {
            case 1: try decoder.decodeSingularInt32Field(value: &self._width)
            case 2: try decoder.decodeSingularInt32Field(value: &self._height)
            case 3: try decoder.decodeSingularInt32Field(value: &self._frameRate)
            default: break
            }
        }
    }
    public func traverse<V: SwiftProtobuf.Visitor>(visitor: inout V) throws {
        if let value = _width { try visitor.visitSingularInt32Field(value: value, fieldNumber: 1) }
        if let value = _height { try visitor.visitSingularInt32Field(value: value, fieldNumber: 2) }
        if let value = _frameRate { try visitor.visitSingularInt32Field(value: value, fieldNumber: 3) }
        try unknownFields.traverse(visitor: &visitor)
    }
    public static func ==(lhs: CLVideoEncoderInfo, rhs: CLVideoEncoderInfo) -> Bool {
        if lhs._width != rhs._width { return false }
        if lhs._height != rhs._height { return false }
        if lhs._frameRate != rhs._frameRate { return false }
        return lhs.unknownFields == rhs.unknownFields
    }
}

public struct CLTouchAction: @unchecked Sendable {
    public var action: Int32 {
        get { _action ?? 0 }
        set { _action = newValue }
    }
    public var hasAction: Bool { _action != nil }
    public mutating func clearAction() { _action = nil }
    fileprivate var _action: Int32?
    public var x: Int32 {
        get { _x ?? 0 }
        set { _x = newValue }
    }
    public var hasX: Bool { _x != nil }
    public mutating func clearX() { _x = nil }
    fileprivate var _x: Int32?
    public var y: Int32 {
        get { _y ?? 0 }
        set { _y = newValue }
    }
    public var hasY: Bool { _y != nil }
    public mutating func clearY() { _y = nil }
    fileprivate var _y: Int32?
    public var pointerx: Int32 {
        get { _pointerx ?? 0 }
        set { _pointerx = newValue }
    }
    public var hasPointerx: Bool { _pointerx != nil }
    public mutating func clearPointerx() { _pointerx = nil }
    fileprivate var _pointerx: Int32?
    public var pointery: Int32 {
        get { _pointery ?? 0 }
        set { _pointery = newValue }
    }
    public var hasPointery: Bool { _pointery != nil }
    public mutating func clearPointery() { _pointery = nil }
    fileprivate var _pointery: Int32?
    public var unknownFields = SwiftProtobuf.UnknownStorage()
    public init() {}
}

extension CLTouchAction: SwiftProtobuf.Message, SwiftProtobuf._MessageImplementationBase, SwiftProtobuf._ProtoNameProviding {
    public static let protoMessageName = "carlife.TouchAction"
    public static let _protobuf_nameMap: SwiftProtobuf._NameMap = [
        1: .same(proto: "action"),
        2: .same(proto: "x"),
        3: .same(proto: "y"),
        4: .same(proto: "pointerx"),
        5: .same(proto: "pointery"),
    ]
    public var isInitialized: Bool {
        if _action == nil { return false }
        if _x == nil { return false }
        if _y == nil { return false }
        return true
    }
    public mutating func decodeMessage<D: SwiftProtobuf.Decoder>(decoder: inout D) throws {
        while let fieldNumber = try decoder.nextFieldNumber() {
            switch fieldNumber {
            case 1: try decoder.decodeSingularInt32Field(value: &self._action)
            case 2: try decoder.decodeSingularInt32Field(value: &self._x)
            case 3: try decoder.decodeSingularInt32Field(value: &self._y)
            case 4: try decoder.decodeSingularInt32Field(value: &self._pointerx)
            case 5: try decoder.decodeSingularInt32Field(value: &self._pointery)
            default: break
            }
        }
    }
    public func traverse<V: SwiftProtobuf.Visitor>(visitor: inout V) throws {
        if let value = _action { try visitor.visitSingularInt32Field(value: value, fieldNumber: 1) }
        if let value = _x { try visitor.visitSingularInt32Field(value: value, fieldNumber: 2) }
        if let value = _y { try visitor.visitSingularInt32Field(value: value, fieldNumber: 3) }
        if let value = _pointerx { try visitor.visitSingularInt32Field(value: value, fieldNumber: 4) }
        if let value = _pointery { try visitor.visitSingularInt32Field(value: value, fieldNumber: 5) }
        try unknownFields.traverse(visitor: &visitor)
    }
    public static func ==(lhs: CLTouchAction, rhs: CLTouchAction) -> Bool {
        if lhs._action != rhs._action { return false }
        if lhs._x != rhs._x { return false }
        if lhs._y != rhs._y { return false }
        if lhs._pointerx != rhs._pointerx { return false }
        if lhs._pointery != rhs._pointery { return false }
        return lhs.unknownFields == rhs.unknownFields
    }
}

public struct CLCarHardKeyCode: @unchecked Sendable {
    public var keycode: Int32 {
        get { _keycode ?? 0 }
        set { _keycode = newValue }
    }
    public var hasKeycode: Bool { _keycode != nil }
    public mutating func clearKeycode() { _keycode = nil }
    fileprivate var _keycode: Int32?
    public var unknownFields = SwiftProtobuf.UnknownStorage()
    public init() {}
}

extension CLCarHardKeyCode: SwiftProtobuf.Message, SwiftProtobuf._MessageImplementationBase, SwiftProtobuf._ProtoNameProviding {
    public static let protoMessageName = "carlife.CarHardKeyCode"
    public static let _protobuf_nameMap: SwiftProtobuf._NameMap = [
        1: .same(proto: "keycode"),
    ]
    public var isInitialized: Bool {
        if _keycode == nil { return false }
        return true
    }
    public mutating func decodeMessage<D: SwiftProtobuf.Decoder>(decoder: inout D) throws {
        while let fieldNumber = try decoder.nextFieldNumber() {
            switch fieldNumber {
            case 1: try decoder.decodeSingularInt32Field(value: &self._keycode)
            default: break
            }
        }
    }
    public func traverse<V: SwiftProtobuf.Visitor>(visitor: inout V) throws {
        if let value = _keycode { try visitor.visitSingularInt32Field(value: value, fieldNumber: 1) }
        try unknownFields.traverse(visitor: &visitor)
    }
    public static func ==(lhs: CLCarHardKeyCode, rhs: CLCarHardKeyCode) -> Bool {
        if lhs._keycode != rhs._keycode { return false }
        return lhs.unknownFields == rhs.unknownFields
    }
}

public struct CLFeatureConfig: @unchecked Sendable {
    public var key: String {
        get { _key ?? String() }
        set { _key = newValue }
    }
    public var hasKey: Bool { _key != nil }
    public mutating func clearKey() { _key = nil }
    fileprivate var _key: String?
    public var value: Int32 {
        get { _value ?? 0 }
        set { _value = newValue }
    }
    public var hasValue: Bool { _value != nil }
    public mutating func clearValue() { _value = nil }
    fileprivate var _value: Int32?
    public var unknownFields = SwiftProtobuf.UnknownStorage()
    public init() {}
}

extension CLFeatureConfig: SwiftProtobuf.Message, SwiftProtobuf._MessageImplementationBase, SwiftProtobuf._ProtoNameProviding {
    public static let protoMessageName = "carlife.FeatureConfig"
    public static let _protobuf_nameMap: SwiftProtobuf._NameMap = [
        1: .same(proto: "key"),
        2: .same(proto: "value"),
    ]
    public var isInitialized: Bool {
        if _key == nil { return false }
        if _value == nil { return false }
        return true
    }
    public mutating func decodeMessage<D: SwiftProtobuf.Decoder>(decoder: inout D) throws {
        while let fieldNumber = try decoder.nextFieldNumber() {
            switch fieldNumber {
            case 1: try decoder.decodeSingularStringField(value: &self._key)
            case 2: try decoder.decodeSingularInt32Field(value: &self._value)
            default: break
            }
        }
    }
    public func traverse<V: SwiftProtobuf.Visitor>(visitor: inout V) throws {
        if let value = _key { try visitor.visitSingularStringField(value: value, fieldNumber: 1) }
        if let value = _value { try visitor.visitSingularInt32Field(value: value, fieldNumber: 2) }
        try unknownFields.traverse(visitor: &visitor)
    }
    public static func ==(lhs: CLFeatureConfig, rhs: CLFeatureConfig) -> Bool {
        if lhs._key != rhs._key { return false }
        if lhs._value != rhs._value { return false }
        return lhs.unknownFields == rhs.unknownFields
    }
}

public struct CLAuthenResult: @unchecked Sendable {
    public var result: Bool {
        get { _result ?? false }
        set { _result = newValue }
    }
    public var hasResult: Bool { _result != nil }
    public mutating func clearResult() { _result = nil }
    fileprivate var _result: Bool?
    public var unknownFields = SwiftProtobuf.UnknownStorage()
    public init() {}
}

extension CLAuthenResult: SwiftProtobuf.Message, SwiftProtobuf._MessageImplementationBase, SwiftProtobuf._ProtoNameProviding {
    public static let protoMessageName = "carlife.AuthenResult"
    public static let _protobuf_nameMap: SwiftProtobuf._NameMap = [
        1: .same(proto: "result"),
    ]
    public var isInitialized: Bool { _result != nil }
    public mutating func decodeMessage<D: SwiftProtobuf.Decoder>(decoder: inout D) throws {
        while let fieldNumber = try decoder.nextFieldNumber() {
            switch fieldNumber {
            case 1: try decoder.decodeSingularBoolField(value: &self._result)
            default: break
            }
        }
    }
    public func traverse<V: SwiftProtobuf.Visitor>(visitor: inout V) throws {
        if let value = _result { try visitor.visitSingularBoolField(value: value, fieldNumber: 1) }
        try unknownFields.traverse(visitor: &visitor)
    }
    public static func ==(lhs: CLAuthenResult, rhs: CLAuthenResult) -> Bool {
        if lhs._result != rhs._result { return false }
        return lhs.unknownFields == rhs.unknownFields
    }
}

public struct CLFeatureConfigList: @unchecked Sendable {
    public var cnt: Int32 {
        get { _cnt ?? 0 }
        set { _cnt = newValue }
    }
    public var hasCnt: Bool { _cnt != nil }
    public mutating func clearCnt() { _cnt = nil }
    fileprivate var _cnt: Int32?
    public var featureConfig: [CLFeatureConfig] = []
    public var huBtAudioSupport: Bool {
        get { _huBtAudioSupport ?? false }
        set { _huBtAudioSupport = newValue }
    }
    public var hasHuBtAudioSupport: Bool { _huBtAudioSupport != nil }
    public mutating func clearHuBtAudioSupport() { _huBtAudioSupport = nil }
    fileprivate var _huBtAudioSupport: Bool?
    public var huBtName: String {
        get { _huBtName ?? String() }
        set { _huBtName = newValue }
    }
    public var hasHuBtName: Bool { _huBtName != nil }
    public mutating func clearHuBtName() { _huBtName = nil }
    fileprivate var _huBtName: String?
    public var huBtMAC: String {
        get { _huBtMAC ?? String() }
        set { _huBtMAC = newValue }
    }
    public var hasHuBtMAC: Bool { _huBtMAC != nil }
    public mutating func clearHuBtMAC() { _huBtMAC = nil }
    fileprivate var _huBtMAC: String?
    public var unknownFields = SwiftProtobuf.UnknownStorage()
    public init() {}
}

extension CLFeatureConfigList: SwiftProtobuf.Message, SwiftProtobuf._MessageImplementationBase, SwiftProtobuf._ProtoNameProviding {
    public static let protoMessageName = "carlife.FeatureConfigList"
    public static let _protobuf_nameMap: SwiftProtobuf._NameMap = [
        1: .same(proto: "cnt"),
        2: .same(proto: "featureConfig"),
        3: .same(proto: "huBtAudioSupport"),
        4: .same(proto: "huBtName"),
        5: .same(proto: "huBtMAC"),
    ]
    public var isInitialized: Bool {
        if _cnt == nil { return false }
        if !featureConfig.allSatisfy({ $0.isInitialized }) { return false }
        return true
    }
    public mutating func decodeMessage<D: SwiftProtobuf.Decoder>(decoder: inout D) throws {
        while let fieldNumber = try decoder.nextFieldNumber() {
            switch fieldNumber {
            case 1: try decoder.decodeSingularInt32Field(value: &self._cnt)
            case 2: try decoder.decodeRepeatedMessageField(value: &featureConfig)
            case 3: try decoder.decodeSingularBoolField(value: &self._huBtAudioSupport)
            case 4: try decoder.decodeSingularStringField(value: &self._huBtName)
            case 5: try decoder.decodeSingularStringField(value: &self._huBtMAC)
            default: break
            }
        }
    }
    public func traverse<V: SwiftProtobuf.Visitor>(visitor: inout V) throws {
        if let value = _cnt { try visitor.visitSingularInt32Field(value: value, fieldNumber: 1) }
        if !featureConfig.isEmpty { try visitor.visitRepeatedMessageField(value: featureConfig, fieldNumber: 2) }
        if let value = _huBtAudioSupport { try visitor.visitSingularBoolField(value: value, fieldNumber: 3) }
        if let value = _huBtName { try visitor.visitSingularStringField(value: value, fieldNumber: 4) }
        if let value = _huBtMAC { try visitor.visitSingularStringField(value: value, fieldNumber: 5) }
        try unknownFields.traverse(visitor: &visitor)
    }
    public static func ==(lhs: CLFeatureConfigList, rhs: CLFeatureConfigList) -> Bool {
        if lhs._cnt != rhs._cnt { return false }
        if lhs.featureConfig != rhs.featureConfig { return false }
        if lhs._huBtAudioSupport != rhs._huBtAudioSupport { return false }
        if lhs._huBtName != rhs._huBtName { return false }
        if lhs._huBtMAC != rhs._huBtMAC { return false }
        return lhs.unknownFields == rhs.unknownFields
    }
}
