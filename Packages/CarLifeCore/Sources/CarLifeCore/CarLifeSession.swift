// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftProtobuf

public enum CarLifeSessionState: String, Sendable {
    case idle, negotiating, awaitingVideo, streaming, failed
}

public enum CarLifeHandshakeProfile: Sendable {
    /// Peers that initialize video immediately after device information.
    case legacyDirect
    /// The verified Samsung flow: authentication, features, then video.
    case samsung
}

public enum CarLifeAudioRoute: Int32, Sendable {
    case carLifeChannels = 0
    case phoneBluetooth = 1
}

/// The vehicle side of the public, unencrypted CarLife 1.0 protocol.
///
/// The transport must call every method on the same serial queue. Start only after
/// all selected channel sockets are ready. A successful TCP connect is not a
/// completed CarLife session: video is accepted only after the encoder reply.
/// The optional Samsung mode waits for the phone's successful authentication
/// result and its observed feature-readiness marker before initializing video.
/// Challenge-response authentication and content encryption are not implemented.
public final class CarLifeSession: @unchecked Sendable {
    public var onSend: ((CarLifeFrame) -> Void)?
    public var onStatus: ((String) -> Void)?
    public var onVideo: ((Data, UInt32) -> Void)?
    public var onVideoFormat: ((Int32, Int32) -> Void)?
    public var onFailure: ((String) -> Void)?
    public private(set) var state: CarLifeSessionState = .idle
    public private(set) var logicalWidth: Int32 = 1280
    public private(set) var logicalHeight: Int32 = 720

    private enum Phase {
        case stopped, version, deviceInfo, authentication, features, featureConfirmation, encoder, video
    }
    private var phase: Phase = .stopped
    private var active = false
    private var versionMatched = false
    private var requestedWidth: Int32 = 1280
    private var requestedHeight: Int32 = 720
    private var requestedFPS: Int32 = 30
    private var deadline: TimeInterval = 0
    private var lastReceive: TimeInterval = 0
    private var lastHeartbeat: TimeInterval = 0
    private var lastReset: TimeInterval = -.infinity
    private var heldTouch: (x: Int32, y: Int32)?
    private let now: () -> TimeInterval
    private let identifier: String
    private let requireAuthenticationResult: Bool
    private let audioRoute: CarLifeAudioRoute

    public init(identifier: String = UUID().uuidString,
                profile: CarLifeHandshakeProfile = .legacyDirect,
                audioRoute: CarLifeAudioRoute = .carLifeChannels,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.identifier = identifier
        self.requireAuthenticationResult = profile == .samsung
        self.audioRoute = audioRoute
        self.now = now
    }

    public func start(width: Int32, height: Int32, fps: Int32) {
        stop()
        guard (16...8192).contains(width), (16...8192).contains(height),
              (1...60).contains(fps) else {
            fail("显示参数无效：尺寸须在 16～8192 之间，帧率须为 1～60。")
            return
        }
        active = true
        versionMatched = false
        requestedWidth = width
        requestedHeight = height
        requestedFPS = fps
        logicalWidth = width
        logicalHeight = height
        lastReceive = now()
        lastHeartbeat = lastReceive
        lastReset = -.infinity
        phase = .version
        deadline = lastReceive + 15
        update(.negotiating, "正在协商 CarLife 1.0（实验性兼容）…")
        var version = CLProtocolVersion()
        version.majorVersion = 1
        version.minorVersion = 0
        send(.huProtocolVersion, message: version)
    }

