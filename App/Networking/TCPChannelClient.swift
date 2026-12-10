// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network
import CarLifeCore

/// All transport and protocol callbacks run on the supplied serial queue.
/// The phone listens; this head unit opens an independent TCP socket per channel.
final class TCPChannelClient {
    var onReady: (() -> Void)?
    var onFrame: ((CarLifeFrame) -> Void)?
    /// The second argument allows the session to avoid futile retries for an
    /// initial refusal or a denied local-network operation.
    var onFailure: ((String, Bool, AutomaticConnectionFailure) -> Void)?
    var onLog: ((String) -> Void)?
    var onTraffic: ((Int, Int) -> Void)?
    var onChannelState: ((CarLifeChannel, String) -> Void)?
    /// Cumulative replaced MOVE packets and unsent touch packets for this session.
    /// Updates are coalesced to avoid driving the UI at the touch sampling rate.
    var onTouchQueueStats: ((Int, Int) -> Void)?

    private let queue: DispatchQueue
    private var links: [CarLifeChannel: ChannelLink] = [:]
    private var ready = Set<CarLifeChannel>()
    private var required = Set<CarLifeChannel>()
    private var generation = UUID()
    private var active = false
    private var didBecomeReady = false
    private var timeout: DispatchWorkItem?
    private var timeoutGeneration = UUID()
    private var host = ""
    private var networkMonitor: ConnectionNetworkMonitor?
    private var coalescedTouchMoves = 0
    private var touchStatsUpdate: DispatchWorkItem?
    private var lastTouchStats: (coalesced: Int, pending: Int)?
    private let maximumQueuedBytes = 512 * 1024
    private let maximumPendingTouchPackets = 256

    init(queue: DispatchQueue) { self.queue = queue }

    func connect(host: String, includeDataChannel: Bool) {
        dispatchPrecondition(condition: .onQueue(queue))
        stop()
        active = true
        coalescedTouchMoves = 0
        publishTouchStats()
        self.host = host
        let run = generation
        required = Set(CarLifeChannel.allCases.filter { includeDataChannel || $0 != .data })
        onLog?("先连接 CMD \(host):7240；建立后再连接其余通道")
        armTimeout(run: run)
        open(.command, run: run)
    }

    private func open(_ channel: CarLifeChannel, run: UUID) {
        guard active, generation == run, links[channel] == nil else { return }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 3
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        let connection = NWConnection(host: NWEndpoint.Host(host),
                                      port: NWEndpoint.Port(rawValue: channel.port)!,
                                      using: parameters)
        let link = ChannelLink(channel: channel, connection: connection)
        links[channel] = link
        onChannelState?(channel, "connecting")
        connection.stateUpdateHandler = { [weak self, weak link] state in
            guard let self, let link, self.active, self.generation == run else { return }
            switch state {
            case .ready:
                guard !self.ready.contains(channel) else { return }
                self.ready.insert(channel)
                self.onChannelState?(channel, "connected")
                self.onLog?("TCP \(channel) \(self.host):\(channel.port) 已连接（\(self.ready.count)/\(self.required.count)）")
                self.receive(link, run: run)
                if channel == .command {
                    self.monitorNetwork(connection: link.connection, run: run)
                    self.armTimeout(run: run)
                    for next in self.required.sorted(by: { $0.rawValue < $1.rawValue }) where next != .command {
                        self.open(next, run: run)
                    }
                }
                if self.ready == self.required, !self.didBecomeReady {
                    self.didBecomeReady = true
                    self.timeout?.cancel()
                    self.timeout = nil
                    self.onReady?()
                }
            case .waiting(let error):
                let diagnosis = ConnectionDiagnosis(error: error, established: self.didBecomeReady)
                let message = self.errorMessage(diagnosis, channel: channel, operation: "连接")
                if diagnosis.stopWaiting || self.didBecomeReady {
                    self.onChannelState?(channel, "failed: \(diagnosis.summary)")
                    self.fail(message, mayRetry: diagnosis.mayRetry, automaticFailure: diagnosis.automaticFailure)
                } else if link.lastWaitingMessage != message {
                    link.lastWaitingMessage = message
                    self.onChannelState?(channel, "waiting: \(diagnosis.summary)")
                    self.onLog?("\(message)；在本轮期限内等待网络恢复")
                }
            case .failed(let error):
                let diagnosis = ConnectionDiagnosis(error: error, established: self.didBecomeReady)
                self.onChannelState?(channel, "failed: \(diagnosis.summary)")
                self.fail(self.errorMessage(diagnosis, channel: channel, operation: "连接"), mayRetry: diagnosis.mayRetry, automaticFailure: diagnosis.automaticFailure)
            case .cancelled:
                self.onChannelState?(channel, "closed")
                self.fail("TCP \(channel) \(self.host):\(channel.port) 已关闭")
            default: break
            }
        }
        connection.start(queue: queue)
    }

