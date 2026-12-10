// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network

/// Watches the established CMD connection's route rather than assuming that
/// the system's default Internet path is the local CarLife route. All state is
/// confined to the same serial queue as TCPChannelClient.
final class ConnectionNetworkMonitor {
    private let queue: DispatchQueue
    private var connection: NWConnection?
    private var monitor: NWPathMonitor?
    private var baseline: LinkIdentity?
    private var pendingChange: DispatchWorkItem?
    private var generation = UUID()
    private var changeGeneration = UUID()
    private var onChange: ((String) -> Void)?

    init(queue: DispatchQueue) { self.queue = queue }

    func start(connection: NWConnection, onChange: @escaping (String) -> Void) {
        dispatchPrecondition(condition: .onQueue(queue))
        stop()
        self.connection = connection
        self.onChange = onChange
        let run = generation
        // A connection can report ready just before its path snapshot appears.
        // Establish the baseline only after a usable connection path exists.
        checkPath(run: run)
        connection.pathUpdateHandler = { [weak self] _ in
            self?.checkPath(run: run)
        }
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] _ in
            // Default-path events are only a prompt to re-read CMD's route.
            // Cellular/Internet validation changes do not invalidate LAN use.
            self?.checkPath(run: run)
        }
        monitor.start(queue: queue)
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(queue))
        generation = UUID()
        changeGeneration = UUID()
        pendingChange?.cancel()
        pendingChange = nil
        connection?.pathUpdateHandler = nil
        connection = nil
        monitor?.pathUpdateHandler = nil
        monitor?.cancel()
        monitor = nil
        baseline = nil
        onChange = nil
    }

    private func checkPath(run: UUID) {
        guard generation == run, connection != nil else { return }
        guard changeReason() != nil else {
            changeGeneration = UUID()
            pendingChange?.cancel()
            pendingChange = nil
            return
        }
        guard pendingChange == nil else { return }
        changeGeneration = UUID()
        let change = changeGeneration
        // Let transient path notifications settle before tearing down all
        // channels. TCP errors still take the transport's normal fast path.
        let recheck = DispatchWorkItem { [weak self] in
            guard let self, self.generation == run, self.changeGeneration == change else { return }
            self.pendingChange = nil
            guard let reason = self.changeReason() else { return }
            self.onChange?(reason)
        }
        pendingChange = recheck
        queue.asyncAfter(deadline: .now() + .seconds(1), execute: recheck)
    }

    private func changeReason() -> String? {
        guard let path = connection?.currentPath else { return nil }
        guard path.status == .satisfied else {
            // No baseline means this is still a startup notification. The
            // connection's own state and connect timeout cover that stage.
            return baseline == nil ? nil : "CMD 通道的网络路径暂不可用"
        }
        let addresses = LocalNetworkInfo.addresses()
        let current = LinkIdentity(path: path, addresses: addresses)
        guard let baseline else {
            if current.address != nil { self.baseline = current }
            return nil
        }
        if let oldAddress = baseline.address, let newAddress = current.address,
           oldAddress != newAddress {
            return "本机连接地址从 \(oldAddress) 变为 \(newAddress)"
        }
        if let oldInterface = baseline.interface, let newInterface = current.interface,
           oldInterface != newInterface {
            return "连接接口从 \(oldInterface) 变为 \(newInterface)"
        }
        // Check only the IPv4 address actually used by CMD. Changes to VPN,
        // cellular, or additional unrelated addresses must not break CarLife.
        if let oldInterface = baseline.interface, let oldAddress = baseline.address,
           !addresses.contains(where: { $0.interface == oldInterface && $0.address == oldAddress }) {
            return "\(oldInterface) 已不再持有本次连接的地址 \(oldAddress)"
        }
        return nil
    }
}

private struct LinkIdentity {
    let address: String?
    let interface: String?

    init(path: NWPath, addresses: [LocalIPv4Address]) {
        let localAddress: String?
        if let endpoint = path.localEndpoint, case let .hostPort(host, _) = endpoint {
            localAddress = String(describing: host)
        } else {
            localAddress = nil
        }
        address = localAddress
        // getifaddrs supplies an exact IPv4 address-to-interface association.
        // Leave interface unknown for IPv6/other endpoints instead of guessing
        // from availableInterfaces, which can include unused interfaces.
        interface = addresses.first(where: { $0.address == localAddress })?.interface
    }
}
