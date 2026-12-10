// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

@MainActor
struct ContentView: View {
    @ObservedObject var model: ReceiverModel
    @State private var showControls = true

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            ProjectionSurface(surface: model.projectionView)
                .ignoresSafeArea()
            if model.snapshot.phase != .streaming {
                setupPanel
            } else {
                VStack {
                    HStack {
                        Label("CarLifePad", systemImage: "car.side.fill")
                            .font(.headline)
                        Circle().fill(.green).frame(width: 7, height: 7)
                        Text("\(model.snapshot.width) × \(model.snapshot.height)")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Spacer()
                        Button { showControls.toggle() } label: {
                            Image(systemName: showControls ? "chevron.up" : "slider.horizontal.3")
                                .frame(width: 44, height: 44)
                        }
                    }
                    if showControls {
                        HStack(spacing: 16) {
                            Button(action: model.back) { Label("返回", systemImage: "arrow.uturn.backward") }
                            Button(action: model.home) { Label("主页", systemImage: "house") }
                            Spacer()
                            Button { model.showDiagnostics = true } label: { Label("日志", systemImage: "waveform.path.ecg") }
                            Button(role: .destructive, action: model.disconnect) { Label("断开", systemImage: "xmark.circle") }
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 12)
                .background(.ultraThinMaterial)
            }
        }
        .sheet(isPresented: $model.showDiagnostics) { diagnosticsPanel }
        .sheet(isPresented: Binding(get: { model.exportURL != nil }, set: { if !$0 { model.exportURL = nil } })) {
            if let url = model.exportURL { ShareSheet(items: [url]) }
        }
        .alert("日志导出失败", isPresented: Binding(get: { model.exportError != nil }, set: { if !$0 { model.exportError = nil } })) {
            Button("好") { model.exportError = nil }
        } message: { Text(model.exportError ?? "") }
    }

    private var setupPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("CarLifePad", systemImage: "car.side.fill").font(.largeTitle.bold())
                        Text("让 iPad 接收手机车联画面").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("实验版 \(model.appVersion)").font(.caption.bold()).padding(8)
                        .background(.orange.opacity(0.18), in: Capsule()).foregroundStyle(.orange)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.snapshot.phase.rawValue).font(.headline)
                    Text(model.snapshot.message).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding().background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                Text("1. 手机开热点，iPad 加入热点。\n2. 打开三星车联 → 百度 CarLife+，按无线连接页面的说明操作。\n3. 核对手机热点 IP，回到本应用前台再连接。热点开启不代表 CarLife 服务已启动。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("iPad 本机地址 · 不要填为手机 IP").font(.caption.bold())
                        Spacer()
                        Button("刷新", action: model.refreshNetworkInfo).font(.caption)
                    }
                    if model.localAddresses.isEmpty {
                        Text("未取得活动 IPv4，请检查 Wi-Fi 连接。")
                    } else {
                        ForEach(model.localAddresses) { address in
                            Text("\(address.interface)  \(address.address)")
                                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                    Text("手机开热点时，到 iPad 设置 → Wi-Fi → 当前热点 ⓘ 核对“路由器”地址；“IP 地址”是 iPad 自己的。路由器地址仅是手机地址候选，仍需手机启动 CarLife 服务。")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption).foregroundStyle(.secondary)
                .padding().background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                HStack {
                    TextField("手机 IPv4 地址", text: $model.phoneIP)
                        .keyboardType(.decimalPad).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("phoneIP")
                    if model.isDiscovering {
                        Button("停止发现", action: model.stopDiscovery).disabled(model.busy)
                    } else {
                        Button("监听发现", action: model.discover).disabled(model.busy)
                    }
                }
                if model.isDiscovering {
                    Label("正在被动监听 UDP 7999（20 秒）；这不会唤醒手机的车联服务。", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !model.candidates.isEmpty {
                    HStack {
                        Text("发现候选：").font(.caption)
                        ForEach(model.candidates, id: \.self) { address in
                            Button(address) { model.phoneIP = address }.font(.caption)
                        }
                    }
                }
                Picker("请求分辨率", selection: $model.resolution) {
                    Text("1280×720 · 推荐起步").tag("1280×720")
                    Text("1920×1080").tag("1920×1080")
                }.pickerStyle(.segmented).disabled(model.busy)
                HStack(spacing: 28) {
                    Toggle("连接 DATA 9440", isOn: $model.includeDataChannel)
                    Toggle("断线重试（最多 3 次）", isOn: $model.autoReconnect)
                }.font(.subheadline).disabled(model.busy)
                HStack(spacing: 14) {
                    Button(action: model.connect) { Label("连接手机", systemImage: "link").frame(minWidth: 120) }
                        .buttonStyle(.borderedProminent).disabled(model.busy)
                        .accessibilityIdentifier("connectPhone")
                    if model.busy {
                        Button("取消", role: .destructive, action: model.disconnect).buttonStyle(.bordered)
                    }
                    Spacer()
                    Button("诊断日志") { model.showDiagnostics = true }
                }
                DebugConnectionPanel(model: model)
                Text("使用三星 CarLife 1.0 协商流程。手机需先启动原生 CarLife 服务；已连接的蓝牙设备、首次使用同意页面会影响启动。iPad 显示与触控仍需实机验证，音频路由另测。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(28).frame(maxWidth: 740)
            .background(Color(white: 0.10), in: RoundedRectangle(cornerRadius: 24))
            .padding(24).frame(maxWidth: .infinity)
        }
    }

    private var diagnosticsPanel: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                DebugConnectionPanel(model: model).padding(.horizontal)
                Text("接收 \(model.snapshot.receivedBytes) B · 发送 \(model.snapshot.sentBytes) B · 视频包 \(model.snapshot.videoPackets) · 解码帧 \(model.snapshot.decodedFrames)")
                    .font(.caption.monospacedDigit()).padding(.horizontal)
                Text("先连接 CMD 7240；成功后连接媒体与触控通道。连接被拒绝时，需先核对手机地址和服务监听状态。")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
                ScrollView {
                    Text(model.logs.isEmpty ? "暂无日志" : model.logs.joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                }
            }
            .navigationTitle("连接诊断")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { model.showDiagnostics = false } }
                ToolbarItem(placement: .primaryAction) {
                    Button("导出") {
                        model.showDiagnostics = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.exportLogs() }
                    }
                }
            }
        }
    }
}

@MainActor
private struct ProjectionSurface: UIViewRepresentable {
    let surface: RemoteTouchContainerView
    func makeUIView(context: Context) -> RemoteTouchContainerView { surface }
    func updateUIView(_ uiView: RemoteTouchContainerView, context: Context) {}
}

@MainActor
private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