    public func receive(_ frame: CarLifeFrame) {
        guard active else { return }
        lastReceive = now()
        if frame.channel == .video {
            guard frame.messageID == CarLifeMessageID.videoData.rawValue,
                  phase == .video, !frame.payload.isEmpty else { return }
            if state != .streaming {
                update(.streaming, "已收到 CarLife 视频数据。")
            }
            guard active else { return }
            onVideo?(frame.payload, frame.timestamp)
            return
        }
        // Auxiliary audio/data sockets are intentionally drained by transport.
        guard frame.channel == .command,
              let id = CarLifeMessageID(rawValue: frame.messageID) else { return }
        do {
            switch id {
            case .mdProtocolVersionMatchStatus:
                guard phase == .version else { return }
                let status = try CLProtocolVersionMatchStatus(serializedBytes: frame.payload)
                guard status.matchStatus == 1 else {
                    fail("手机拒绝 CarLife 1.0 协议（状态 \(status.matchStatus)）。此手机版本需要另行适配。")
                    return
                }
                versionMatched = true
                phase = .deviceInfo
                deadline = now() + 15
                update(.negotiating, "协议版本已接受，等待手机设备信息…")
                sendStatistics()

            case .mdInfo:
                guard phase == .deviceInfo else { return }
                _ = try CLDeviceInfo(serializedBytes: frame.payload)
                if requireAuthenticationResult {
                    phase = .authentication
                    deadline = now() + 15
                    update(.negotiating, "正在等待手机鉴权结果…")
                    sendDeviceInfo()
                } else {
                    sendDeviceInfo()
                    guard active else { return }
                    initializeVideo()
                }

            case .mdVideoEncoderInitDone:
                guard phase == .encoder else { return }
                let video = try CLVideoEncoderInfo(serializedBytes: frame.payload)
                guard (16...8192).contains(video.width), (16...8192).contains(video.height),
                      (1...60).contains(video.frameRate) else {
                    fail("手机返回了无效的视频尺寸或帧率。")
                    return
                }
                logicalWidth = video.width
                logicalHeight = video.height
                phase = .video
                deadline = now() + 15
                update(.awaitingVideo, "视频已协商为 \(video.width)×\(video.height)，等待首帧…")
                guard active else { return }
                onVideoFormat?(video.width, video.height)
                send(.huVideoEncoderStart)

            case .mdVideoEncoderRequest:
                // 0x1000F requests another initialization; it is not an ACK.
                guard versionMatched, phase == .video else { return }
                initializeVideo()

            case .mdFeatureConfigRequest:
                guard versionMatched else { return }
                if requireAuthenticationResult,
                   phase == .deviceInfo || phase == .authentication { return }
                // Some old versions send this request with an empty payload.
                if !frame.payload.isEmpty {
                    _ = try CLFeatureConfigList(serializedBytes: frame.payload)
                }
                if requireAuthenticationResult, phase == .features {
                    phase = .featureConfirmation
                    deadline = now() + 15
                    update(.negotiating, "正在交换功能配置，等待手机准备视频…")
                }
                sendFeatureConfiguration()

            case .mdFeatureConfigDone:
                guard requireAuthenticationResult, phase == .featureConfirmation,
                      frame.payload.isEmpty else { return }
                // On the tested Samsung engine, 0x10022 follows the feature
                // response. Do not let the same notification in another phase
                // start or restart video, or extend the negotiation deadline.
                initializeVideo()

            case .mdRSAKeyRequest, .mdAESKeyRequest, .mdEncryptReady:
                fail("手机要求 CarLife 内容加密；当前仅实现公开的未加密协议，不能完成此版本的连接。")

            case .mdAuthResult:
                guard versionMatched else { return }
                if requireAuthenticationResult, phase == .deviceInfo { return }
                let result = try CLAuthenResult(serializedBytes: frame.payload)
                guard result.result else {
                    fail("手机拒绝 CarLife 设备鉴权（result=false）。请导出诊断日志检查开发渠道与连接流程。")
                    return
                }
                if requireAuthenticationResult, phase == .authentication {
                    phase = .features
                    deadline = now() + 15
                    update(.negotiating, "手机鉴权已通过，等待功能配置请求…")
                } else {
                    onStatus?("手机鉴权已通过，回复确认。")
                }
                send(.huAuthAck)

            case .mdAuthResponse:
                fail("手机要求新版 CarLife 设备鉴权；当前尚未适配该鉴权流程。")

            case .mdConnectException:
                fail("手机报告 CarLife 连接异常（0x10037）。请导出诊断日志检查手机版本。")

            case .mdExit:
                fail("手机已退出 CarLife。")

            default:
                break
            }
        } catch {
            fail("CarLife 控制消息 0x\(String(frame.messageID, radix: 16)) 无法解析：\(error.localizedDescription)")
        }
    }

    public func tick() {
        guard active else { return }
        let time = now()
        if state != .streaming, time >= deadline {
            let detail: String
            switch phase {
            case .version: detail = "协议版本回复"
            case .deviceInfo: detail = "手机设备信息；新版手机可能要求额外鉴权"
            case .authentication: detail = "手机鉴权结果"
            case .features: detail = "手机功能配置请求"
            case .featureConfirmation: detail = "手机功能配置后的就绪通知"
            case .encoder: detail = "视频初始化回复；新版手机可能要求额外鉴权"
            case .video: detail = "首个视频数据包"
            case .stopped: return
            }
            fail("等待\(detail)超时。TCP 已连接不代表车联协议已经兼容。")
            return
        }
        if time - lastReceive >= 15 {
            fail("CarLife 连接 15 秒没有收到任何数据，连接已中断。")
            return
        }
        if versionMatched, time - lastHeartbeat >= 1 {
            lastHeartbeat = time
            onSend?(CarLifeFrame(channel: .video, messageID: CarLifeMessageID.videoHeartbeat.rawValue))
        }
    }

    public func stop() {
        active = false
        phase = .stopped
        versionMatched = false
        heldTouch = nil
        deadline = 0
        state = .idle
    }

    public func sendTouch(action: UInt32, x: Int32, y: Int32) {
        guard active, phase == .video, state == .streaming,
              let action = CarLifeTouchAction(rawValue: action) else { return }
        if action != .down, heldTouch == nil { return }
        if action == .down, heldTouch != nil { releaseHeldTouch() }
        guard active else { return }
        var touch = CLTouchAction()
        touch.action = Int32(action.rawValue)
        touch.x = min(max(x, 0), logicalWidth - 1)
        touch.y = min(max(y, 0), logicalHeight - 1)
        if action == .down || action == .move {
            heldTouch = (touch.x, touch.y)
        } else {
            heldTouch = nil
        }
        send(.touchAction, channel: .touch, message: touch)
    }

