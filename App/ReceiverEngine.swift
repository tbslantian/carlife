// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CoreVideo
import CarLifeCore

enum ReceiverPhase: String {
    case idle = "未连接", connecting = "连接通道", handshaking = "协议协商"
    case streaming = "正在投屏", retrying = "等待重连", failed = "连接失败"
}

struct ReceiverSnapshot {
    var phase: ReceiverPhase = .idle
    var message = "在三星车联中进入无线连接，然后填写手机 IP"
    var receivedBytes = 0
    var sentBytes = 0
    var mediaAudioPackets = 0
    var mediaAudioBytes = 0
    var ttsAudioPackets = 0
    var ttsAudioBytes = 0
    var requestsPhoneBluetooth = false
    var videoPackets = 0
    var decodedFrames = 0
    var video = VideoPipelineStatistics()
    var coalescedTouchMoves = 0
    var pendingTouchEvents = 0
    var width = 0
    var height = 0
    var logicalWidth = 0
    var logicalHeight = 0
    var requestedWidth = 0
    var requestedHeight = 0
    var retry = 0
    var channels: [String: String] = [:]
    var host = ""
    var failure: AutomaticConnectionFailure? = nil
}

struct ReceiverConfiguration {
    let host: String
    let width: Int32
    let height: Int32
    let fps: Int32
    let includeDataChannel: Bool
    let reconnect: Bool
    let fallbackToStandardVideo: Bool
    let audioRoute: CarLifeAudioRoute
}

/// One serial queue owns transport, state machine, timers and retry state.
/// UI callbacks may arrive from this queue; the model delivers them to main.
final class ReceiverEngine {
    var onSnapshot: ((ReceiverSnapshot) -> Void)?
    var onLog: ((String) -> Void)?
    var onFrame: ((CVPixelBuffer) -> Void)?
    var onReset: (() -> Void)?
    var onDiscovered: ((String) -> Void)?
    var onDiscoveryActiveChanged: ((Bool) -> Void)?

    private let queue = DispatchQueue(label: "CarLifePad.session", qos: .userInitiated)
    private lazy var transport = TCPChannelClient(queue: queue)
    private lazy var discovery = UDPDiscovery(queue: queue)
    private var session: CarLifeSession?
    private var decoder: H264Decoder?
    private var timer: DispatchSourceTimer?
    private var retryWork: DispatchWorkItem?
    private var snapshot = ReceiverSnapshot()
    private var generation = UUID()
    private var configuration: ReceiverConfiguration?
    private var wantsConnection = false
    private var keyframeRequestedAt = Date.distantPast
    private var firstVideoAt: Date?
    private var lastVideoStatisticsLog = 0.0
    private var videoInitializationStarted = false
    private var triedStandardVideo = false

    func connect(_ configuration: ReceiverConfiguration) {
        queue.async {
            self.wantsConnection = true
            self.configuration = configuration
            self.snapshot.retry = 0
            self.triedStandardVideo = false
            self.open(configuration)
        }
    }

    func disconnect(reason: String = "已断开") {
        queue.async {
            self.wantsConnection = false
            self.cleanup()
            self.snapshot.phase = .idle
            self.snapshot.message = reason
            self.publish()
            self.onReset?()
        }
    }

    func discover(continuous: Bool = false) {
        queue.async {
            self.discovery.onLog = { [weak self] in self?.log($0) }
            self.discovery.onFound = { [weak self] in self?.onDiscovered?($0) }
            self.discovery.onActiveChanged = { [weak self] in self?.onDiscoveryActiveChanged?($0) }
            self.discovery.start(continuous: continuous)
        }
    }

    func stopDiscovery() { queue.async { self.discovery.stop() } }

    func sendTouch(_ event: RemoteTouchEvent) {
        queue.async {
            guard self.snapshot.phase == .streaming else { return }
            let action: UInt32
            switch event.phase {
            case .down: action = 0
            case .up: action = 1
            case .cancel: action = 3
            case .move: action = 2
            }
            self.session?.sendTouch(action: action, x: event.x, y: event.y)
        }
    }

    func sendKey(_ code: UInt32) { queue.async { self.session?.sendKey(code) } }

