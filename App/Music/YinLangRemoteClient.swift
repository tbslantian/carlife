// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Combine
import Network
import Security
import UIKit
import ImageIO

struct YinLangPlaybackStatus: Decodable {
    let `protocol`: String
    let version: Int
    let deviceID: String
    let trackRevision: String
    let title: String
    let artist: String
    let album: String
    let playing: Bool
    let preparing: Bool
    let hasTrack: Bool
    let positionMs: Int
    let durationMs: Int
    let artworkRevision: String
    let canPrevious: Bool
    let canNext: Bool
    let capabilities: [String]?
}

struct YinLangLyricLine: Decodable, Identifiable {
    let id: Int
    let timeMs: Int
    let text: String
    let translation: String
}

struct YinLangLyrics: Decodable {
    let trackRevision: String
    let loading: Bool
    let lines: [YinLangLyricLine]
    let truncated: Bool
}

struct YinLangQueueItem: Decodable, Identifiable {
    let id: String
    let index: Int
    let title: String
    let artist: String
    let isCurrent: Bool
}

struct YinLangQueue: Decodable {
    let queueRevision: String
    let items: [YinLangQueueItem]
    let truncated: Bool
}

struct YinLangLibraryItem: Decodable, Identifiable {
    let id: String
    let title: String
    let artist: String
}

struct YinLangFavorites: Decodable {
    let revision: String
    let items: [YinLangLibraryItem]
    let truncated: Bool
}

private enum MusicRemoteError: LocalizedError {
    case invalidPairing, unavailable, unauthorized, differentDevice, unsupported, staleTrack, storage
    var errorDescription: String? {
        switch self {
        case .invalidPairing: return "配对链接无效，请从手机音浪的 CarLifePad 遥控页面重新复制。"
        case .unavailable: return "暂未连接音浪，请确认两台设备在同一局域网，且手机已开启遥控。"
        case .unauthorized: return "配对已失效，请在手机重新复制配对链接。"
        case .differentDevice: return "设备验证不匹配，已停止连接，请重新配对。"
        case .unsupported: return "手机音浪版本不支持此遥控协议，请更新手机安装包。"
        case .staleTrack: return "歌曲已切换，请查看最新状态后再操作。"
        case .storage: return "无法安全保存配对，请解锁 iPad 后重试。"
        }
    }
}

private struct MusicPairing: Codable {
    var host: String
    let port: UInt16
    let deviceID: String
    let token: String

    static func localHost(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        var n = [Int]()
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let i = Int(part), (0...255).contains(i), String(i) == part else { return false }
            n.append(i)
        }
        return n[3] != 255 && (n[0] == 10 || (n[0] == 172 && (16...31).contains(n[1]))
            || (n[0] == 192 && n[1] == 168) || (n[0] == 169 && n[1] == 254))
    }

    static func parse(_ link: String) throws -> MusicPairing {
        guard let url = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "yinlang-remote", url.host == "pair", url.user == nil, url.password == nil,
              url.port == nil, url.path.isEmpty, url.fragment == nil, let items = url.queryItems,
              items.count == 4, Set(items.map(\.name)) == Set(["host", "port", "device", "token"]) else {
            throw MusicRemoteError.invalidPairing
        }
        func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
        let host = value("host"), token = value("token"), device = value("device")
        guard localHost(host), value("port") == "7980", UUID(uuidString: device) != nil,
              token.utf8.count == 64, token.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw MusicRemoteError.invalidPairing
        }
        return MusicPairing(host: host, port: 7980, deviceID: device, token: token)
    }
}

private enum MusicPairingStore {
    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "org.carlifepad.yinlang-remote",
         kSecAttrAccount as String: "paired-phone"]
    }
    static func read() -> MusicPairing? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let pairing = try? JSONDecoder().decode(MusicPairing.self, from: data),
              MusicPairing.localHost(pairing.host), pairing.port == 7980 else { return nil }
        return pairing
    }
    static func save(_ pairing: MusicPairing) throws {
        let data = try JSONEncoder().encode(pairing)
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            guard SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) == errSecSuccess else {
                throw MusicRemoteError.storage
            }
        } else if result != errSecSuccess { throw MusicRemoteError.storage }
    }
    static func delete() { SecItemDelete(query as CFDictionary) }
}