    public func sendKey(_ code: UInt32) {
        guard active, phase == .video, state == .streaming, code <= UInt32(Int32.max) else { return }
        var key = CLCarHardKeyCode()
        key.keycode = Int32(code)
        send(.hardKey, channel: .touch, message: key)
    }

    /// The public protocol exposes encoder reset, not a guaranteed IDR request.
    /// Renegotiate after resetting and wait for the peer's next encoder ACK.
    public func requestKeyframe() {
        guard active, phase == .video, now() - lastReset >= 2 else { return }
        lastReset = now()
        releaseHeldTouch()
        send(.huVideoEncoderReset)
        guard active else { return }
        initializeVideo()
    }

    private func initializeVideo() {
        guard active else { return }
        // A peer-side restart must not leave a finger held while regular touch
        // input is disabled for the next encoder negotiation.
        releaseHeldTouch()
        guard active else { return }
        phase = .encoder
        deadline = now() + 15
        update(.negotiating, "正在协商视频尺寸…")
        var info = CLVideoEncoderInfo()
        info.width = requestedWidth
        info.height = requestedHeight
        info.frameRate = requestedFPS
        send(.huVideoEncoderInit, message: info)
    }

    private func sendStatistics() {
        var statistics = CLStatisticsInfo()
        statistics.cuid = identifier
        statistics.versionName = "1.0.0"
        statistics.versionCode = 1
        // Locally assigned development channel in the tested engine's required
        // 2xxxxxxx numeric format. This is not a manufacturer ID or certificate.
        statistics.channel = "29990001"
        statistics.connectCount = 1
        statistics.connectSuccessCount = 0
        statistics.connectTime = 0
        send(.huStatisticsInfo, message: statistics)
    }

    private func sendDeviceInfo() {
        var info = CLDeviceInfo()
        info.os = "iPadOS"
        info.brand = "Apple"
        info.manufacturer = "Apple"
        info.model = "iPadCarLife"
        info.product = "iPadCarLife"
        info.sdk = "1"
        info.carlifeversion = "1.0.0"
        send(.huInfo, message: info)
    }

    private func sendFeatureConfiguration() {
        // Request the phone's audio transport independently of the iPad's own
        // Bluetooth capabilities. Audio received here is drained, not rendered.
        let values: [(String, Int32)] = [
            ("CONTENT_ENCRYPTION", 0), ("AAC_SUPPORT", 0),
            ("MULTI_TOUCH", 0), ("CONNECT_TYPE", 5),
            ("AUDIO_TRANSMISSION_MODE", audioRoute.rawValue)
        ]
        var configuration = CLFeatureConfigList()
        configuration.featureConfig = values.map { key, value in
            var item = CLFeatureConfig()
            item.key = key
            item.value = value
            return item
        }
        configuration.cnt = Int32(configuration.featureConfig.count)
        // The iPad does not expose a Bluetooth audio receiver or a vehicle identity.
        configuration.huBtAudioSupport = false
        send(.huFeatureConfigResponse, message: configuration)
        guard active else { return }
        switch audioRoute {
        case .carLifeChannels:
            onStatus?("已请求 CarLife 通道音频（AUDIO_TRANSMISSION_MODE=0）；iPad 当前仅接收并丢弃音频。")
        case .phoneBluetooth:
            onStatus?("已请求手机蓝牙音频（AUDIO_TRANSMISSION_MODE=1）；实际输出设备由手机系统决定。")
        }
    }

    private func releaseHeldTouch() {
        guard let point = heldTouch else { return }
        heldTouch = nil
        var touch = CLTouchAction()
        touch.action = Int32(CarLifeTouchAction.cancel.rawValue)
        touch.x = point.x
        touch.y = point.y
        send(.touchAction, channel: .touch, message: touch)
    }

    private func send(_ id: CarLifeMessageID, channel: CarLifeChannel = .command) {
        guard active else { return }
        onSend?(CarLifeFrame(channel: channel, messageID: id.rawValue))
    }

    private func send<M: SwiftProtobuf.Message>(_ id: CarLifeMessageID,
                                              channel: CarLifeChannel = .command, message: M) {
        guard active else { return }
        do {
            let frame = try CarLifeFrame(channel: channel, id: id, message: message)
            onSend?(frame)
        } catch {
            fail("无法编码 CarLife 消息：\(error.localizedDescription)")
        }
    }

    private func update(_ value: CarLifeSessionState, _ text: String) {
        state = value
        onStatus?(text)
    }

    private func fail(_ text: String) {
        active = false
        phase = .stopped
        versionMatched = false
        heldTouch = nil
        state = .failed
        onStatus?(text)
        onFailure?(text)
    }
}
