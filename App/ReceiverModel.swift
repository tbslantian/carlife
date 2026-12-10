// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit
import CarLifeCore

@MainActor
final class ReceiverModel: ObservableObject {
    @Published var phoneIP: String {
        didSet {
            UserDefaults.standard.set(phoneIP, forKey: "phoneIP")
            publishDebugSnapshot()
        }
    }
    @Published var includeDataChannel = false { didSet { publishDebugSnapshot() } }
    @Published private(set) var automaticallyConnect = true
    @Published private(set) var automaticStatus = "等待连接 Wi-Fi 局域网"
    @Published private(set) var automaticPaused = false
    @Published private(set) var nextAutomaticRetry: TimeInterval?
    @Published var resolution = "自动适配 iPad" { didSet { publishDebugSnapshot() } }
    @Published var phoneBluetoothAudio = true { didSet { publishDebugSnapshot() } }
    @Published var displayMode: VideoDisplayMode = .fit {
        didSet {
            projectionView.displayMode = displayMode
            UserDefaults.standard.set(displayMode.rawValue, forKey: "videoDisplayMode.v2")
            publishDebugSnapshot()
        }
    }
    @Published private(set) var viewportSize: CGSize = .zero
    @Published private(set) var requestedVideoSize = ""
    @Published private(set) var snapshot = ReceiverSnapshot()
    @Published private(set) var logs: [String] = []
    @Published private(set) var candidates: [String] = []
    @Published private(set) var isDiscovering = false
    @Published private(set) var localAddresses: [LocalIPv4Address] = []
    @Published private(set) var debugState = DebugServerState()
    @Published var exportURL: URL?
    @Published var exportError: String?
    @Published var showDiagnostics = false

    let projectionView = RemoteTouchContainerView(frame: .zero)
    private let engine = ReceiverEngine()
    private let diagnostics = DiagnosticLog()
    private let mailbox = LatestFrameMailbox()
    private let debugServer = DebugHTTPServer()
    private let automatic = AutomaticConnectionCoordinator()
    private let automaticNetwork = AutomaticNetworkMonitor()
    private var didSeedLegacyAddress = false
    private var currentNetworkKey: String?
    private var backgrounded = false
    private var nativeInterfaceVisible = false
    private var submittedDisplayFrames = 0
    private var replacedDisplayFrames = 0
    private var displayRecoveries = 0

