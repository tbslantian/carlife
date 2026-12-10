// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network
import Security

struct DebugServerState {
    var isRunning = false
    var isStarting = false
    var port: UInt16? = nil
    var token: String? = nil
    var message = "调试接口未启动"
}

/// Opt-in foreground Wi-Fi diagnostics. All mutable transport state belongs to
/// `queue`. No API changes app state, reads files, or invokes a shell.
final class DebugHTTPServer {
    var onStateChanged: ((DebugServerState) -> Void)?

    private final class Client {
        let connection: NWConnection
        var buffer = Data()
        var timeout: DispatchWorkItem?
        var responded = false
        init(_ connection: NWConnection) { self.connection = connection }
    }

    private let queue = DispatchQueue(label: "CarLifePad.debugHTTP", qos: .utility)
    private var listener: NWListener?
    private var clients: [UUID: Client] = [:]
    private var generation = UUID()
    private var state = DebugServerState()
    private var sessionID = UUID().uuidString
    private var snapshotData = Data("{}".utf8)
    private var logs = DebugHTTPLogBuffer()
    private let maximumClients = 8
    private let maximumSnapshotBytes = 64 * 1024

    func start(port: UInt16 = 7979) {
        queue.async { [self] in
            guard listener == nil else { onStateChanged?(state); return }
            guard port != 0, let endpointPort = NWEndpoint.Port(rawValue: port) else {
                publish(DebugServerState(message: "调试端口必须在 1…65535 范围内"))
                return
            }
            var random = [UInt8](repeating: 0, count: 24)
            let status = random.withUnsafeMutableBytes { buffer in
                SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
            }
            guard status == errSecSuccess else {
                publish(DebugServerState(message: "无法生成调试令牌，接口未启动"))
                return
            }
            let token = random.map { String(format: "%02x", $0) }.joined()
            generation = UUID()
            let run = generation
            sessionID = UUID().uuidString
            publish(DebugServerState(isStarting: true, port: port, message: "正在启动 Wi-Fi 调试接口…"))
            do {
                let parameters = NWParameters.tcp
                parameters.requiredInterfaceType = .wifi
                let server = try NWListener(using: parameters, on: endpointPort)
                listener = server
                server.stateUpdateHandler = { [weak self, weak server] newState in
                    guard let self, let server, self.generation == run, self.listener === server else { return }
                    switch newState {
                    case .ready:
                        self.publish(DebugServerState(isRunning: true, port: server.port?.rawValue ?? port,
                                                      token: token, message: "Wi-Fi 只读调试接口已启动"))
                    case .waiting(let error):
                        self.publish(DebugServerState(isStarting: true, port: port,
                                                      message: "调试接口等待 Wi-Fi：\(error.localizedDescription)"))
                    case .failed(let error):
                        self.stopOnQueue(message: "调试接口启动或运行失败：\(error.localizedDescription)")
                    case .cancelled:
                        self.stopOnQueue(message: "调试接口已停止")
                    default: break
                    }
                }
                server.newConnectionHandler = { [weak self] connection in
                    guard let self, self.generation == run, self.listener != nil else { connection.cancel(); return }
                    self.accept(connection, run: run, token: token)
                }
                server.start(queue: queue)
            } catch {
                stopOnQueue(message: "调试接口无法监听端口 \(port)：\(error.localizedDescription)")
            }
        }
    }

    func stop() { queue.async { [self] in stopOnQueue(message: "调试接口已停止") } }

