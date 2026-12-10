// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Small, deliberately read-only HTTP surface. This file has no Apple SDK
/// dependencies so its request validation can be tested separately on macOS.
enum DebugHTTPRoute: Equatable {
    case dashboard
    case status
    case logs(after: UInt64)
    case bundle
}

struct DebugHTTPRequest {
    let route: DebugHTTPRoute
    let authorization: String?
}

struct DebugHTTPRejection {
    let status: Int
    let reason: String
    let message: String
}

enum DebugHTTPParseResult {
    case incomplete
    case request(DebugHTTPRequest)
    case rejected(DebugHTTPRejection)
}

/// Both entry count and serialized JSON bytes are limited. Counting encoded
/// bytes also bounds text containing quotes, control characters or emoji.
struct DebugHTTPLogBuffer {
    static let maximumCount = 500
    static let maximumEncodedBytes = 384 * 1024
    private struct Entry {
        let sequence: UInt64
        let text: String
        let timestamp: String
        let encodedBytes: Int
        var json: [String: Any] { ["sequence": sequence, "text": text, "timestamp": timestamp] }
    }

    private var entries: [Entry] = []
    private var encodedBytes = 0
    private(set) var latestSequence: UInt64 = 0

    /// Returns true if the sequence counter wrapped and a new session ID is
    /// required. Timestamp is supplied by the caller, keeping this deterministic.
    mutating func append(_ text: String, timestamp: String) -> Bool {
        let reset = latestSequence == UInt64.max
        if reset {
            entries.removeAll(keepingCapacity: true)
            encodedBytes = 0
            latestSequence = 0
        }
        latestSequence += 1
        let boundedText = String(text.prefix(2048))
        let boundedTimestamp = String(timestamp.prefix(64))
        let object: [String: Any] = ["sequence": latestSequence, "text": boundedText, "timestamp": boundedTimestamp]
        // All values above are valid JSON. This fallback still enforces the cap
        // if serialization were ever to fail.
        let size = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))?.count
            ?? Self.maximumEncodedBytes + 1
        let entry = Entry(sequence: latestSequence, text: boundedText,
                          timestamp: boundedTimestamp, encodedBytes: size)
        entries.append(entry)
        encodedBytes += size
        while entries.count > Self.maximumCount || encodedBytes > Self.maximumEncodedBytes {
            encodedBytes -= entries.removeFirst().encodedBytes
        }
        return reset
    }

    func object(after: UInt64, sessionID: String) -> [String: Any] {
        let oldest = entries.first?.sequence ?? 0
        let reset = after > latestSequence
        let effectiveAfter: UInt64 = reset ? 0 : after
        let truncated = reset || (after > 0 && oldest > 0 && after < oldest - 1)
        return ["logs": entries.filter { $0.sequence > effectiveAfter }.map(\.json),
                "latestSequence": latestSequence, "oldestSequence": oldest,
                "truncated": truncated, "sessionID": sessionID]
    }
}

enum DebugHTTPProtocol {
    static let maximumHeaderBytes = 8192
    private static let headerEnd = Data([13, 10, 13, 10])

