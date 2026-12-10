import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

func request(_ text: String) -> DebugHTTPRequest {
    switch DebugHTTPProtocol.parse(Data(text.utf8)) {
    case .request(let value): return value
    default: fatalError("Expected a valid request")
    }
}

func rejected(_ text: String, status: Int) {
    switch DebugHTTPProtocol.parse(Data(text.utf8)) {
    case .rejected(let error): check(error.status == status, "Unexpected rejection status")
    default: fatalError("Expected request rejection")
    }
}

let status = request("GET /api/status HTTP/1.1\r\nHost: ipad:7979\r\nAuthorization: Bearer abc123\r\n\r\n")
check(status.route == .status, "Status route")
check(status.authorization == "Bearer abc123", "Authorization parsing")
check(DebugHTTPProtocol.isAuthorized(status.authorization, token: "abc123"), "Exact bearer token")
check(!DebugHTTPProtocol.isAuthorized(status.authorization, token: "abc124"), "Changed bearer token")
check(!DebugHTTPProtocol.isAuthorized("Bearer abc123x", token: "abc123"), "Trailing bearer byte")
check(!DebugHTTPProtocol.isAuthorized("bearer abc123", token: "abc123"), "Strict auth scheme")
check(!DebugHTTPProtocol.isAuthorized(nil, token: "abc123"), "Missing bearer token")
check(!DebugHTTPProtocol.isAuthorized("Bearer ", token: ""), "Empty token refused")
check(request("GET / HTTP/1.0\r\n\r\n").route == .dashboard, "Static dashboard")
check(request("GET /api/bundle HTTP/1.1\r\nHost: ipad\r\n\r\n").route == .bundle, "Bundle route")
check(request("GET /api/logs HTTP/1.1\r\nHost: ipad\r\n\r\n").route == .logs(after: 0), "Initial logs")
check(request("GET /api/logs?after=18446744073709551615 HTTP/1.1\r\nHost: ipad\r\n\r\n").route == .logs(after: UInt64.max), "UInt64 cursor")
check(request("GET /api/logs?after=0012 HTTP/1.1\r\nHost: ipad\r\nContent-Length: 0\r\n\r\n").route == .logs(after: 12), "Zero-body request")

let wire = Data("GET /api/status HTTP/1.1\r\nHost: ipad\r\n\r\n".utf8)
for count in 0..<wire.count {
    if case .incomplete = DebugHTTPProtocol.parse(Data(wire.prefix(count))) { /* correct */ }
    else { fatalError("Partial headers must wait for more bytes") }
}
rejected("POST /api/status HTTP/1.1\r\nHost: ipad\r\n\r\n", status: 405)
rejected("HEAD / HTTP/1.1\r\nHost: ipad\r\n\r\n", status: 405)
rejected("GET /api/status HTTP/1.1\r\n\r\n", status: 400)
rejected("GET /api/status HTTP/1.1\r\nHost: ipad\r\nHost: other\r\n\r\n", status: 400)
rejected("GET /api/status HTTP/1.1\r\nHost: ipad\r\nAuthorization: Bearer a\r\nauthorization: Bearer b\r\n\r\n", status: 400)
rejected("GET /api/status HTTP/1.1\r\nHost: ipad\r\nContent-Length: 1\r\n\r\n", status: 400)
rejected("GET /api/status HTTP/1.1\r\nHost: ipad\r\nContent-Length: +0\r\n\r\n", status: 400)
rejected("GET /api/status HTTP/1.1\r\nHost: ipad\r\nTransfer-Encoding: chunked\r\n\r\n", status: 400)
rejected("GET /api/status HTTP/1.1\r\nHost: ipad\r\nExpect: 100-continue\r\n\r\n", status: 400)
rejected("GET /api/status HTTP/1.1\r\nHost : ipad\r\n\r\n", status: 400)
rejected("GET /api/status HTTP/1.1\r\nHost: ipad\r\n folded: value\r\n\r\n", status: 400)
rejected("GET /api/status HTTP/1.1\r\nHost: ipad\r\n\r\nX", status: 400)
rejected("GET /api/status HTTP/1.1\r\nHost: ipad\r\n\r\nGET / HTTP/1.1\r\nHost: ipad\r\n\r\n", status: 400)
rejected("GET /api/logs?after=-1 HTTP/1.1\r\nHost: ipad\r\n\r\n", status: 404)
rejected("GET /api/logs?after=18446744073709551616 HTTP/1.1\r\nHost: ipad\r\n\r\n", status: 404)
rejected("GET /api/logs?after=1&after=2 HTTP/1.1\r\nHost: ipad\r\n\r\n", status: 404)
rejected("GET /api/status?token=abc HTTP/1.1\r\nHost: ipad\r\n\r\n", status: 404)
rejected("GET http://ipad/api/status HTTP/1.1\r\nHost: ipad\r\n\r\n", status: 404)
rejected("GET /%61pi/status HTTP/1.1\r\nHost: ipad\r\n\r\n", status: 404)
rejected("GET /api/status HTTP/1.1\r\nHost: ipad\r\nX: " + String(repeating: "x", count: 8192) + "\r\n\r\n", status: 431)
if case .rejected(let error) = DebugHTTPProtocol.parse(Data(repeating: 65, count: 8193)) {
    check(error.status == 431, "Oversized unterminated header")
} else { fatalError("Expected oversized-header rejection") }