    private func open(_ config: ReceiverConfiguration) {
        cleanup(stopDiscovery: false)
        let run = generation
        snapshot = ReceiverSnapshot(phase: .connecting, message: "先检查手机的 CMD 7240 通道", retry: snapshot.retry)
        snapshot.host = config.host
        snapshot.requestedWidth = Int(config.width)
        snapshot.requestedHeight = Int(config.height)
        snapshot.requestsPhoneBluetooth = config.audioRoute == .phoneBluetooth
        videoInitializationStarted = false
        snapshot.channels = Dictionary(uniqueKeysWithValues: CarLifeChannel.allCases
            .filter { config.includeDataChannel || $0 != .data }
            .map { (String($0.port), "pending") })
        onReset?()
        publish()
        log("开始连接 \(config.host)；请求 \(config.width)×\(config.height) @ \(config.fps) FPS；DATA 通道：\(config.includeDataChannel)")
        let decoder = H264Decoder()
        self.decoder = decoder
        decoder.onStatistics = { [weak self] statistics in
            guard let self else { return }
            self.queue.async {
                guard self.generation == run else { return }
                self.snapshot.video = statistics
            }
        }
        decoder.onFrame = { [weak self] pixelBuffer in
            guard let self else { return }
            self.queue.async {
                guard self.generation == run, self.wantsConnection,
                      self.session?.state == .streaming else { return }
                self.snapshot.decodedFrames += 1
                if self.snapshot.phase != .streaming {
                    self.snapshot.phase = .streaming
                    self.snapshot.message = "已解码手机画面"
                    self.publish()
                }
                self.onFrame?(pixelBuffer)
            }
        }
        decoder.onFormat = { [weak self] width, height in
            guard let self else { return }
            self.queue.async {
                guard self.generation == run else { return }
                self.snapshot.width = width
                self.snapshot.height = height
                self.log("实际视频尺寸：\(width)×\(height)")
                self.publish()
            }
        }
        decoder.onNeedsKeyframe = { [weak self] reason in
            guard let self else { return }
            self.queue.async {
                guard self.generation == run else { return }
                self.log("视频恢复：\(reason)")
                if Date().timeIntervalSince(self.keyframeRequestedAt) > 3 {
                    self.keyframeRequestedAt = Date()
                    self.session?.requestKeyframe()
                }
            }
        }

        let session = CarLifeSession(profile: .samsung, audioRoute: config.audioRoute)
        self.session = session
        session.onSend = { [weak self] frame in
            guard let self, self.generation == run else { return }
            if frame.channel == .command {
                if frame.messageID == CarLifeMessageID.huVideoEncoderInit.rawValue {
                    self.videoInitializationStarted = true
                }
                self.log("→ CMD 0x\(String(frame.messageID, radix: 16))，\(frame.payload.count) B")
            }
            if frame.channel == .touch {
                let isMove = frame.messageID == CarLifeMessageID.touchAction.rawValue &&
                    (try? CLTouchAction(serializedBytes: frame.payload).action) == Int32(CarLifeTouchAction.move.rawValue)
                self.transport.sendTouch(frame, isMove: isMove)
            } else {
                self.transport.send(frame)
            }
        }
        session.onStatus = { [weak self, weak session] status in
            guard let self, self.generation == run else { return }
            self.log(status)
            if session?.state == .negotiating || session?.state == .awaitingVideo {
                if self.snapshot.phase == .streaming {
                    self.decoder?.reset()
                    self.onReset?()
                }
                self.snapshot.phase = .handshaking
            }
            if self.snapshot.phase != .streaming { self.snapshot.message = status }
            self.publish()
        }
        session.onVideoFormat = { [weak self] width, height in
            guard let self, self.generation == run else { return }
            self.snapshot.logicalWidth = Int(width)
            self.snapshot.logicalHeight = Int(height)
            self.publish()
        }
        session.onFailure = { [weak self] reason in
            let transient = reason.contains("超时") || reason == "手机已退出 CarLife。"
            self?.failed(reason, mayRetry: false, automaticFailure: transient ? .retryable : .protocolRejected)
        }
        session.onVideo = { [weak self, weak decoder] data, timestamp in
            guard let self, self.generation == run else { return }
            if self.firstVideoAt == nil { self.firstVideoAt = Date() }
            self.snapshot.videoPackets += 1
            decoder?.decode(data, timestampMilliseconds: timestamp)
        }
        transport.onLog = { [weak self] in self?.log($0) }
        transport.onChannelState = { [weak self] channel, state in
            guard let self, self.generation == run else { return }
            self.snapshot.channels[String(channel.port)] = state
            self.publish()
        }
        transport.onTraffic = { [weak self] received, sent in
            self?.snapshot.receivedBytes += received
            self?.snapshot.sentBytes += sent
        }
        transport.onTouchQueueStats = { [weak self] coalesced, pending in
            guard let self, self.generation == run else { return }
            self.snapshot.coalescedTouchMoves = coalesced
            self.snapshot.pendingTouchEvents = pending
        }
        transport.onFrame = { [weak self] frame in
            guard let self, self.generation == run else { return }
            if frame.channel == .command {
                self.log("← CMD 0x\(String(frame.messageID, radix: 16))，\(frame.payload.count) B")
            } else if frame.channel == .media {
                self.snapshot.mediaAudioPackets += 1
                self.snapshot.mediaAudioBytes += frame.payload.count
            } else if frame.channel == .tts {
                self.snapshot.ttsAudioPackets += 1
                self.snapshot.ttsAudioBytes += frame.payload.count
            }
            self.session?.receive(frame)
        }
        transport.onFailure = { [weak self] reason, mayRetry, automaticFailure in
            self?.failed(reason, mayRetry: mayRetry, automaticFailure: automaticFailure)
        }
        transport.onReady = { [weak self] in
            guard let self, self.generation == run else { return }
            self.snapshot.phase = .handshaking
            self.snapshot.message = "通道已连接，开始协议协商"
            self.publish()
            self.session?.start(width: config.width, height: config.height, fps: config.fps)
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self, self.generation == run else { return }
            self.session?.tick()
            guard self.generation == run else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if self.snapshot.videoPackets > 0, now - self.lastVideoStatisticsLog >= 5 {
                self.lastVideoStatisticsLog = now
                let video = self.snapshot.video
                self.log(String(format: "视频统计：接收 %.1f fps，解码 %.1f fps，解码 P50/P90 %.1f/%.1f ms；队列 %d 帧/%d B，在途 %d 帧，最长排队 %.1f ms；恢复 %d，丢弃 %d，错误 %d；触控合并 %d。",
                    video.inputFPS, video.decodedFPS, video.decodeP50Milliseconds,
                    video.decodeP90Milliseconds, video.queuedFrames, video.queuedBytes,
                    video.inFlightFrames, video.maxQueueWaitMilliseconds, video.recoveries,
                    video.droppedFrames, video.decodeErrors, self.snapshot.coalescedTouchMoves))
            }
            if self.snapshot.decodedFrames == 0, let firstVideoAt = self.firstVideoAt,
               Date().timeIntervalSince(firstVideoAt) > 20 {
                self.failed("已收到视频数据但 20 秒仍未解码首帧。请导出日志检查 H.264 参数与封装。", mayRetry: false)
                return
            }
            self.publish()
        }
        self.timer = timer
        timer.resume()
        transport.connect(host: config.host, includeDataChannel: config.includeDataChannel)
    }