@MainActor
final class YinLangRemoteClient: ObservableObject {
    @Published private(set) var status: YinLangPlaybackStatus?
    @Published private(set) var artwork: UIImage?
    @Published private(set) var connectionMessage = "先在手机音浪开启 CarLifePad 遥控，再粘贴配对链接。"
    @Published private(set) var isPaired = false
    @Published private(set) var isConnected = false
    @Published private(set) var isBusy = false
    @Published private(set) var lyrics: YinLangLyrics?
    @Published private(set) var queue: YinLangQueue?
    @Published private(set) var favorites: YinLangFavorites?
    @Published private(set) var libraryMessage = ""
    @Published private(set) var lyricsMessage = ""
    private var pairing: MusicPairing?
    private var foreground = false
    private var carLifeHost: String?
    private var activeHost: String?
    private var artworkRevision = ""
    private var pollTask: Task<Void, Never>?
    private var generation = 0
    private var pairingRejected = false
    private var requests = MusicRequestPool()
    private var musicPageVisible = false
    private var lastLibraryUpdate = Date.distantPast
    private var lastLyricsUpdate = Date.distantPast

    init() {
        pairing = MusicPairingStore.read()
        isPaired = pairing != nil
        if isPaired { connectionMessage = "已配对，等待连接手机音浪。" }
    }

    func setForeground(_ active: Bool) {
        guard active != foreground else { return }
        foreground = active
        invalidate()
        if active { startPolling() }
        else { isConnected = false; if isPaired { connectionMessage = "已暂停，回到前台后自动连接。" } }
    }

    func useCarLifeHost(_ host: String) {
        guard MusicPairing.localHost(host), host != carLifeHost else { return }
        carLifeHost = host
        guard !isBusy else { return }
        invalidate()
        isConnected = false
        startPolling()
    }

    func setMusicPageVisible(_ visible: Bool) {
        guard musicPageVisible != visible else { return }
        musicPageVisible = visible
        if visible { lastLibraryUpdate = .distantPast; lastLyricsUpdate = .distantPast }
    }

    func pair(link: String) async throws {
        guard !isBusy, foreground else { throw MusicRemoteError.unavailable }
        let proposed = try MusicPairing.parse(link)
        invalidate()
        let epoch = generation
        isBusy = true
        isConnected = false
        defer {
            isBusy = false
            startPolling()
        }
        do {
            let snapshot = try await readStatus(proposed, host: proposed.host)
            guard epoch == generation, foreground, !Task.isCancelled else { throw CancellationError() }
            try MusicPairingStore.save(proposed)
            pairing = proposed
            pairingRejected = false
            activeHost = proposed.host
            isPaired = true
            artwork = nil
            artworkRevision = ""
            status = snapshot
            clearDetails()
            isConnected = true
            connectionMessage = "已连接手机音浪 · 声音由手机播放"
        } catch is CancellationError { throw MusicRemoteError.unavailable }
        catch {
            connectionMessage = safeMessage(error)
            throw error is MusicRemoteError ? error : MusicRemoteError.unavailable
        }
    }

    func unpair() {
        invalidate()
        MusicPairingStore.delete()
        pairing = nil
        pairingRejected = false
        status = nil
        clearDetails()
        artwork = nil
        artworkRevision = ""
        activeHost = nil
        isPaired = false
        isConnected = false
        connectionMessage = "已解除配对；可在手机重置配对，使旧链接失效。"
    }

    func send(_ command: String) async {
        guard ["play", "pause", "previous", "next"].contains(command), let snapshot = status, snapshot.hasTrack else { return }
        await performCommand(["command": command, "trackRevision": snapshot.trackRevision])
    }

