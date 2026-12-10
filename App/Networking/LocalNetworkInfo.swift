// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Darwin

struct LocalIPv4Address: Identifiable, Equatable {
    let interface: String
    let address: String
    var netmask: String? = nil
    var id: String { "\(interface)/\(address)" }

    var networkKey: String? {
        guard let netmask else { return nil }
        let addressBytes = address.split(separator: ".").compactMap { UInt8($0) }
        let maskBytes = netmask.split(separator: ".").compactMap { UInt8($0) }
        guard addressBytes.count == 4, maskBytes.count == 4 else { return nil }
        let network = zip(addressBytes, maskBytes).map { pair in String(pair.0 & pair.1) }.joined(separator: ".")
        return "\(interface):\(network)/\(netmask)"
    }

    func contains(_ host: String) -> Bool {
        guard let netmask else { return false }
        let mask = netmask.split(separator: ".").compactMap { UInt8($0) }
        let local = address.split(separator: ".").compactMap { UInt8($0) }
        let peer = host.split(separator: ".").compactMap { UInt8($0) }
        guard mask.count == 4, local.count == 4, peer.count == 4 else { return false }
        return (0..<4).allSatisfy { (local[$0] & mask[$0]) == (peer[$0] & mask[$0]) }
    }
}

/// Reads only this device's active IPv4 interfaces. No SSID or location access.
enum LocalNetworkInfo {
    static func addresses() -> [LocalIPv4Address] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return [] }
        defer { freeifaddrs(first) }
        var result: [LocalIPv4Address] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let node = cursor {
            defer { cursor = node.pointee.ifa_next }
            let entry = node.pointee
            guard let address = entry.ifa_addr, let name = entry.ifa_name,
                  address.pointee.sa_family == UInt8(AF_INET),
                  entry.ifa_flags & UInt32(IFF_UP) != 0,
                  entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let code = getnameinfo(address, socklen_t(address.pointee.sa_len),
                                   &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            guard code == 0 else { continue }
            var mask = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let maskText: String?
            if let netmask = entry.ifa_netmask,
               getnameinfo(netmask, socklen_t(netmask.pointee.sa_len), &mask,
                           socklen_t(mask.count), nil, 0, NI_NUMERICHOST) == 0 {
                maskText = String(cString: mask)
            } else { maskText = nil }
            result.append(LocalIPv4Address(interface: String(cString: name), address: String(cString: host), netmask: maskText))
        }
        return result.sorted { ($0.interface, $0.address) < ($1.interface, $1.address) }
    }
}