    /// Each connection accepts exactly one header-only request. Extra bytes
    /// already received after the header are rejected, including pipelining.
    static func parse(_ bytes: Data) -> DebugHTTPParseResult {
        guard let end = bytes.range(of: headerEnd) else {
            return bytes.count > maximumHeaderBytes ? reject(431) : .incomplete
        }
        guard end.upperBound - bytes.startIndex <= maximumHeaderBytes else { return reject(431) }
        guard end.upperBound == bytes.endIndex else { return reject(400) }
        let header = bytes[bytes.startIndex..<end.lowerBound]
        guard header.allSatisfy({ $0 == 9 || $0 == 13 || $0 == 10 || ($0 >= 32 && $0 <= 126) }),
              let text = String(data: header, encoding: .ascii) else { return reject(400) }
        let lines = text.components(separatedBy: "\r\n")
        guard let firstLine = lines.first else { return reject(400) }
        let first = firstLine.split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3,
              !first[0].isEmpty, !first[1].isEmpty,
              first[2] == "HTTP/1.1" || first[2] == "HTTP/1.0" else { return reject(400) }
        guard first[0] == "GET" else { return reject(405) }

        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard !line.isEmpty, let colon = line.firstIndex(of: ":") else { return reject(400) }
            let name = String(line[..<colon])
            guard !name.isEmpty, name.utf8.allSatisfy(isHeaderNameByte) else { return reject(400) }
            let value = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            guard !value.contains("\r"), !value.contains("\n") else { return reject(400) }
            let key = name.lowercased()
            // Duplicate fields are not needed by this API. Refuse ambiguous
            // framing and authorization instead of joining header values.
            guard fields[key] == nil else { return reject(400) }
            fields[key] = value
        }
        if first[2] == "HTTP/1.1", fields["host"]?.isEmpty != false { return reject(400) }
        guard fields["transfer-encoding"] == nil, fields["expect"] == nil else { return reject(400) }
        if let length = fields["content-length"] {
            guard !length.isEmpty, length.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  let count = UInt64(length), count == 0 else { return reject(400) }
        }
        guard let route = route(for: String(first[1])) else { return reject(404) }
        return .request(DebugHTTPRequest(route: route, authorization: fields["authorization"]))
    }

    static func isAuthorized(_ header: String?, token: String) -> Bool {
        guard let header, header.hasPrefix("Bearer "), !token.isEmpty else { return false }
        let supplied = Array(header.dropFirst(7).utf8)
        let expected = Array(token.utf8)
        var difference = supplied.count ^ expected.count
        // Avoid returning at the first mismatched secret byte.
        for index in 0..<max(supplied.count, expected.count) {
            let left: UInt8 = index < supplied.count ? supplied[index] : 0
            let right: UInt8 = index < expected.count ? expected[index] : 0
            difference |= Int(left ^ right)
        }
        return difference == 0
    }

    static func response(status: Int = 200, reason: String = "OK", contentType: String,
                         body: Data) -> Data {
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Connection: close\r\nCache-Control: no-store\r\n"
        header += "X-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\n"
        header += "Referrer-Policy: no-referrer\r\nCross-Origin-Resource-Policy: same-origin\r\n"
        header += "Permissions-Policy: camera=(), microphone=(), geolocation=()\r\n"
        header += "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'\r\n"
        if status == 405 { header += "Allow: GET\r\n" }
        if status == 401 { header += "WWW-Authenticate: Bearer realm=\"CarLifePad diagnostics\"\r\n" }
        header += "\r\n"
        var result = Data(header.utf8)
        result.append(body)
        return result
    }

    static func errorResponse(_ error: DebugHTTPRejection) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: ["error": error.message], options: [.sortedKeys]))
            ?? Data("{\"error\":\"Request rejected\"}".utf8)
        return response(status: error.status, reason: error.reason,
                        contentType: "application/json; charset=utf-8", body: body)
    }

    static let unauthorized = DebugHTTPRejection(status: 401, reason: "Unauthorized", message: "需要有效的调试访问令牌")

    private static func route(for target: String) -> DebugHTTPRoute? {
        switch target {
        case "/": return .dashboard
        case "/api/status": return .status
        case "/api/logs": return .logs(after: 0)
        case "/api/bundle": return .bundle
        default:
            let prefix = "/api/logs?after="
            guard target.hasPrefix(prefix) else { return nil }
            let value = target.dropFirst(prefix.count)
            guard !value.isEmpty, value.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  let sequence = UInt64(value) else { return nil }
            return .logs(after: sequence)
        }
    }

    private static func isHeaderNameByte(_ byte: UInt8) -> Bool {
        (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57)
            || [UInt8]("!#$%&'*+-.^_`|~".utf8).contains(byte)
    }

    private static func reject(_ status: Int) -> DebugHTTPParseResult {
        switch status {
        case 405: return .rejected(DebugHTTPRejection(status: 405, reason: "Method Not Allowed", message: "调试接口仅支持 GET 只读请求"))
        case 404: return .rejected(DebugHTTPRejection(status: 404, reason: "Not Found", message: "没有此调试接口或查询参数"))
        case 431: return .rejected(DebugHTTPRejection(status: 431, reason: "Request Header Fields Too Large", message: "请求头超出大小限制"))
        default: return .rejected(DebugHTTPRejection(status: 400, reason: "Bad Request", message: "请求格式无效；不接受请求体或流水线请求"))
        }
    }
}