    func seek(to milliseconds: Int) async {
        guard let snapshot = status, snapshot.hasTrack, snapshot.durationMs > 0,
              snapshot.capabilities?.contains("seek") == true else { return }
        await performCommand(["command": "seek", "trackRevision": snapshot.trackRevision,
                              "positionMs": max(0, min(snapshot.durationMs, milliseconds))])
    }

    func selectQueueItem(_ item: YinLangQueueItem) async {
        guard let queue, queue.items.contains(where: { $0.id == item.id }) else { return }
        await performCommand(["command": "selectQueue", "entryID": item.id, "queueRevision": queue.queueRevision])
    }

    func playFavorite(_ item: YinLangLibraryItem) async {
        guard let favorites, favorites.items.contains(where: { $0.id == item.id }) else { return }
        await performCommand(["command": "playFavorite", "entryID": item.id, "favoritesRevision": favorites.revision])
    }

    private func performCommand(_ parameters: [String: Any]) async {
        guard foreground, isConnected, !isBusy, let pairing, let host = activeHost else { return }
        invalidate()
        let epoch = generation
        isBusy = true
        defer { isBusy = false; startPolling() }
        do {
            var command = parameters
            command["requestID"] = UUID().uuidString
            let body = try JSONSerialization.data(withJSONObject: command)
            let response = try await MusicHTTPRequest.perform(pairing, host: host, path: "/v1/command", body: body, limit: 8192, pool: requests)
            guard epoch == generation, foreground else { return }
            try validateHTTP(response.code, success: 204)
            // Refresh once; do not retry a state-changing request on a dropped response.
            let next = try await readStatus(pairing, host: host)
            guard epoch == generation, foreground else { return }
            acceptStatus(next)
            if next.artworkRevision != artworkRevision { artwork = nil }
            isConnected = true
            connectionMessage = "已连接手机音浪 · 声音由手机播放"
            lastLibraryUpdate = .distantPast
            lastLyricsUpdate = .distantPast
        } catch {
            guard epoch == generation else { return }
            isConnected = false
            connectionMessage = safeMessage(error)
            if let remote = error as? MusicRemoteError, case .unauthorized = remote { pairingRejected = true }
        }
    }