    private func armTimeout(run: UUID) {
        timeout?.cancel()
        timeoutGeneration = UUID()
        let stage = timeoutGeneration
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, self.generation == run, self.timeoutGeneration == stage,
                  self.active, !self.didBecomeReady else { return }
            let pending = Set(self.links.keys).subtracting(self.ready).sorted { $0.rawValue < $1.rawValue }
            let ports = pending.map { String($0.port) }.joined(separator: ", ")
            let scope = self.ready.contains(.command) ? "其余通道" : "CMD 通道（其余通道尚未尝试）"
            for channel in pending { self.onChannelState?(channel, "failed: 12 秒连接超时") }
            self.fail("TCP \(self.host) 的\(scope)在 12 秒内未建立，等待端口：\(ports)。请核对手机在当前局域网的 IP、本地网络权限与车联无线连接状态；超时不能确定具体原因。")
        }
        timeout = deadline
        queue.asyncAfter(deadline: .now() + 12, execute: deadline)
    }

    func send(_ frame: CarLifeFrame) {
        dispatchPrecondition(condition: .onQueue(queue))
        // Keys and other control packets use the same ordered queue as touch
        // events. They form a barrier that a later MOVE may not replace.
        if frame.channel == .touch {
            sendTouch(frame, isMove: false)
            return
        }
        guard active, ready.contains(frame.channel), let link = links[frame.channel] else { return }
        do {
            let data = try CarLifeFrameCodec.encode(frame)
            guard link.queuedBytes + data.count <= maximumQueuedBytes else {
                onChannelState?(frame.channel, "failed: 发送队列积压")
                fail("发送队列积压：\(frame.channel)", mayRetry: false)
                return
            }
            link.queuedBytes += data.count
            let run = generation
            link.connection.send(content: data, completion: .contentProcessed { [weak self, weak link] error in
                guard let self, let link, self.active, self.generation == run else { return }
                link.queuedBytes -= data.count
                if let error {
                    let diagnosis = ConnectionDiagnosis(error: error, established: self.didBecomeReady)
                    self.onChannelState?(frame.channel, "failed: \(diagnosis.summary)")
                    self.fail(self.errorMessage(diagnosis, channel: frame.channel, operation: "发送"), mayRetry: diagnosis.mayRetry, automaticFailure: diagnosis.automaticFailure)
                }
                else { self.onTraffic?(0, data.count) }
            })
        } catch {
            onChannelState?(frame.channel, "failed: 报文编码失败")
            fail(error.localizedDescription, mayRetry: false)
        }
    }

    /// Only unsent, consecutive MOVE packets may be replaced. A DOWN, UP,
    /// CANCEL, key or any other control packet is always an ordering barrier.
    func sendTouch(_ frame: CarLifeFrame, isMove: Bool) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard frame.channel == .touch else {
            send(frame)
            return
        }
        guard active, ready.contains(.touch), let link = links[.touch] else { return }
        do {
            let data = try CarLifeFrameCodec.encode(frame)
            let replacementBytes = isMove && link.pendingTouch.last?.isMove == true
                ? (link.pendingTouch.last?.data.count ?? 0) : 0
            guard link.queuedBytes - replacementBytes + data.count <= maximumQueuedBytes,
                  replacementBytes > 0 || link.pendingTouch.count < maximumPendingTouchPackets else {
                onChannelState?(.touch, "failed: 触控发送队列积压")
                fail("触控发送队列积压，已断开以避免延迟操作继续执行", mayRetry: false)
                return
            }
            let packet = PendingTouchPacket(data: data, isMove: isMove)
            if replacementBytes > 0 {
                link.pendingTouch[link.pendingTouch.count - 1] = packet
                link.queuedBytes += data.count - replacementBytes
                coalescedTouchMoves += 1
            } else {
                link.pendingTouch.append(packet)
                link.queuedBytes += data.count
            }
            pumpTouch(link, run: generation)
            scheduleTouchStats()
        } catch {
            onChannelState?(.touch, "failed: 触控报文编码失败")
            fail(error.localizedDescription, mayRetry: false)
        }
    }

    private func pumpTouch(_ link: ChannelLink, run: UUID) {
        guard active, generation == run, !link.touchSendInFlight,
              !link.pendingTouch.isEmpty else { return }
        let packet = link.pendingTouch.removeFirst()
        link.touchSendInFlight = true
        link.connection.send(content: packet.data, completion: .contentProcessed { [weak self, weak link] error in
            guard let self, let link, self.active, self.generation == run else { return }
            link.touchSendInFlight = false
            link.queuedBytes -= packet.data.count
            if let error {
                let diagnosis = ConnectionDiagnosis(error: error, established: self.didBecomeReady)
                self.onChannelState?(.touch, "failed: \(diagnosis.summary)")
                self.fail(self.errorMessage(diagnosis, channel: .touch, operation: "发送"), mayRetry: diagnosis.mayRetry, automaticFailure: diagnosis.automaticFailure)
                return
            }
            self.onTraffic?(0, packet.data.count)
            self.pumpTouch(link, run: run)
            self.scheduleTouchStats()
        })
    }

    private func scheduleTouchStats() {
        guard touchStatsUpdate == nil else { return }
        let run = generation
        let update = DispatchWorkItem { [weak self] in
            guard let self, self.active, self.generation == run else { return }
            self.touchStatsUpdate = nil
            self.publishTouchStats()
        }
        touchStatsUpdate = update
        queue.asyncAfter(deadline: .now() + .milliseconds(250), execute: update)
    }

    private func publishTouchStats() {
        let pending = links[.touch]?.pendingTouch.count ?? 0
        if lastTouchStats?.coalesced != coalescedTouchMoves || lastTouchStats?.pending != pending {
            lastTouchStats = (coalescedTouchMoves, pending)
            onTouchQueueStats?(coalescedTouchMoves, pending)
        }
    }

    private func monitorNetwork(connection: NWConnection, run: UUID) {
        let monitor = ConnectionNetworkMonitor(queue: queue)
        networkMonitor = monitor
        monitor.start(connection: connection) { [weak self] reason in
            guard let self, self.active, self.generation == run else { return }
            self.fail("局域网连接已变化：\(reason)。需要重新发现并建立 CarLife 会话。", mayRetry: true)
        }
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(queue))
        active = false
        generation = UUID()
        timeoutGeneration = UUID()
        timeout?.cancel()
        timeout = nil
        networkMonitor?.stop()
        networkMonitor = nil
        touchStatsUpdate?.cancel()
        touchStatsUpdate = nil
        let oldLinks = links
        links.removeAll()
        ready.removeAll()
        required.removeAll()
        didBecomeReady = false
        publishTouchStats()
        for link in oldLinks.values {
            link.connection.stateUpdateHandler = nil
            link.connection.pathUpdateHandler = nil
            link.connection.cancel()
        }
    }

    private func receive(_ link: ChannelLink, run: UUID) {
        link.connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self, weak link] data, _, complete, error in
            guard let self, let link, self.active, self.generation == run else { return }
            if let data, !data.isEmpty {
                self.onTraffic?(data.count, 0)
                do {
                    let frames = try link.parser.append(data)
                    for frame in frames {
                        guard self.active, self.generation == run else { return }
                        self.onFrame?(frame)
                    }
                } catch {
                    self.onChannelState?(link.channel, "failed: 报文解析失败")
                    self.fail("\(link.channel) 拆包失败：\(error.localizedDescription)", mayRetry: false)
                    return
                }
            }
            if let error {
                let diagnosis = ConnectionDiagnosis(error: error, established: self.didBecomeReady)
                self.onChannelState?(link.channel, "failed: \(diagnosis.summary)")
                self.fail(self.errorMessage(diagnosis, channel: link.channel, operation: "接收"), mayRetry: diagnosis.mayRetry, automaticFailure: diagnosis.automaticFailure)
            }
            else if complete {
                self.onChannelState?(link.channel, "closed")
                self.fail("手机关闭了 \(link.channel) 通道")
            }
            else if self.active, self.generation == run { self.receive(link, run: run) }
        }
    }

    private func errorMessage(_ diagnosis: ConnectionDiagnosis, channel: CarLifeChannel, operation: String) -> String {
        "TCP \(channel) \(host):\(channel.port) \(operation)失败：\(diagnosis.summary)。\(diagnosis.hint)"
    }

    private func fail(_ reason: String, mayRetry: Bool = true, automaticFailure: AutomaticConnectionFailure? = nil) {
        guard active else { return }
        stop()
        onFailure?(reason, mayRetry, automaticFailure ?? (mayRetry ? .retryable : .protocolRejected))
    }
}