    /// Freeze JSON on the calling thread before crossing queues. The caller
    /// supplies only JSON values and must not mutate nested reference objects
    /// concurrently with this call. Invalid/oversized snapshots keep the last.
    func update(snapshot: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(snapshot),
              let data = try? JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys]),
              data.count <= maximumSnapshotBytes else { return }
        queue.async { [self] in snapshotData = data }
    }

    /// Keep at most 500 entries / 384 KiB of encoded log JSON even while off, so a new
    /// debugging connection can inspect the connection failure that preceded it.
    /// Callers must exclude credentials and raw audio/video payloads.
    func appendLog(_ text: String) {
        let boundedText = String(text.prefix(2048))
        let timestamp = ISO8601DateFormatter().string(from: Date())
        queue.async { [self] in
            if logs.append(boundedText, timestamp: timestamp) {
                sessionID = UUID().uuidString
            }
        }
    }

    private func publish(_ newState: DebugServerState) {
        state = newState
        onStateChanged?(newState)
    }

    private func stopOnQueue(message: String) {
        generation = UUID()
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        for client in clients.values {
            client.timeout?.cancel()
            client.connection.stateUpdateHandler = nil
            client.connection.cancel()
        }
        clients.removeAll()
        publish(DebugServerState(message: message))
    }

    private func accept(_ connection: NWConnection, run: UUID, token: String) {
        guard clients.count < maximumClients else { connection.cancel(); return }
        let id = UUID()
        let client = Client(connection)
        clients[id] = client
        connection.stateUpdateHandler = { [weak self, weak client] connectionState in
            guard let self, let client, self.generation == run, self.clients[id] === client else { return }
            switch connectionState {
            case .failed, .cancelled: self.close(id)
            default: break
            }
        }
        let timeout = DispatchWorkItem { [weak self, weak client] in
            guard let self, let client, self.generation == run, self.clients[id] === client else { return }
            self.close(id)
        }
        client.timeout = timeout
        queue.asyncAfter(deadline: .now() + 5, execute: timeout)
        connection.start(queue: queue)
        receive(id, client: client, run: run, token: token)
    }

    private func receive(_ id: UUID, client: Client, run: UUID, token: String) {
        let remaining = DebugHTTPProtocol.maximumHeaderBytes + 1 - client.buffer.count
        guard remaining > 0 else { close(id); return }
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: remaining) { [weak self, weak client] data, _, complete, error in
            guard let self, let client, self.generation == run,
                  self.clients[id] === client, !client.responded else { return }
            if let data { client.buffer.append(data) }
            switch DebugHTTPProtocol.parse(client.buffer) {
            case .incomplete:
                guard error == nil, !complete else {
                    self.respond(DebugHTTPProtocol.errorResponse(DebugHTTPRejection(status: 400, reason: "Bad Request", message: "请求头未完整接收")),
                                 to: id, client: client, run: run)
                    return
                }
                self.receive(id, client: client, run: run, token: token)
            case .rejected(let rejection):
                self.respond(DebugHTTPProtocol.errorResponse(rejection), to: id, client: client, run: run)
            case .request(let request):
                if request.route != .dashboard, !DebugHTTPProtocol.isAuthorized(request.authorization, token: token) {
                    self.respond(DebugHTTPProtocol.errorResponse(DebugHTTPProtocol.unauthorized), to: id, client: client, run: run)
                    return
                }
                let response: Data
                switch request.route {
                case .dashboard:
                    response = DebugHTTPProtocol.response(contentType: "text/html; charset=utf-8", body: Data(Self.dashboardHTML.utf8))
                case .status:
                    response = DebugHTTPProtocol.response(contentType: "application/json; charset=utf-8", body: self.snapshotData)
                case .logs(let after):
                    response = self.jsonResponse(self.logObject(after: after))
                case .bundle:
                    var bundle = self.logObject(after: 0)
                    bundle["snapshot"] = (try? JSONSerialization.jsonObject(with: self.snapshotData)) ?? [:]
                    bundle["exportedAt"] = ISO8601DateFormatter().string(from: Date())
                    response = self.jsonResponse(bundle)
                }
                self.respond(response, to: id, client: client, run: run)
            }
        }
    }

    private func logObject(after: UInt64) -> [String: Any] {
        logs.object(after: after, sessionID: sessionID)
    }

    private func jsonResponse(_ object: [String: Any]) -> Data {
        guard let body = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return DebugHTTPProtocol.errorResponse(DebugHTTPRejection(status: 500, reason: "Internal Server Error", message: "无法生成诊断数据"))
        }
        return DebugHTTPProtocol.response(contentType: "application/json; charset=utf-8", body: body)
    }

    private func respond(_ data: Data, to id: UUID, client: Client, run: UUID) {
        client.responded = true
        client.connection.send(content: data, contentContext: .finalMessage, isComplete: true,
                               completion: .contentProcessed { [weak self, weak client] _ in
            guard let self, let client, self.generation == run, self.clients[id] === client else { return }
            self.close(id)
        })
    }

    private func close(_ id: UUID) {
        guard let client = clients.removeValue(forKey: id) else { return }
        client.timeout?.cancel()
        client.connection.stateUpdateHandler = nil
        client.connection.cancel()
    }

    deinit {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        for client in clients.values {
            client.timeout?.cancel()
            client.connection.stateUpdateHandler = nil
            client.connection.cancel()
        }
    }

    private static let dashboardHTML = #"""
    <!doctype html>
    <html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>CarLifePad 局域网调试</title>
    <style>
    :root{color-scheme:dark;font-family:system-ui,"Microsoft YaHei",sans-serif;background:#101824;color:#e9eff8}
    body{max-width:1100px;margin:auto;padding:24px}h1{font-size:26px;margin:0 0 8px}p{color:#a8bad1;line-height:1.6}
    section{background:#192538;border:1px solid #30425c;border-radius:14px;padding:18px;margin-top:16px}
    .row{display:flex;gap:10px;flex-wrap:wrap;align-items:center}input{flex:1;min-width:180px;background:#101824;color:inherit;border:1px solid #61738e;padding:11px;border-radius:8px}
    button{background:#6cb8ff;color:#091729;font-weight:600;border:0;border-radius:8px;padding:12px 16px;cursor:pointer}button.secondary{background:#344b6b;color:#e9eff8}
    .cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px}.card{background:#101824;border-radius:8px;padding:12px}.card span{display:block;font-size:13px;color:#a8bad1}.card strong{display:block;margin-top:8px;font-size:19px;overflow-wrap:anywhere}
    pre{white-space:pre-wrap;overflow-wrap:anywhere;font:13px/1.65 ui-monospace,Consolas,monospace;background:#101824;padding:14px;border-radius:8px;max-height:300px;overflow:auto}#logs{height:360px;max-height:50vh}#notice{min-height:24px;color:#a8bad1}.good{color:#88e2b1!important}.bad{color:#ffb6aa!important}summary{cursor:pointer}
    </style></head><body>
    <h1>CarLifePad 局域网调试</h1><p>只读状态与日志 · iPad 保持前台 · 电脑与 iPad 连接同一局域网<br>访问令牌只用于本页当前会话；关闭 iPad 调试后失效。接口使用局域网 HTTP，请仅在可信网络使用。</p>
    <section><label for="token">iPad 显示的访问令牌</label><div class="row" style="margin-top:10px"><input id="token" type="password" maxlength="128" autocomplete="off" spellcheck="false" placeholder="粘贴令牌"><button id="connect">连接 / 刷新</button><button id="export" class="secondary">下载诊断 JSON</button></div><p id="notice">填入令牌后连接。</p></section>
    <section><div class="cards"><div class="card"><span>连接阶段</span><strong id="phase">—</strong></div><div class="card"><span>接收字节</span><strong id="received">—</strong></div><div class="card"><span>视频包 / 解码帧</span><strong id="frames">—</strong></div><div class="card"><span>协商画面</span><strong id="resolution">—</strong></div></div><p id="message">等待状态。</p><details><summary>完整状态 JSON</summary><pre id="status">{}</pre></details></section>
    <section><div class="cards"><div class="card"><span>接收 / 解码 FPS</span><strong id="fps">—</strong></div><div class="card"><span>解码耗时 P50 / P90</span><strong id="latency">—</strong></div><div class="card"><span>等待 / 解码中帧数</span><strong id="queue">—</strong></div><div class="card"><span>最长排队耗时</span><strong id="queueAge">—</strong></div><div class="card"><span>解码恢复 / 错误</span><strong id="recoveries">—</strong></div><div class="card"><span>提交显示 / 替换待显示帧</span><strong id="display">—</strong></div><div class="card"><span>合并滑动 / 待发送事件</span><strong id="touch">—</strong></div><div class="card"><span>丢弃的待写日志</span><strong id="droppedLogs">—</strong></div></div><p>FPS 为最近采样窗口的速率。解码耗时为提交解码到输出的本地耗时；提交显示计数不代表物理屏幕刷新次数。静止画面不一定持续产生新帧。</p></section>
    <section><div class="row"><strong>实时日志</strong><span style="color:#a8bad1">每秒刷新，最多保留最近 500 条</span></div><pre id="logs" aria-live="off">等待日志。</pre></section>
    <script>
    (() => {
      "use strict";
      const byID = id => document.getElementById(id);
      let cursor = 0, sessionID = null, lines = [], revision = 0, timer = null, request = null;
      const tell = (text, ok = false) => { byID("notice").textContent = text; byID("notice").className = ok ? "good" : "bad"; };
      async function read(path, token, signal) {
        const response = await fetch(path, {headers:{Authorization:"Bearer " + token},cache:"no-store",credentials:"omit",redirect:"error",referrerPolicy:"no-referrer",signal});
        if (!response.ok) { const error = new Error(response.status === 401 ? "访问令牌无效或已失效，请从 iPad 重新复制。" : "接口返回 HTTP " + response.status); error.status = response.status; throw error; }
        return response.json();
      }
      function showLogs(data) {
        if (sessionID !== null && sessionID !== data.sessionID) { lines = []; cursor = 0; sessionID = data.sessionID; return; }
        sessionID = data.sessionID;
        if (data.truncated) lines.push("［部分较早日志已超出保留范围，或日志序列已重置］");
        for (const entry of data.logs || []) lines.push(String(entry.timestamp || "") + " " + String(entry.text || ""));
        cursor = data.latestSequence || 0;
        lines = lines.slice(-500);
        const box = byID("logs"), follow = box.scrollHeight - box.scrollTop - box.clientHeight < 60;
        box.textContent = lines.join("\n") || "暂无日志。";
        if (follow) box.scrollTop = box.scrollHeight;
      }
      function showStatus(data) {
        const value = data.receiver || data.snapshot || data;
        byID("phase").textContent = String(value.phase ?? "—");
        byID("received").textContent = String(value.receivedBytes ?? "—");
        byID("frames").textContent = String(value.videoPackets ?? "—") + " / " + String(value.decodedFrames ?? "—");
        byID("resolution").textContent = value.width && value.height ? value.width + " × " + value.height : "—";
        byID("message").textContent = String(value.message ?? "");
        const video = value.videoStatistics || {}, display = value.displayStatistics || {}, touch = value.touchStatistics || {};
        const number = (n, digits = 0) => typeof n === "number" && Number.isFinite(n) ? n.toFixed(digits) : "—";
        byID("fps").textContent = number(video.inputFPS, 1) + " / " + number(video.decodedFPS, 1);
        byID("latency").textContent = number(video.decodeP50Milliseconds, 1) + " / " + number(video.decodeP90Milliseconds, 1) + " ms";
        byID("queue").textContent = number(video.queuedFrames) + " / " + number(video.inFlightFrames);
        byID("queueAge").textContent = number(video.maxQueueWaitMilliseconds, 1) + " ms";
        byID("recoveries").textContent = number(video.recoveries) + " / " + number(video.decodeErrors);
        byID("display").textContent = number(display.submittedFrames) + " / " + number(display.replacedFrames);
        byID("touch").textContent = number(touch.coalescedMoves) + " / " + number(touch.pendingEvents);
        byID("droppedLogs").textContent = number(value.droppedDiagnosticEntries);
        byID("status").textContent = JSON.stringify(data, null, 2);
      }
      async function poll(run) {
        if (run !== revision) return;
        const token = byID("token").value.trim();
        if (!token) { tell("请填入 iPad 显示的访问令牌。"); return; }
        const controller = new AbortController(); request = controller;
        const deadline = setTimeout(() => controller.abort(), 4500);
        let retry = true;
        try {
          const [status, logs] = await Promise.all([read("/api/status", token, controller.signal), read("/api/logs?after=" + cursor, token, controller.signal)]);
          if (run !== revision) return;
          showStatus(status); showLogs(logs); tell("已连接 · " + new Date().toLocaleTimeString() + " 更新", true);
        } catch (error) {
          if (run !== revision) return;
          tell(error.name === "AbortError" ? "请求超时；确认 iPad 保持前台且网络可达。" : error.message);
          if (error.status === 401) retry = false;
        } finally {
          clearTimeout(deadline);
          if (run === revision) { request = null; if (retry) timer = setTimeout(() => poll(run), 1000); }
        }
      }
      function begin() { revision++; clearTimeout(timer); if (request) request.abort(); cursor = 0; sessionID = null; lines = []; byID("logs").textContent = "等待日志。"; poll(revision); }
      byID("connect").addEventListener("click", begin);
      byID("token").addEventListener("keydown", event => { if (event.key === "Enter") begin(); });
      byID("export").addEventListener("click", async () => {
        const token = byID("token").value.trim(); if (!token) { tell("请先填入访问令牌。"); return; }
        const controller = new AbortController(), deadline = setTimeout(() => controller.abort(), 4500);
        try { const bundle = await read("/api/bundle", token, controller.signal); const url = URL.createObjectURL(new Blob([JSON.stringify(bundle, null, 2)], {type:"application/json"})); const link = document.createElement("a"); link.href = url; link.download = "CarLifePad-diagnostics.json"; document.body.appendChild(link); link.click(); link.remove(); setTimeout(() => URL.revokeObjectURL(url), 1000); }
        catch (error) { tell(error.name === "AbortError" ? "诊断下载超时。" : error.message); } finally { clearTimeout(deadline); }
      });
      const initialToken = new URLSearchParams(location.hash.slice(1)).get("token");
      if (location.hash) history.replaceState(null, "", location.pathname);
      if (initialToken) { byID("token").value = initialToken; begin(); }
    })();
    </script></body></html>
    """#
}