    private func invalidate() {
        generation += 1
        pollTask?.cancel()
        pollTask = nil
        requests.cancelAll()
        requests = MusicRequestPool()
    }
    private func startPolling() {
        guard foreground, pairing != nil, !pairingRejected, !isBusy, pollTask == nil else { return }
        let epoch = generation
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.generation == epoch, let pairing = self.pairing else { return }
                await self.refresh(pairing, epoch: epoch)
                if self.pairingRejected { return }
                do { try await Task.sleep(nanoseconds: self.isConnected ? 1_000_000_000 : 3_000_000_000) }
                catch { return }
            }
        }
    }
    private func refresh(_ pairing: MusicPairing, epoch: Int) async {
        var seen = Set<String>()
        let hosts = [carLifeHost, activeHost, pairing.host].compactMap { $0 }.filter { seen.insert($0).inserted }
        var failure: Error = MusicRemoteError.unavailable
        var credentialFailure: MusicRemoteError?
        for host in hosts {
            guard generation == epoch, foreground, !Task.isCancelled else { return }
            do {
                let snapshot = try await readStatus(pairing, host: host)
                guard generation == epoch, foreground, !Task.isCancelled else { return }
                activeHost = host
                acceptStatus(snapshot)
                isConnected = true
                connectionMessage = "已连接手机音浪 · 声音由手机播放"
                if snapshot.artworkRevision != artworkRevision {
                    artwork = nil
                    if snapshot.artworkRevision.isEmpty { artworkRevision = "" }
                    else { await loadArtwork(pairing, host: host, revision: snapshot.artworkRevision, epoch: epoch) }
                }
                if musicPageVisible { await refreshDetails(pairing, host: host, epoch: epoch) }
                return
            } catch is CancellationError { return }
            catch {
                failure = error
                if let remote = error as? MusicRemoteError {
                    switch remote {
                    case .unauthorized, .differentDevice: credentialFailure = remote
                    default: break
                    }
                }
            }
        }
        guard generation == epoch, foreground else { return }
        isConnected = false
        if let credentialFailure {
            pairingRejected = true
            connectionMessage = safeMessage(credentialFailure)
        } else { connectionMessage = safeMessage(failure) }
    }

    private func clearDetails() {
        lyrics = nil
        queue = nil
        favorites = nil
        libraryMessage = ""
        lyricsMessage = ""
        lastLibraryUpdate = .distantPast
        lastLyricsUpdate = .distantPast
    }

    private func acceptStatus(_ next: YinLangPlaybackStatus) {
        if status?.trackRevision != next.trackRevision {
            lyrics = nil
            lyricsMessage = ""
            lastLyricsUpdate = .distantPast
            lastLibraryUpdate = .distantPast
        }
        if next.artworkRevision != artworkRevision { artwork = nil }
        status = next
    }

    private func refreshDetails(_ pairing: MusicPairing, host: String, epoch: Int) async {
        guard foreground, generation == epoch, musicPageVisible, !pairingRejected else { return }
        guard status?.capabilities?.contains("lyrics") == true else {
            lyricsMessage = "请更新手机音浪以显示歌词。"
            libraryMessage = "请更新手机音浪以浏览播放列表和我喜欢。"
            return
        }
        if status?.hasTrack == true, Date().timeIntervalSince(lastLyricsUpdate) >= 3,
           lyrics == nil || lyrics?.loading == true {
            lastLyricsUpdate = Date()
            do {
                let value: YinLangLyrics = try await readDetail(pairing, host: host, path: "/v1/lyrics")
                guard foreground, generation == epoch, musicPageVisible else { return }
                if value.trackRevision == status?.trackRevision {
                    lyrics = value
                    lyricsMessage = value.lines.isEmpty ? (value.loading ? "正在加载歌词…" : "暂无歌词") : ""
                }
            } catch {
                guard foreground, generation == epoch else { return }
                lyricsMessage = "歌词暂不可用，可继续播放。"
                if handleAuthentication(error) { return }
            }
        }
        guard foreground, generation == epoch, musicPageVisible, !Task.isCancelled else { return }
        if Date().timeIntervalSince(lastLibraryUpdate) >= 5 {
            lastLibraryUpdate = Date()
            do {
                let value: YinLangQueue = try await readDetail(pairing, host: host, path: "/v1/queue")
                guard foreground, generation == epoch, musicPageVisible else { return }
                queue = value
                libraryMessage = ""
            } catch {
                guard foreground, generation == epoch else { return }
                libraryMessage = "播放列表暂不可用，请稍后重试。"
                if handleAuthentication(error) { return }
            }
            guard foreground, generation == epoch, musicPageVisible, !Task.isCancelled else { return }
            do {
                let value: YinLangFavorites = try await readDetail(pairing, host: host, path: "/v1/favorites")
                guard foreground, generation == epoch, musicPageVisible else { return }
                favorites = value
            } catch {
                guard foreground, generation == epoch else { return }
                libraryMessage = "我喜欢暂不可用，请稍后重试。"
                _ = handleAuthentication(error)
            }
        }
    }

    private func readDetail<Value: Decodable>(_ pairing: MusicPairing, host: String, path: String) async throws -> Value {
        let response = try await MusicHTTPRequest.perform(pairing, host: host, path: path, limit: 512 * 1024, pool: requests)
        try validateHTTP(response.code)
        return try JSONDecoder().decode(Value.self, from: response.body)
    }

    @discardableResult
    private func handleAuthentication(_ error: Error) -> Bool {
        if let remote = error as? MusicRemoteError, case .unauthorized = remote {
            isConnected = false
            pairingRejected = true
            connectionMessage = safeMessage(error)
            return true
        }
        return false
    }
    private func loadArtwork(_ pairing: MusicPairing, host: String, revision: String, epoch: Int) async {
        do {
            let response = try await MusicHTTPRequest.perform(pairing, host: host, path: "/v1/artwork", limit: 2 * 1024 * 1024, pool: requests)
            guard generation == epoch, foreground, !Task.isCancelled else { return }
            if response.code == 404 { artworkRevision = revision; return }
            try validateHTTP(response.code)
            guard let source = CGImageSourceCreateWithData(response.body as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                  let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
                  width > 0, height > 0, width <= 1024, height <= 1024,
                  let image = UIImage(data: response.body) else { return }
            artwork = image
            artworkRevision = revision
        } catch {
            // An optional cover must not disable working playback controls.
            guard generation == epoch, foreground else { return }
            if let remote = error as? MusicRemoteError, case .unauthorized = remote {
                isConnected = false
                pairingRejected = true
                connectionMessage = safeMessage(error)
            }
        }
    }
    private func readStatus(_ pairing: MusicPairing, host: String) async throws -> YinLangPlaybackStatus {
        let response = try await MusicHTTPRequest.perform(pairing, host: host, path: "/v1/status", limit: 32768, pool: requests)
        try validateHTTP(response.code)
        let snapshot = try JSONDecoder().decode(YinLangPlaybackStatus.self, from: response.body)
        guard snapshot.protocol == "yinlang-remote", snapshot.version == 1 else { throw MusicRemoteError.unsupported }
        guard snapshot.deviceID == pairing.deviceID else { throw MusicRemoteError.differentDevice }
        return snapshot
    }
    private func validateHTTP(_ code: Int, success: Int = 200) throws {
        if code == 401 { throw MusicRemoteError.unauthorized }
        if code == 409 { throw MusicRemoteError.staleTrack }
        guard code == success else { throw MusicRemoteError.unavailable }
    }
    private func safeMessage(_ error: Error) -> String {
        (error as? MusicRemoteError)?.errorDescription ?? MusicRemoteError.unavailable.errorDescription!
    }
}

