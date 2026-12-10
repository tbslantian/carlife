// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Does not record raw payloads, credentials, microphone data or video content.
final class DiagnosticLog {
    private let queue = DispatchQueue(label: "CarLifePad.diagnostics", qos: .utility)
    private let maximumBytes = 512 * 1024
    private let directory: URL

    init() {
        directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Diagnostics", isDirectory: true)
    }

    func append(_ text: String) {
        queue.async {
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
                let bytes = Data("\(timestamp) \(text.prefix(4096))\n".utf8)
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
    }

    func export(completion: @escaping (Result<URL, Error>) -> Void) {
        queue.async {
            do {
                var bytes = Data("CarLifePad diagnostics — unverified Samsung compatibility\n".utf8)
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
