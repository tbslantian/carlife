// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Darwin

struct LocalIPv4Address: Identifiable, Equatable {
    let interface: String
    let address: String
    var id: String { "\(interface)/\(address)" }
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
            result.append(LocalIPv4Address(interface: String(cString: name), address: String(cString: host)))
        }
        return result.sorted { ($0.interface, $0.address) < ($1.interface, $1.address) }
    }
}
