// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network

struct AutomaticNetworkSnapshot: Equatable {
    let networkKey: String?
    let addresses: [LocalIPv4Address]
    let gatewayHosts: [String]
}

/// Observes the local Wi-Fi route only. Gateway candidates come from the public
/// NWPath API; this does not enumerate or probe neighboring subnet addresses.
@MainActor
final class AutomaticNetworkMonitor {
    var onChange: ((AutomaticNetworkSnapshot) -> Void)?
    private var monitor: NWPathMonitor?
    private var timer: Timer?
    private var gateways: [String] = []
    private var wifiAvailable = false
    private var lastSnapshot: AutomaticNetworkSnapshot?
    private var generation = UUID()
    private let queue = DispatchQueue(label: "CarLifePad.automaticNetwork")

    func start() {
        guard monitor == nil else { refresh(); return }
        generation = UUID()
        let run = generation
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            let hosts = path.gateways.compactMap { endpoint -> String? in
                guard case let .hostPort(host, _) = endpoint else { return nil }
                return String(describing: host)
            }
            DispatchQueue.main.async {
                guard let self, self.generation == run else { return }
                self.wifiAvailable = available
                self.gateways = available ? hosts : []
                self.refresh()
            }
        }
        monitor.start(queue: queue)
        // DHCP address changes do not always change the default path status.
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        refresh()
    }

    func stop() {
        generation = UUID()
        monitor?.cancel()
        monitor = nil
        timer?.invalidate()
        timer = nil
        gateways = []
        wifiAvailable = false
        lastSnapshot = nil
    }

    func refresh() {
        let addresses = LocalNetworkInfo.addresses()
        let wifi = addresses.first { $0.interface == "en0" }
        let snapshot = AutomaticNetworkSnapshot(networkKey: wifiAvailable ? wifi?.networkKey : nil,
            addresses: addresses, gatewayHosts: gateways)
        guard snapshot != lastSnapshot else { return }
        lastSnapshot = snapshot
        onChange?(snapshot)
    }
}
