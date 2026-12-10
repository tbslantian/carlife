// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A transport failure may be retried. An explicit protocol/authorization
/// rejection must wait for a user-initiated retry of that peer.
enum AutomaticConnectionFailure: String {
    case retryable
    case protocolRejected
}

enum AutomaticConnectionCandidateSource: String {
    case manualAddress
    case carLifeBeacon
    case wifiGateway
}

struct AutomaticConnectionCandidate: Equatable {
    let host: String
    let source: AutomaticConnectionCandidateSource
}

/// Schedules normal CarLife connection attempts; it never probes a subnet.
/// A discovery candidate is only an address hint, not an authenticated peer.
/// Feed .carLifeBeacon only after checking the known beacon format and taking
/// the address from the UDP peer endpoint, never from an advertised payload.
@MainActor
final class AutomaticConnectionCoordinator {
    /// Return true only after the model accepted a normal connection attempt.
    var onConnect: ((String) -> Bool)?
    var onStartDiscovery: (() -> Void)?
    var onStopDiscovery: (() -> Void)?
    var onStatusChanged: ((String) -> Void)?
    var onLog: ((String) -> Void)?

    private(set) var enabled: Bool
    private(set) var isPaused = false
    private(set) var statusText = "等待局域网"
    private(set) var currentHost: String?
    private(set) var nextDelay: TimeInterval?

    private struct SuccessfulPeer: Codable {
        let host: String
        let networkKey: String
        let lastUsed: Date
    }

    private struct ScopedCandidate {
        let candidate: AutomaticConnectionCandidate
        var networkKey: String?
        let sequence: Int
    }

    private struct Presentation: Equatable {
        let enabled: Bool
        let paused: Bool
        let status: String
        let host: String?
        let delay: TimeInterval?
    }