private final class MusicRequestPool: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = [UUID: MusicHTTPRequest]()
    private var cancelled = false
    func add(_ request: MusicHTTPRequest) -> UUID {
        let id = UUID()
        lock.lock()
        pending[id] = request
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { request.cancel() }
        return id
    }
    func remove(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        pending.removeValue(forKey: id)
    }
    func cancelAll() {
        lock.lock()
        cancelled = true
        let items = Array(pending.values)
        lock.unlock()
        items.forEach { $0.cancel() }
    }
}

/// Bounded HTTP/1.1 over Network.framework, restricted to paired local IPv4 addresses.
/// No redirects, shared cookie jar, web view, ATS exceptions, or audio transport.
private final class MusicHTTPRequest: @unchecked Sendable {
    struct Response { let code: Int; let body: Data }
    private let queue = DispatchQueue(label: "CarLifePad.yinlang.request")
    private var connection: NWConnection?
    private var completion: CheckedContinuation<Response, Error>?
    private var terminal = false
    private var cancelled = false
    private var received = Data()
    private var headerLength: Int?
    private var bodyLength = 0
    private var statusCode = 0
    private var deadline: DispatchWorkItem?
    private let limit: Int
    private init(limit: Int) { self.limit = limit }

    static func perform(_ pairing: MusicPairing, host: String, path: String, body: Data? = nil, limit: Int, pool: MusicRequestPool) async throws -> Response {
        guard MusicPairing.localHost(host), pairing.port == 7980,
              ["/v1/status", "/v1/artwork", "/v1/command", "/v1/lyrics", "/v1/queue", "/v1/favorites"].contains(path) else { throw MusicRemoteError.invalidPairing }
        let request = MusicHTTPRequest(limit: limit)
        let id = pool.add(request)
        defer { pool.remove(id) }
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                request.queue.async { request.start(pairing, host: host, path: path, body: body, completion: continuation) }
            }
        }, onCancel: {
            request.cancel()
        })
    }

    func cancel() {
        queue.async { self.cancelled = true; self.finish(.failure(CancellationError())) }
    }

    private func start(_ pairing: MusicPairing, host: String, path: String, body: Data?, completion: CheckedContinuation<Response, Error>) {
        self.completion = completion
        if cancelled { terminal = false; finish(.failure(CancellationError())); return }
        let parameters = NWParameters.tcp
        parameters.prohibitedInterfaceTypes = [.cellular]
        let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: pairing.port)!, using: parameters)
        connection = conn
        var text = "\(body == nil ? "GET" : "POST") \(path) HTTP/1.1\r\nHost: \(host):\(pairing.port)\r\nAuthorization: Bearer \(pairing.token)\r\nConnection: close\r\n"
        if let body { text += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n" }
        var payload = Data((text + "\r\n").utf8)
        if let body { payload.append(body) }
        let outgoing = payload
        conn.stateUpdateHandler = { [weak self] state in
            guard let self, !self.terminal else { return }
            switch state {
            case .ready:
                conn.send(content: outgoing, completion: .contentProcessed { [weak self] error in
                    guard let self, !self.terminal else { return }
                    if error != nil { self.finish(.failure(MusicRemoteError.unavailable)) }
                    else { self.receive() }
                })
            case .failed: self.finish(.failure(MusicRemoteError.unavailable))
            default: break
            }
        }
        let timeout = DispatchWorkItem { [weak self] in self?.finish(.failure(MusicRemoteError.unavailable)) }
        deadline = timeout
        queue.asyncAfter(deadline: .now() + 4, execute: timeout)
        conn.start(queue: queue)
    }
    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, complete, error in
            guard let self, !self.terminal else { return }
            if let data { self.received.append(data) }
            do {
                if try self.parse() { return }
                if error != nil || complete { throw MusicRemoteError.unavailable }
                self.receive()
            } catch { self.finish(.failure(MusicRemoteError.unavailable)) }
        }
    }
    private func parse() throws -> Bool {
        guard received.count <= limit + 8192 else { throw MusicRemoteError.unavailable }
        if headerLength == nil {
            guard let separator = received.range(of: Data([13, 10, 13, 10])) else {
                if received.count > 8192 { throw MusicRemoteError.unavailable }
                return false
            }
            guard separator.upperBound <= 8192,
                  let text = String(data: received[..<separator.lowerBound], encoding: .ascii) else { throw MusicRemoteError.unavailable }
            let lines = text.components(separatedBy: "\r\n")
            let first = lines[0].split(separator: " ")
            guard first.count >= 2, first[0] == "HTTP/1.1", let code = Int(first[1]) else { throw MusicRemoteError.unavailable }
            var headers = [String: String]()
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { throw MusicRemoteError.unavailable }
                let key = line[..<colon].lowercased()
                guard headers[key] == nil else { throw MusicRemoteError.unavailable }
                headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            guard headers["transfer-encoding"] == nil, let countText = headers["content-length"],
                  let count = Int(countText), count >= 0, count <= limit else { throw MusicRemoteError.unavailable }
            statusCode = code
            bodyLength = count
            headerLength = separator.upperBound
        }
        if let start = headerLength, received.count >= start + bodyLength {
            guard received.count == start + bodyLength else { throw MusicRemoteError.unavailable }
            finish(.success(Response(code: statusCode, body: Data(received[start...]))))
            return true
        }
        return false
    }
    private func finish(_ result: Result<Response, Error>) {
        guard !terminal else { return }
        terminal = true
        deadline?.cancel()
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        let saved = completion
        completion = nil
        received.removeAll()
        saved?.resume(with: result)
    }
}