    var busy: Bool {
        [.connecting, .handshaking, .streaming, .retrying].contains(snapshot.phase)
    }

    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    init() {
        phoneIP = UserDefaults.standard.string(forKey: "phoneIP") ?? ""
        displayMode = UserDefaults.standard.string(forKey: "videoDisplayMode.v2")
            .flatMap(VideoDisplayMode.init(rawValue:)) ?? .fit
        automaticallyConnect = automatic.enabled
        projectionView.streamSize = CGSize(width: 1280, height: 720)
        projectionView.displayMode = displayMode
        projectionView.onViewportChanged = { [weak self] size in
            // Layout may be part of a SwiftUI update. Publish on the next turn
            // and discard superseded geometry rather than mutating its state.
            DispatchQueue.main.async {
                guard let self, self.projectionView.bounds.size == size,
                      size != self.viewportSize else { return }
                self.viewportSize = size
                self.publishDebugSnapshot()
            }
        }
        projectionView.onTouch = { [weak self] in self?.engine.sendTouch($0) }
        projectionView.videoView.onSubmittedFrame = { [weak self] in self?.submittedDisplayFrames += 1 }
        projectionView.videoView.onReplacedFrame = { [weak self] in self?.replacedDisplayFrames += 1 }
        projectionView.videoView.onDisplayFailure = { [weak self] reason in
            guard let self else { return }
            self.displayRecoveries += 1
            self.record(reason)
        }
        mailbox.onFrame = { [weak self] frame in self?.projectionView.display(frame) }
        engine.onFrame = { [weak mailbox] in mailbox?.submit($0) }
        engine.onSnapshot = { [weak self] update in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.busy, !self.snapshot.host.isEmpty, !update.host.isEmpty,
                   self.snapshot.host != update.host { return }
                self.snapshot = update
                if update.requestedWidth > 0, update.requestedHeight > 0 {
                    self.requestedVideoSize = "\(update.requestedWidth)×\(update.requestedHeight)"
                }
                self.updateIdleTimer()
                if update.logicalWidth > 0, update.logicalHeight > 0 {
                    self.projectionView.streamSize = CGSize(width: update.logicalWidth, height: update.logicalHeight)
                }
                self.publishDebugSnapshot()
                self.automatic.observePhase(update.phase, host: update.host, failure: update.failure)
            }
        }
        engine.onLog = { [weak self, diagnostics] text in
            diagnostics.append(text)
            DispatchQueue.main.async {
                guard let self else { return }
                self.appendVisibleLog(text)
            }
        }
        engine.onReset = { [weak self, mailbox] in
            mailbox.clear()
            DispatchQueue.main.async { self?.projectionView.reset() }
        }
        engine.onDiscovered = { [weak self] address in
            DispatchQueue.main.async {
                guard let self, Self.validIPv4(address),
                      !self.localAddresses.contains(where: { $0.address == address }) else { return }
                if !self.candidates.contains(address) { self.candidates.append(address) }
                if self.phoneIP.isEmpty { self.phoneIP = address }
                self.publishDebugSnapshot()
                self.automatic.observeCandidate(address, source: .carLifeBeacon)
            }
        }
        engine.onDiscoveryActiveChanged = { [weak self] active in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isDiscovering = active
                self.publishDebugSnapshot()
                self.automatic.discoveryActiveChanged(active)
            }
        }
        debugServer.onStateChanged = { [weak self] state in
            DispatchQueue.main.async {
                guard let self else { return }
                self.debugState = state
                self.updateIdleTimer()
                self.publishDebugSnapshot()
            }
        }
        automatic.onConnect = { [weak self] host in
            self?.connect(to: host, isManual: false) ?? false
        }
        automatic.onStartDiscovery = { [weak self] in self?.engine.discover(continuous: true) }
        automatic.onStopDiscovery = { [weak self] in self?.engine.stopDiscovery() }
        automatic.onLog = { [weak self] in self?.record($0) }
        automatic.onStatusChanged = { [weak self] status in
            guard let self else { return }
            self.automaticStatus = status
            self.automaticallyConnect = self.automatic.enabled
            self.automaticPaused = self.automatic.isPaused
            self.nextAutomaticRetry = self.automatic.nextDelay
            self.updateIdleTimer()
            self.publishDebugSnapshot()
        }
        automaticNetwork.onChange = { [weak self] network in
            guard let self else { return }
            self.localAddresses = network.addresses
            if self.currentNetworkKey != network.networkKey {
                self.currentNetworkKey = network.networkKey
                self.candidates.removeAll()
            }
            if !self.didSeedLegacyAddress, network.networkKey != nil {
                self.didSeedLegacyAddress = true
                // Previous versions retained a manually supplied phone IP. Use
                // it once as a hint only when it belongs to this Wi-Fi subnet.
                if network.addresses.contains(where: { $0.interface == "en0" && $0.contains(self.phoneIP) }) {
                    self.automatic.observeCandidate(self.phoneIP, source: .manualAddress)
                }
            }
            self.automatic.updateNetwork(key: network.networkKey,
                localHosts: Set(network.addresses.map(\.address)), gatewayHosts: network.gatewayHosts)
            self.publishDebugSnapshot()
        }
        record("CarLifePad \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))；\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
        refreshNetworkInfo()
    }

    func connect() { _ = connect(to: phoneIP, isManual: true) }

    func connect(to host: String) { _ = connect(to: host, isManual: true) }

    @discardableResult
    private func connect(to address: String, isManual: Bool) -> Bool {
        guard !busy, !backgrounded else { return false }
        let host = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.validIPv4(host) else {
            snapshot.phase = .failed
            snapshot.message = "请填写手机的 IPv4 地址，例如热点网络的网关地址；不是 iPad 自己的 IP。"
            return false
        }
        refreshNetworkInfo()
        #if !targetEnvironment(simulator)
        guard !localAddresses.contains(where: { $0.address == host }) else {
            snapshot.phase = .failed
            snapshot.message = "\(host) 是 iPad 自己的地址。连接手机热点时，请核对 Wi-Fi 详情的“路由器”地址。"
            record(snapshot.message)
            return false
        }
        #endif
        if isManual { automatic.manualConnectionRequested(host: host) }
        phoneIP = host
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        submittedDisplayFrames = 0
        replacedDisplayFrames = 0
        displayRecoveries = 0
        let size = selectedVideoResolution
        requestedVideoSize = size.label
        record("请求画面 \(size.label)；显示模式：\(displayMode.title)")
        projectionView.streamSize = CGSize(width: Int(size.width), height: Int(size.height))
        snapshot = ReceiverSnapshot(phase: .connecting, message: "准备连接")
        snapshot.host = host
        updateIdleTimer()
        publishDebugSnapshot()
        engine.connect(ReceiverConfiguration(host: host, width: size.width, height: size.height, fps: 30,
                                             includeDataChannel: includeDataChannel, reconnect: false,
                                             fallbackToStandardVideo: resolution == "自动适配 iPad",
                                             audioRoute: phoneBluetoothAudio ? .phoneBluetooth : .carLifeChannels))
        return true
    }

    var selectedVideoResolution: ProjectionResolution {
        switch resolution {
        case "1920×1080": return ProjectionResolution(width: 1920, height: 1080)
        case "1280×720": return ProjectionResolution(width: 1280, height: 720)
        default:
            let bounds = projectionView.bounds.size
            let size = bounds.width > 0 && bounds.height > 0
                ? bounds : (projectionView.window?.bounds.size ?? UIScreen.main.bounds.size)
            return ProjectionResolution.adaptive(to: size)
        }
    }

    func disconnect() {
        automatic.pauseAfterManualDisconnect()
        // Release a held pointer before stopping the session.
        projectionView.reset()
        engine.disconnect()
        mailbox.clear()
        updateIdleTimer()
    }

    func startForegroundAutomation() {
        guard !backgrounded else { return }
        automaticNetwork.start()
        automatic.setForeground(true)
    }

    func setAutomaticallyConnect(_ enabled: Bool) { automatic.setEnabled(enabled) }

    func retryAutomaticConnection() {
        startForegroundAutomation()
        automatic.retryNow()
    }

    func discover() {
        guard !busy, !isDiscovering else { return }
        candidates.removeAll()
        refreshNetworkInfo()
        isDiscovering = true
        engine.discover()
    }
    func stopDiscovery() {
        automatic.pauseAfterManualDisconnect()
        engine.stopDiscovery()
    }

    func refreshNetworkInfo() {
        localAddresses = LocalNetworkInfo.addresses()
        let addresses = localAddresses.map { "\($0.interface)=\($0.address)" }.joined(separator: ", ")
        record("iPad 本机 IPv4：\(addresses.isEmpty ? "未取得活动地址" : addresses)；以上地址不要填为手机 IP")
    }

    private func record(_ text: String) {
        diagnostics.append(text)
        appendVisibleLog(text)
    }

    private func appendVisibleLog(_ text: String) {
        logs.append(text)
        if logs.count > 250 { logs.removeFirst(logs.count - 250) }
        debugServer.appendLog(text)
        publishDebugSnapshot()
    }

    var debugAddresses: [String] {
        guard let port = debugState.port, debugState.isRunning else { return [] }
        return localAddresses.map { "http://\($0.address):\(port)/" }
    }

    func startDebugServer() {
        guard !backgrounded, !debugState.isRunning, !debugState.isStarting else { return }
        refreshNetworkInfo()
        debugState = DebugServerState(isStarting: true, message: "正在启动调试接口…")
        debugServer.start()
        publishDebugSnapshot()
    }

    func stopDebugServer() { debugServer.stop() }

    func copyDebugAddress(_ address: String) {
        guard let token = debugState.token else { return }
        // Fragment is consumed by the dashboard, never included in the HTTP URL.
        UIPasteboard.general.string = address + "#token=" + token
    }

    func copyDebugToken() { UIPasteboard.general.string = debugState.token }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled =
            (nativeInterfaceVisible || busy || debugState.isRunning || debugState.isStarting ||
             (automaticallyConnect && !automaticPaused)) && !backgrounded
    }

    func setNativeInterfaceVisible(_ visible: Bool) {
        nativeInterfaceVisible = visible
        updateIdleTimer()
    }

    private func publishDebugSnapshot() {
        // No access token, raw media, device identifiers or payloads in this API.
        let automaticTarget: String = automatic.currentHost ?? ""
        let automaticNetworkKey: String = currentNetworkKey ?? ""
        let automaticRetryDelay: TimeInterval = nextAutomaticRetry ?? 0
        debugServer.update(snapshot: [
            "appVersion": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?",
            "build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?",
            "systemVersion": UIDevice.current.systemVersion,
            "phase": snapshot.phase.rawValue, "message": snapshot.message,
            "phoneIP": phoneIP, "requestedResolution": resolution,
            "requestedVideoSize": requestedVideoSize,
            "displayMode": displayMode.rawValue,
            "viewport": ["width": Double(viewportSize.width), "height": Double(viewportSize.height)],
            "videoContentRect": ["x": Double(projectionView.videoView.videoContentRect.minX),
                "y": Double(projectionView.videoView.videoContentRect.minY),
                "width": Double(projectionView.videoView.videoContentRect.width),
                "height": Double(projectionView.videoView.videoContentRect.height)],
            "includeDataChannel": includeDataChannel, "autoReconnect": automaticallyConnect,
            "automaticConnection": ["enabled": automaticallyConnect, "paused": automaticPaused,
                "status": automaticStatus, "target": automaticTarget,
                "network": automaticNetworkKey, "nextRetrySeconds": automaticRetryDelay],
            "receivedBytes": snapshot.receivedBytes, "sentBytes": snapshot.sentBytes,
            "videoPackets": snapshot.videoPackets, "decodedFrames": snapshot.decodedFrames,
            "videoStatistics": [
                "inputFPS": snapshot.video.inputFPS,
                "decodedFPS": snapshot.video.decodedFPS,
                "decodeP50Milliseconds": snapshot.video.decodeP50Milliseconds,
                "decodeP90Milliseconds": snapshot.video.decodeP90Milliseconds,
                "queuedFrames": snapshot.video.queuedFrames,
                "queuedBytes": snapshot.video.queuedBytes,
                "inFlightFrames": snapshot.video.inFlightFrames,
                "maxQueueWaitMilliseconds": snapshot.video.maxQueueWaitMilliseconds,
                "recoveries": snapshot.video.recoveries,
                "droppedFrames": snapshot.video.droppedFrames,
                "decodeErrors": snapshot.video.decodeErrors
            ],
            "displayStatistics": ["submittedFrames": submittedDisplayFrames,
                "replacedFrames": replacedDisplayFrames, "recoveries": displayRecoveries],
            "touchStatistics": ["coalescedMoves": snapshot.coalescedTouchMoves,
                "pendingEvents": snapshot.pendingTouchEvents],
            "droppedDiagnosticEntries": diagnostics.droppedCount,
            "audioStatistics": ["requestedPhoneBluetooth": snapshot.requestsPhoneBluetooth,
                "selectedPhoneBluetooth": phoneBluetoothAudio,
                "mediaPackets": snapshot.mediaAudioPackets, "mediaBytes": snapshot.mediaAudioBytes,
                "ttsPackets": snapshot.ttsAudioPackets, "ttsBytes": snapshot.ttsAudioBytes,
                "iPadPlayback": false, "physicalBluetoothOutput": "not_observed_by_receiver"],
            "width": snapshot.width, "height": snapshot.height,
            "logicalWidth": snapshot.logicalWidth, "logicalHeight": snapshot.logicalHeight,
            "retry": snapshot.retry, "isDiscovering": isDiscovering,
            "channels": snapshot.channels,
            "foreground": !backgrounded, "candidates": candidates,
            "localAddresses": localAddresses.map { ["interface": $0.interface, "address": $0.address] }
        ])
    }
    func home() { engine.sendKey(1) }
    func back() { engine.sendKey(14) }

    func sceneChanged(_ phase: ScenePhase) {
        backgrounded = phase != .active
        if phase != .active {
            automatic.setForeground(false)
            automaticNetwork.stop()
        }
        if phase == .background {
            debugServer.stop()
            projectionView.reset()
            if busy {
                engine.disconnect(reason: "应用已进入后台；返回后按自动连接设置恢复")
            } else {
                // Preserve the last connection error while checking Wi-Fi settings.
                engine.stopDiscovery()
            }
            mailbox.clear()
            UIApplication.shared.isIdleTimerDisabled = false
        } else if phase == .active {
            updateIdleTimer()
            refreshNetworkInfo()
            startForegroundAutomation()
        }
        publishDebugSnapshot()
    }

    func exportLogs() {
        diagnostics.export { [weak self] result in
            switch result {
            case .success(let url): self?.exportURL = url
            case .failure(let error): self?.exportError = error.localizedDescription
            }
        }
    }

    static func validIPv4(_ text: String) -> Bool {
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 4 else { return false }
        let values = pieces.compactMap { piece -> UInt8? in
            guard !piece.isEmpty, piece.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
            return UInt8(piece)
        }
        guard values.count == 4 else { return false }
        // Unicast only; loopback is allowed for the simulator's mock phone.
        return values[0] > 0 && values[0] < 224 && values != [255, 255, 255, 255]
    }
}