let body = Data("你好".utf8)
let response = DebugHTTPProtocol.response(contentType: "text/plain; charset=utf-8", body: body)
let text = String(decoding: response, as: UTF8.self)
check(text.contains("Content-Length: 6\r\n"), "Byte length, not character length")
check(text.contains("Cache-Control: no-store\r\n"), "No cached diagnostics")
check(text.contains("Connection: close\r\n"), "Single request connection")
check(!text.contains("Access-Control-Allow-Origin"), "No cross-origin diagnostic access")
check(text.hasSuffix("\r\n\r\n你好"), "Response body delimiter")
let authFailure = String(decoding: DebugHTTPProtocol.errorResponse(DebugHTTPProtocol.unauthorized), as: UTF8.self)
check(authFailure.contains("HTTP/1.1 401 Unauthorized\r\n"), "401 status")
check(authFailure.contains("WWW-Authenticate: Bearer"), "Bearer challenge")

var logs = DebugHTTPLogBuffer()
for index in 1...510 { _ = logs.append("entry \(index)", timestamp: "2026-01-01T00:00:00Z") }
let allLogs = logs.object(after: 0, sessionID: "session-a")
check((allLogs["logs"] as? [[String: Any]])?.count == 500, "Bounded log entry count")
check(allLogs["oldestSequence"] as? UInt64 == 11, "Oldest retained sequence")
check(allLogs["latestSequence"] as? UInt64 == 510, "Latest sequence")
check(allLogs["sessionID"] as? String == "session-a", "Session identity")
let incremental = logs.object(after: 508, sessionID: "session-a")
check((incremental["logs"] as? [[String: Any]])?.count == 2, "Incremental log cursor")
check(incremental["truncated"] as? Bool == false, "No truncation at valid cursor")
check(logs.object(after: 1, sessionID: "session-a")["truncated"] as? Bool == true, "Report overwritten history")
let stale = logs.object(after: UInt64.max, sessionID: "session-a")
check(stale["truncated"] as? Bool == true, "Recover a cursor from previous server run")
check((stale["logs"] as? [[String: Any]])?.count == 500, "Stale cursor receives retained history")

var heavyLogs = DebugHTTPLogBuffer()
let escaped = String(repeating: "\u{0000}😀\"\\", count: 600)
for _ in 1...510 { _ = heavyLogs.append(escaped, timestamp: "2026-01-01T00:00:00Z") }
let heavyObject = heavyLogs.object(after: 0, sessionID: "session-b")
let encodedLogs = try JSONSerialization.data(withJSONObject: heavyObject, options: [.sortedKeys])
check(encodedLogs.count <= DebugHTTPLogBuffer.maximumEncodedBytes + 2048, "Bound actual encoded response bytes")
check(((heavyObject["logs"] as? [[String: Any]])?.count ?? 0) < 500, "Byte cap evicts large entries")
var bundle = heavyObject
bundle["snapshot"] = ["text": String(repeating: "x", count: 64 * 1024 - 128)]
bundle["exportedAt"] = "2026-01-01T00:00:00Z"
let encodedBundle = try JSONSerialization.data(withJSONObject: bundle, options: [.sortedKeys])
check(encodedBundle.count < 1024 * 1024, "Bundle fits Windows client 1 MiB limit")
print("PASS: debug HTTP framing, routes, authorization, response headers, log cursors and encoded byte limits")