private final class ChannelLink {
    let channel: CarLifeChannel
    let connection: NWConnection
    var parser: CarLifeFrameParser
    var queuedBytes = 0
    var lastWaitingMessage: String?
    var pendingTouch: [PendingTouchPacket] = []
    var touchSendInFlight = false
    init(channel: CarLifeChannel, connection: NWConnection) {
        self.channel = channel
        self.connection = connection
        self.parser = CarLifeFrameParser(channel: channel)
    }
}

private struct PendingTouchPacket {
    let data: Data
    let isMove: Bool
}

/// Error codes describe the failed operation, not the identity or configuration
/// of the peer. In particular ECONNREFUSED does not prove which device rejected it.
private struct ConnectionDiagnosis {
    let summary: String
    let hint: String
    let stopWaiting: Bool
    let mayRetry: Bool
    let automaticFailure: AutomaticConnectionFailure

    init(error: NWError, established: Bool) {
        switch error {
        case .posix(.EACCES), .posix(.EPERM): automaticFailure = .protocolRejected
        default: automaticFailure = .retryable
        }
        switch error {
        case .posix(.ECONNREFUSED):
            summary = "连接被拒绝（ECONNREFUSED / 61）"
            hint = "该地址端口当前没有接受连接，可能是 IP 不对、手机服务尚未启动或网络主动拒绝。请先核对手机地址和无线连接页面。"
            stopWaiting = true
            mayRetry = established
        case .posix(.EACCES), .posix(.EPERM):
            summary = "网络访问被系统或策略拒绝（\(error.localizedDescription)）"
            hint = "请检查 iPad 设置中 CarLifePad 的本地网络权限及当前网络限制；此错误不能单独确定是哪项策略。"
            stopWaiting = true
            mayRetry = false
        case .posix(.ENETUNREACH), .posix(.EHOSTUNREACH), .posix(.ENETDOWN):
            summary = "当前网络无法到达目标（\(error.localizedDescription)）"
            hint = "请检查两台设备的 Wi-Fi/热点连接和手机的局域网地址。"
            stopWaiting = false
            mayRetry = true
        case .posix(.ETIMEDOUT):
            summary = "网络操作超时（ETIMEDOUT）"
            hint = "请核对地址、网络和手机服务状态；超时不等于已确认端口关闭。"
            stopWaiting = true
            mayRetry = true
        default:
            summary = error.localizedDescription
            hint = "请保留此日志，并核对手机 IP 与车联无线连接状态。"
            stopWaiting = false
            mayRetry = true
        }
    }
}
