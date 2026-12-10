// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Does not record raw payloads, credentials, microphone data or video content.
final class DiagnosticLog {
    private let queue = DispatchQueue(label: "CarLifePad.diagnostics", qos: .utility)
    private let maximumBytes = 512 * 1024
    private let maximumPendingEntries = 64
    private let lock = NSLock()
    private var pending: [String] = []
    private var writerScheduled = false
    private var droppedEntries = 0
    private let directory: URL

    var droppedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return droppedEntries
    }

    init() {
        directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Diagnostics", isDirectory: true)
    }

    func append(_ text: String) {
        let bounded = String(text.prefix(2048))
        lock.lock()
        if pending.count == maximumPendingEntries {
            pending.removeFirst()
            droppedEntries += 1
        }
        pending.append(bounded)
        if !writerScheduled {
            writerScheduled = true
            queue.async { [self] in drainPendingEntries() }
        }
        lock.unlock()
    }

    /// A slow disk cannot accumulate unbounded GCD work or block the receiver.
    /// Following DiPlay's bounded diagnostic writer, only pending log entries
    /// can be replaced under pressure; transport and media data are untouched.
    private func drainPendingEntries() {
        while true {
            lock.lock()
            guard !pending.isEmpty else {
                writerScheduled = false
                lock.unlock()
                return
            }
            let batch = pending
            pending.removeAll(keepingCapacity: true)
            lock.unlock()
            for text in batch { writeEntry(text) }
        }
    }

    private func writeEntry(_ text: String) {
            do {
                try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
                var directory = self.directory
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try directory.setResourceValues(values)
                let current = directory.appendingPathComponent("current.log")
                let previous = directory.appendingPathComponent("previous.log")
                let size = (try? current.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if size >= self.maximumBytes {
                    if FileManager.default.fileExists(atPath: previous.path) {
                        try FileManager.default.removeItem(at: previous)
                    }
                    try FileManager.default.moveItem(at: current, to: previous)
                }
                let timestamp = ISO8601DateFormatter().string(from: Date())
                let bytes = Data("\(timestamp) \(text)\n".utf8)
                if !FileManager.default.fileExists(atPath: current.path) {
                    try bytes.write(to: current, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                } else {
                    let handle = try FileHandle(forWritingTo: current)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: bytes)
                }
            } catch {
                // A logging failure must not terminate a projection session.
            }
    }

    func export(completion: @escaping (Result<URL, Error>) -> Void) {
        queue.async {
            do {
                var bytes = Data("CarLifePad diagnostics — current device session\nDropped pending log entries: \(self.droppedCount)\n".utf8)
                for name in ["previous.log", "current.log"] {
                    if let data = try? Data(contentsOf: self.directory.appendingPathComponent(name)) { bytes.append(data) }
                }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("CarLifePad-diagnostics.txt")
                try bytes.write(to: url, options: .atomic)
                DispatchQueue.main.async { completion(.success(url)) }
            } catch { DispatchQueue.main.async { completion(.failure(error)) } }
        }
    }
}