    private let defaults: UserDefaults
    private enum Keys {
        static let enabled = "automaticConnection.enabled.v1"
        static let peers = "automaticConnection.successfulPeers.v1"
    }
    private let retryDelays: [TimeInterval] = [2, 4, 8, 15]
    private var successfulPeers: [SuccessfulPeer] = []
    private var candidates: [ScopedCandidate] = []
    private var nextSequence = 0
    private var networkKey: String?
    private var localHosts = Set<String>()
    private var foreground = false
    private var phase: ReceiverPhase = .idle
    private var lastFailure: AutomaticConnectionFailure?
    private var attemptNetworkKey: String?
    private var attemptedHosts = Set<String>()
    private var blockedPeers = Set<String>()
    private var retryStep = 0
    private var nextAttemptAt = Date.distantPast
    private var discoveryActive = false
    private var discoveryStep = 0
    private var nextDiscoveryAt = Date.distantPast
    private var wakeup: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var publishedPresentation: Presentation?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        if let data = defaults.data(forKey: Keys.peers),
           let peers = try? JSONDecoder().decode([SuccessfulPeer].self, from: data) {
            successfulPeers = Array(peers.sorted { $0.lastUsed > $1.lastUsed }.prefix(8))
        }
    }

    deinit { wakeup?.cancel() }

    func setEnabled(_ value: Bool) {
        enabled = value
        defaults.set(value, forKey: Keys.enabled)
        if value {
            isPaused = false
            restartSchedule()
        }
        drive()
    }

    func setForeground(_ value: Bool) {
        guard foreground != value else { return }
        foreground = value
        if value { restartSchedule() }
        drive()
    }

    /// The model supplies a local network scope, e.g. Wi-Fi interface + prefix.
    /// Gateway hints must come from the current Wi-Fi path. A router may not
    /// run CarLife, so gateway attempts still perform the ordinary handshake.
    func updateNetwork(key: String?, localHosts: Set<String>, gatewayHosts: [String] = []) {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        let newKey = trimmed.flatMap { $0.isEmpty ? nil : $0 }
        let previousKey = networkKey
        let changed = previousKey != newKey
        self.localHosts = localHosts
        networkKey = newKey
        if changed {
            // Initial legacy-IP migration may arrive before interface lookup.
            // Other address hints are only useful on the network that supplied them.
            if previousKey == nil, newKey != nil {
                candidates = candidates.filter { $0.candidate.source == .manualAddress }
                for index in candidates.indices { candidates[index].networkKey = newKey }
            } else {
                candidates.removeAll()
            }
            stopDiscovery()
            restartSchedule()
        }
        candidates.removeAll { $0.candidate.source == .wifiGateway }
        for host in gatewayHosts {
            addCandidate(host, source: .wifiGateway)
        }
        candidates.removeAll { !isUsableHost($0.candidate.host) }
        drive()
    }

    /// Replaces external hints, while retaining separately recorded successful peers.
    func setCandidates(_ values: [AutomaticConnectionCandidate]) {
        candidates.removeAll()
        for value in values { addCandidate(value.host, source: value.source) }
        drive()
    }

    func observeCandidate(_ host: String, source: AutomaticConnectionCandidateSource = .carLifeBeacon) {
        let added = addCandidate(host, source: source)
        if added, source == .carLifeBeacon {
            // A newly observed announcement can shorten a transport retry wait.
            // It never clears a protocol rejection for this peer.
            nextAttemptAt = .distantPast
            discoveryStep = 0
        }
        drive()
    }

    /// Call immediately before the model performs a validated manual connect.
    /// This method does not invoke onConnect, avoiding duplicate connections.
    func manualConnectionRequested(host: String) {
        guard let host = normalizedHost(host), isUsableHost(host) else { return }
        isPaused = false
        blockedPeers.remove(peerKey(host, network: networkKey))
        addCandidate(host, source: .manualAddress)
        currentHost = host
        attemptNetworkKey = networkKey
        attemptedHosts = [host]
        retryStep = 0
        phase = .connecting
        lastFailure = nil
        cancelWakeup()
        if shouldRun, networkKey != nil, !discoveryActive, let start = onStartDiscovery {
            discoveryActive = true
            start()
        }
        publish("正在连接 \(host)")
    }

    func pauseAfterManualDisconnect() {
        isPaused = true
        cancelWakeup()
        stopDiscovery()
        publish("自动连接已暂停；重新连接或开启自动连接后恢复")
    }

    /// This explicit user action releases all protocol rejections in this run.
    func retryNow() {
        enabled = true
        defaults.set(true, forKey: Keys.enabled)
        isPaused = false
        blockedPeers.removeAll()
        restartSchedule()
        drive()
    }

    func observePhase(_ newPhase: ReceiverPhase, host: String?, failure: AutomaticConnectionFailure? = nil) {
        let host = host.flatMap(normalizedHost)
        // A late snapshot from a retired transport must not unlock its successor.
        if let host, let currentHost, host != currentHost, busy { return }
        let wasPhase = phase
        let wasHost = currentHost
        let wasFailure = lastFailure
        phase = newPhase
        lastFailure = failure
        if let host { currentHost = host }
        let changed = wasPhase != newPhase || wasHost != currentHost || wasFailure != failure
        guard changed else { return }

        if newPhase == .streaming {
            if let currentHost { rememberSuccess(currentHost) }
            retryStep = 0
            attemptedHosts.removeAll()
        } else if newPhase == .failed, let currentHost {
            if attemptNetworkKey == networkKey { attemptedHosts.insert(currentHost) }
            if failure == .protocolRejected {
                blockedPeers.insert(peerKey(currentHost, network: attemptNetworkKey))
                onLog?("自动连接：\(currentHost) 协议协商被拒绝，已暂停该地址的自动重试")
            }
        }
        drive()
    }

    func discoveryActiveChanged(_ active: Bool) {
        let wasActive = discoveryActive
        discoveryActive = active
        if !active, wasActive {
            let delay = retryDelays[min(discoveryStep, retryDelays.count - 1)]
            discoveryStep = min(discoveryStep + 1, retryDelays.count - 1)
            nextDiscoveryAt = Date().addingTimeInterval(delay)
        }
        drive()
    }

    private var busy: Bool {
        [.connecting, .handshaking, .streaming, .retrying].contains(phase)
    }

    private var shouldRun: Bool { enabled && foreground && !isPaused }

    private func restartSchedule() {
        cancelWakeup()
        attemptedHosts.removeAll()
        retryStep = 0
        discoveryStep = 0
        nextAttemptAt = .distantPast
        nextDiscoveryAt = .distantPast
    }

    private func drive() {
        cancelWakeup()
        guard shouldRun else {
            stopDiscovery()
            if !enabled { publish("自动连接已关闭") }
            else if isPaused { publish("自动连接已暂停；重新连接或开启自动连接后恢复") }
            else { publish("后台已暂停自动连接") }
            return
        }
        guard networkKey != nil, !localHosts.isEmpty else {
            stopDiscovery()
            publish("等待连接 Wi-Fi 局域网")
            return
        }
        guard !busy else {
            if phase == .streaming {
                stopDiscovery()
                publish("已自动记住 \(currentHost ?? "手机")")
            } else {
                // Keep receiving phone announcements while an old address or
                // gateway is being tried. Those attempts can take seconds.
                if !discoveryActive, nextDiscoveryAt <= Date(), let start = onStartDiscovery {
                    discoveryActive = true
                    start()
                } else if !discoveryActive, nextDiscoveryAt > Date() {
                    scheduleWakeup(after: max(0.1, nextDiscoveryAt.timeIntervalSinceNow))
                }
                publish("正在连接 \(currentHost ?? "手机")")
            }
            return
        }

        let available = orderedHosts()
        let now = Date()
        if !available.isEmpty, nextAttemptAt <= now {
            if let host = available.first(where: { !attemptedHosts.contains($0) }) {
                beginConnection(host)
                return
            }
            let delay = retryDelays[min(retryStep, retryDelays.count - 1)]
            retryStep = min(retryStep + 1, retryDelays.count - 1)
            attemptedHosts.removeAll()
            nextAttemptAt = now.addingTimeInterval(delay)
            onLog?("自动连接：当前候选尚未就绪，\(Int(delay)) 秒后重试")
        }

        if !discoveryActive, nextDiscoveryAt <= now, let start = onStartDiscovery {
            // Set before invoking the callback; its engine notifications arrive later.
            discoveryActive = true
            start()
        }

        var deadlines: [Date] = []
        if !available.isEmpty { deadlines.append(nextAttemptAt) }
        if !discoveryActive { deadlines.append(nextDiscoveryAt) }
        let next = deadlines.min()
        if let next { scheduleWakeup(after: max(0.1, next.timeIntervalSinceNow)) }

        if !available.isEmpty {
            publish("等待手机车联就绪，\(Int(ceil(max(0, nextAttemptAt.timeIntervalSinceNow)))) 秒后重试")
        } else if !orderedHosts(includeBlocked: true).isEmpty {
            publish("候选地址的协议协商被拒绝；等待新的手机广播或手动重试")
        } else {
            publish("正在自动发现手机；请打开三星车联无线连接")
        }
    }

    private func beginConnection(_ host: String) {
        attemptedHosts.insert(host)
        currentHost = host
        attemptNetworkKey = networkKey
        phase = .connecting
        lastFailure = nil
        if !discoveryActive, nextDiscoveryAt <= Date(), let start = onStartDiscovery {
            discoveryActive = true
            start()
        }
        publish("正在自动连接 \(host)")
        onLog?("自动连接：尝试 \(host)，通过正常 TCP 与 CarLife 协议协商验证")
        guard onConnect?(host) == true else {
            // The model may be busy or not ready. Never spin or mark this as an
            // authentication rejection without an actual protocol observation.
            phase = .idle
            nextAttemptAt = Date().addingTimeInterval(retryDelays[0])
            scheduleWakeup(after: retryDelays[0])
            publish("等待连接入口就绪")
            return
        }
    }

    private func orderedHosts(includeBlocked: Bool = false) -> [String] {
        guard let networkKey else { return [] }
        var result = successfulPeers
            .filter { $0.networkKey == networkKey && isUsableHost($0.host) }
            .sorted { $0.lastUsed > $1.lastUsed }
            .prefix(1)
            .map(\.host)
        let scoped = candidates.filter { $0.networkKey == networkKey && isUsableHost($0.candidate.host) }
            .sorted {
                let left = priority($0.candidate.source), right = priority($1.candidate.source)
                return left == right ? $0.sequence < $1.sequence : left < right
            }
        result.append(contentsOf: scoped.map { $0.candidate.host })
        var seen = Set<String>()
        return Array(result.filter {
            seen.insert($0).inserted && (includeBlocked || !blockedPeers.contains(peerKey($0, network: networkKey)))
        }.prefix(4))
    }

    @discardableResult
    private func addCandidate(_ input: String, source: AutomaticConnectionCandidateSource) -> Bool {
        guard let host = normalizedHost(input), isUsableHost(host) else { return false }
        if let existing = candidates.firstIndex(where: { $0.candidate.host == host && $0.networkKey == networkKey }) {
            if priority(source) < priority(candidates[existing].candidate.source) {
                candidates[existing] = ScopedCandidate(candidate: .init(host: host, source: source),
                    networkKey: networkKey, sequence: candidates[existing].sequence)
            }
            return false
        }
        // Bound even recognized UDP sources; only the best four are attempted.
        guard candidates.count < 16 else { return false }
        nextSequence += 1
        candidates.append(ScopedCandidate(candidate: .init(host: host, source: source),
                                          networkKey: networkKey, sequence: nextSequence))
        return true
    }

    private func rememberSuccess(_ host: String) {
        guard let networkKey, isUsableHost(host) else { return }
        successfulPeers.removeAll { $0.host == host && $0.networkKey == networkKey }
        successfulPeers.insert(SuccessfulPeer(host: host, networkKey: networkKey, lastUsed: Date()), at: 0)
        successfulPeers = Array(successfulPeers.prefix(8))
        if let data = try? JSONEncoder().encode(successfulPeers) { defaults.set(data, forKey: Keys.peers) }
    }

    private func priority(_ source: AutomaticConnectionCandidateSource) -> Int {
        switch source {
        case .manualAddress: return 0
        case .carLifeBeacon: return 1
        case .wifiGateway: return 2
        }
    }

    private func peerKey(_ host: String, network: String?) -> String {
        "\(network ?? "<unavailable>")|\(host)"
    }

    private func normalizedHost(_ input: String) -> String? {
        let host = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [UInt8] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = UInt8(part), String(value) == String(part) else { return nil }
            octets.append(value)
        }
        // Only unicast IPv4 peers; localhost and broadcast are never candidates.
        guard octets[0] > 0, octets[0] < 224, octets[0] != 127,
              host != "255.255.255.255", host != "0.0.0.0" else { return nil }
        return host
    }

    private func isUsableHost(_ host: String) -> Bool {
        normalizedHost(host) != nil && !localHosts.contains(host)
    }

    private func stopDiscovery() {
        guard discoveryActive else { return }
        discoveryActive = false
        onStopDiscovery?()
    }

    private func scheduleWakeup(after delay: TimeInterval) {
        nextDelay = delay
        let run = generation
        wakeup = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            catch { return }
            guard let self, !Task.isCancelled, self.generation == run else { return }
            self.wakeup = nil
            self.drive()
        }
    }

    private func cancelWakeup() {
        generation &+= 1
        wakeup?.cancel()
        wakeup = nil
        nextDelay = nil
    }

    private func publish(_ text: String) {
        statusText = text
        let state = Presentation(enabled: enabled, paused: isPaused, status: text, host: currentHost, delay: nextDelay)
        guard publishedPresentation != state else { return }
        publishedPresentation = state
        onStatusChanged?(text)
    }
}
