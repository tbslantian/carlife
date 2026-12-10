// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network

/// Passive, optional discovery. It does not start the phone's CarLife service.
/// Receiving broadcast on a physical iPad may need the multicast entitlement.
/// All state, callbacks and deadlines belong to the supplied serial queue.
final class UDPDiscovery {
    var onFound: ((String) -> Void)?
    var onLog: ((String) -> Void)?
    var onActiveChanged: ((Bool) -> Void)?
    private let queue: DispatchQueue
    private var listener: NWListener?
    private var peers: [UUID: NWConnection] = [:]
    private var generation = UUID()
    private var seen = Set<String>()
    private var active = false
    private var deadline: DispatchWorkItem?
    private var received = 0
    private var matched = 0
    private var ignored = 0
    private var errors = 0
    private var droppedPeers = 0
    private var detailLogs = 0

    init(queue: DispatchQueue) { self.queue = queue }

    func start(continuous: Bool = false) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !active else {
            onLog?("UDP 7999 正在发现中，请等待本轮结束")
            return
        }
        active = true
        generation = UUID()
        seen.removeAll()
        received = 0
        matched = 0
        ignored = 0
        errors = 0
        droppedPeers = 0
        detailLogs = 0
        let run = generation
        onActiveChanged?(true)
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters, on: 7999)
            self.listener = listener
            listener.stateUpdateHandler = { [weak self] state in
                guard let self, self.active, self.generation == run else { return }
                switch state {
                case .ready:
                    self.onLog?(continuous
                        ? "UDP 7999 自动发现已启动；在前台持续等待手机车联广播"
                        : "UDP 7999 已开始被动监听（20 秒）；尚未收到手机发现报文")
                case .failed(let error):
                    self.errors += 1
                    self.finish("UDP 监听失败：\(error.localizedDescription)")
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self, self.active, self.generation == run else { connection.cancel(); return }
                guard self.peers.count < 8 else {
                    self.droppedPeers += 1
                    self.detail("UDP 同时接收来源达到上限，已忽略新增来源")
                    connection.cancel()
                    return
                }
                let id = UUID()
                self.peers[id] = connection
                connection.start(queue: self.queue)
                connection.receiveMessage { [weak self, weak connection] data, _, _, error in
                    guard let self, let connection, self.active, self.generation == run,
                          self.peers[id] != nil else { return }
                    defer { connection.cancel(); self.peers[id] = nil }
                    if let error {
                        self.errors += 1
                        self.detail("UDP 接收失败：\(error.localizedDescription)")
                        return
                    }
                    guard let data else { return }
                    self.received += 1
                    guard data.count <= 1024, Self.isCarLifeBeacon(data),
                          case .hostPort(let host, _) = connection.endpoint else {
                        self.ignored += 1
                        self.detail("UDP 收到未识别报文：\(connection.endpoint)，\(data.count) B")
                        return
                    }
                    self.matched += 1
                    let address = String(describing: host)
                    guard self.seen.contains(address) || self.seen.count < 32 else {
                        self.ignored += 1
                        self.detail("UDP 候选地址已达到 32 个上限")
                        return
                    }
                    guard self.seen.insert(address).inserted else { return }
                    self.onLog?("收到 CarLife 发现报文，候选地址：\(address)（仍需验证 TCP 与协议）")
                    self.onFound?(address)
                }
                self.queue.asyncAfter(deadline: .now() + 3) { [weak self, weak connection] in
                    guard let self, self.active, self.generation == run, self.peers[id] != nil else { return }
                    self.errors += 1
                    self.detail("UDP 来源接收超时：\(String(describing: connection?.endpoint))")
                    connection?.cancel()
                    self.peers[id] = nil
                }
            }
            if !continuous {
                let timeout = DispatchWorkItem { [weak self] in
                    guard let self, self.active, self.generation == run else { return }
                    self.finish("20 秒发现窗口已结束")
                }
                deadline = timeout
                queue.asyncAfter(deadline: .now() + 20, execute: timeout)
            }
            listener.start(queue: queue)
        } catch {
            errors += 1
            finish("无法启动 UDP 监听：\(error.localizedDescription)")
        }
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(queue))
        finish("UDP 发现已停止")
    }

    private func finish(_ reason: String) {
        guard active else { return }
        active = false
        generation = UUID()
        deadline?.cancel()
        deadline = nil
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        peers.values.forEach { $0.cancel() }
        peers.removeAll()
        onLog?("\(reason)；收到 \(received) 个报文，识别 \(matched) 个，候选 \(seen.count) 个，未识别/忽略 \(ignored) 个，接收错误 \(errors) 个，超限来源 \(droppedPeers) 个")
        if received == 0 {
            onLog?("未收到 UDP 报文不能证明手机不可连接。请核对手机无线模式与局域网地址；被动发现不会唤醒手机服务。")
        }
        seen.removeAll()
        onActiveChanged?(false)
    }

    private func detail(_ text: String) {
        // Keep diagnostics bounded even on a busy or untrusted LAN.
        if detailLogs < 8 { onLog?(text) }
        else if detailLogs == 8 { onLog?("后续 UDP 细节已省略，计数将在本轮结束时汇总") }
        if detailLogs <= 8 { detailLogs += 1 }
    }

    private static func isCarLifeBeacon(_ data: Data) -> Bool {
        // Known native beacon, plus the one-byte beacon used by CarWithin.
        if data == Data([1]) { return true }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text == "CarlifeHost"
    }
}