    private func failed(_ reason: String, mayRetry: Bool, automaticFailure: AutomaticConnectionFailure = .protocolRejected) {
        log(reason)
        // A custom viewport size is not supported by every phone encoder.
        // Retry once with the already validated size only after video setup
        // actually began. Authentication and network failures keep their normal
        // failure path and must never be disguised as a resolution fallback.
        let videoSetupFailure = reason.hasPrefix("等待视频初始化回复") ||
            reason.hasPrefix("等待首个视频数据包超时") || reason == "手机返回了无效的视频尺寸或帧率。"
        if !mayRetry, videoSetupFailure, videoInitializationStarted, snapshot.videoPackets == 0,
           !triedStandardVideo, let config = configuration,
           config.fallbackToStandardVideo,
           config.width != 1280 || config.height != 720 {
            triedStandardVideo = true
            let fallback = ReceiverConfiguration(host: config.host, width: 1280, height: 720,
                fps: config.fps, includeDataChannel: config.includeDataChannel,
                reconnect: config.reconnect, fallbackToStandardVideo: false, audioRoute: config.audioRoute)
            configuration = fallback
            cleanup(stopDiscovery: false)
            onReset?()
            snapshot.phase = .retrying
            snapshot.message = "适配尺寸未取得视频，将以 1280×720 重试并保持显示比例"
            log(snapshot.message)
            publish()
            let run = generation
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.generation == run, self.wantsConnection else { return }
                self.open(fallback)
            }
            retryWork = work
            queue.asyncAfter(deadline: .now() + 1, execute: work)
            return
        }
        cleanup(stopDiscovery: false)
        onReset?()
        if mayRetry, wantsConnection, let config = configuration, config.reconnect, snapshot.retry < 3 {
            snapshot.retry += 1
            let seconds = 1 << snapshot.retry
            snapshot.phase = .retrying
            snapshot.message = "\(reason)；\(seconds) 秒后重试（\(snapshot.retry)/3）"
            let run = generation
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.generation == run, self.wantsConnection else { return }
                self.open(config)
            }
            retryWork = work
            queue.asyncAfter(deadline: .now() + .seconds(seconds), execute: work)
        } else {
            wantsConnection = false
            snapshot.phase = .failed
            snapshot.message = reason
            snapshot.failure = automaticFailure
        }
        publish()
    }

    private func cleanup(stopDiscovery: Bool = true) {
        generation = UUID()
        for (port, state) in snapshot.channels where !state.hasPrefix("failed") {
            snapshot.channels[port] = state == "connected" ? "closed" : "cancelled"
        }
        retryWork?.cancel()
        retryWork = nil
        timer?.setEventHandler {}
        timer?.cancel()
        timer = nil
        if stopDiscovery { discovery.stop() }
        transport.stop()
        session?.stop()
        session = nil
        decoder?.invalidate()
        decoder = nil
        keyframeRequestedAt = .distantPast
        firstVideoAt = nil
        lastVideoStatisticsLog = ProcessInfo.processInfo.systemUptime
    }

    private func publish() { onSnapshot?(snapshot) }
    private func log(_ text: String) { onLog?(text) }
}
