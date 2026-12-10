// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

@MainActor
struct ContentView: View {
    private enum Page { case home, navigation, music, player, settings }
    @ObservedObject var model: ReceiverModel
    @StateObject private var yinLang = YinLangRemoteClient()
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isPhoneIPFocused: Bool
    @State private var showControls = false
    @State private var showManualConnection = false
    @State private var page: Page = .home
    @State private var controlsDismissTask: Task<Void, Never>?

    private var isStreaming: Bool { model.snapshot.phase == .streaming }
    private var isPresentingSheet: Bool { model.showDiagnostics || model.exportURL != nil || model.exportError != nil }
    private var isImmersive: Bool { page != .settings && !isPresentingSheet }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            ProjectionSurface(surface: model.projectionView)
                .ignoresSafeArea()
                .opacity(page == .navigation && isStreaming ? 1 : 0)
                .allowsHitTesting(page == .navigation && isStreaming && !isPresentingSheet)
            switch page {
            case .home:
                CarDashboardView(model: model, music: yinLang,
                    onNavigation: { navigate(.navigation) }, onMusic: { navigate(.music) },
                    onPlayer: { navigate(.player) }, onSettings: { navigate(.settings) })
            case .music:
                YinLangMusicScreen(client: yinLang, onClose: { navigate(.home) }, onPlayer: { navigate(.player) })
            case .player:
                YinLangPlayerScreen(client: yinLang, onClose: { navigate(.home) }, onMusic: { navigate(.music) })
            case .settings:
                VStack(spacing: 0) {
                    HStack {
                        Button { navigate(.home) } label: { Label("车机首页", systemImage: "chevron.left") }
                        Spacer()
                        Text("连接与设置").font(.headline)
                        Spacer()
                        Button("音浪播放器") { navigate(.player) }
                    }
                    .padding(.horizontal, 28).padding(.vertical, 12)
                    setupPanel
                }
                .background(Color(white: 0.055))
            case .navigation:
                if !isStreaming { navigationWaiting }
            }
        }
        // Keep a single persistent projection surface. Only the floating button
        // and its panel receive local taps; the rest stays available to UITouch.
        .overlay(alignment: .topTrailing) {
            if page == .navigation {
                projectionControls.padding(.top, 12).padding(.trailing, 20)
            }
        }
        .statusBar(hidden: isImmersive)
        .persistentSystemOverlays(isImmersive ? .hidden : .automatic)
        .onAppear {
            updateProjectionAppearance()
            model.startForegroundAutomation()
            yinLang.setForeground(scenePhase == .active)
            syncYinLangHost()
            syncPageState()
        }
        .onChange(of: model.snapshot.phase) { _ in
            updateProjectionAppearance()
            syncYinLangHost()
            syncPageState()
        }
        .onChange(of: model.snapshot.host) { _ in syncYinLangHost() }
        .onChange(of: model.showDiagnostics) { _ in scheduleControlsDismissal(); syncPageState() }
        .onChange(of: model.exportURL) { _ in scheduleControlsDismissal(); syncPageState() }
        .onChange(of: model.exportError) { _ in syncPageState() }
        .onChange(of: model.displayMode) { _ in scheduleControlsDismissal() }
        .onChange(of: page) { _ in syncPageState() }
        .onChange(of: scenePhase) { phase in
            scheduleControlsDismissal()
            yinLang.setForeground(phase == .active)
            syncPageState()
        }
        .onDisappear {
            cancelControlsDismissal()
            yinLang.setForeground(false)
            model.projectionView.remoteInputEnabled = false
            model.setNativeInterfaceVisible(false)
        }
        .sheet(isPresented: $model.showDiagnostics) { diagnosticsPanel }
        .sheet(isPresented: Binding(get: { model.exportURL != nil }, set: { if !$0 { model.exportURL = nil } })) {
            if let url = model.exportURL { ShareSheet(items: [url]) }
        }
        .alert("日志导出失败", isPresented: Binding(get: { model.exportError != nil }, set: { if !$0 { model.exportError = nil } })) {
            Button("好") { model.exportError = nil }
        } message: { Text(model.exportError ?? "") }
    }

    private var projectionControls: some View {
        VStack(alignment: .trailing, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { showControls.toggle() }
                scheduleControlsDismissal()
            } label: {
                Image(systemName: showControls ? "xmark" : "slider.horizontal.3")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .opacity(showControls ? 1 : 0.65)
            .accessibilityLabel(showControls ? "收起车联控制" : "打开车联控制")
            .accessibilityHint("显示返回、主页、音浪、日志和断开连接按钮")
            .accessibilityIdentifier("projectionControls")

            if showControls {
                ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Circle().fill(isStreaming ? Color.green : Color.orange).frame(width: 7, height: 7)
                        Text(isStreaming ? "已连接 CarLife" : "等待 CarLife").font(.headline)
                    }
                    Text("\(model.snapshot.width) × \(model.snapshot.height) · \(model.displayMode.title)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Picker("画面显示", selection: $model.displayMode) {
                        ForEach(VideoDisplayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("videoDisplayMode")
                    Text(displayModeExplanation)
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button {
                            model.back()
                            scheduleControlsDismissal()
                        } label: {
                            Label("返回", systemImage: "arrow.uturn.backward")
                                .frame(maxWidth: .infinity, minHeight: 28)
                        }
                        Button {
                            model.home()
                            scheduleControlsDismissal()
                        } label: {
                            Label("主页", systemImage: "house")
                                .frame(maxWidth: .infinity, minHeight: 28)
                        }
                    }
                    Button {
                        navigate(.player)
                    } label: {
                        Label("音浪", systemImage: "music.note")
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .accessibilityIdentifier("openYinLang")
                    Button { navigate(.home) } label: {
                        Label("车机首页", systemImage: "square.grid.2x2.fill")
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    Button {
                        cancelControlsDismissal()
                        model.showDiagnostics = true
                    } label: {
                        Label("诊断日志", systemImage: "waveform.path.ecg")
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    Button {
                        hideControls()
                    } label: {
                        Label("收起控制", systemImage: "arrow.up.left.and.arrow.down.right")
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    Button(role: .destructive) {
                        hideControls()
                        model.disconnect()
                    } label: {
                        Label("断开连接", systemImage: "xmark.circle")
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                }
                .buttonStyle(.bordered)
                .padding(16)
                }
                .frame(maxHeight: min(500, max(160, UIScreen.main.bounds.height - 110)))
                .frame(width: 292)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
    }

    private func updateProjectionAppearance() {
        hideControls()
        if isStreaming { dismissKeyboard() }
    }

    private func navigate(_ destination: Page) {
        dismissKeyboard()
        hideControls()
        page = destination
        syncPageState()
    }

    private func syncPageState() {
        model.projectionView.remoteInputEnabled = page == .navigation && isStreaming && !isPresentingSheet && scenePhase == .active
        yinLang.setMusicPageVisible(page == .music || page == .player)
        model.setNativeInterfaceVisible(page != .settings && scenePhase == .active)
    }

    private var navigationWaiting: some View {
        VStack(spacing: 22) {
            Image(systemName: "car.side.fill").font(.system(size: 54)).foregroundStyle(.cyan)
            Text("等待手机车联").font(.largeTitle.bold())
            Text(model.snapshot.message).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text("请打开手机三星车联的无线连接，服务就绪后自动显示导航画面。")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 16) {
                Button("回到车机首页") { navigate(.home) }.buttonStyle(.bordered)
                Button("连接设置") { navigate(.settings) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.055))
    }

    private func syncYinLangHost() {
        guard isStreaming else { return }
        yinLang.useCarLifeHost(model.snapshot.host)
    }

    private var displayModeExplanation: String {
        switch model.displayMode {
        case .fill: return "画面完整铺满屏幕；比例不同时会拉伸。"
        case .fit: return "保持比例和全部内容；比例不同时有黑边。"
        case .crop: return "保持比例铺满；画面边缘和按钮可能被裁切。"
        }
    }

    private func dismissKeyboard() {
        isPhoneIPFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func hideControls() {
        cancelControlsDismissal()
        withAnimation(.easeInOut(duration: 0.18)) { showControls = false }
    }

    private func cancelControlsDismissal() {
        controlsDismissTask?.cancel()
        controlsDismissTask = nil
    }

    private func scheduleControlsDismissal() {
        cancelControlsDismissal()
        guard page == .navigation, isStreaming, showControls, !isPresentingSheet, scenePhase == .active,
              !UIAccessibility.isVoiceOverRunning else { return }
        controlsDismissTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 5_000_000_000) }
            catch { return }
            guard !Task.isCancelled, isStreaming, !isPresentingSheet else { return }
            hideControls()
        }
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
                Toggle("打开 App 自动发现并连接", isOn: Binding(
                    get: { model.automaticallyConnect },
                    set: { model.setAutomaticallyConnect($0) }))
                Label(model.automaticStatus, systemImage: model.automaticPaused ? "pause.circle" : "wifi")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("iPad 与手机连接同一 Wi-Fi，或让 iPad 加入手机热点。保持本应用在前台，打开手机三星车联的无线连接；服务就绪后会自动尝试连接，并记住成功设备。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("手动 IP 与网络信息（备用）", isExpanded: $showManualConnection) {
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
                            .focused($isPhoneIPFocused)
                            .accessibilityIdentifier("phoneIP")
                        if model.isDiscovering {
                            Button("停止发现", action: model.stopDiscovery).disabled(model.busy)
                        } else {
                            Button("监听发现", action: model.discover).disabled(model.busy)
                        }
                    }
                    if model.isDiscovering {
                        Label("正在监听手机发现广播；手机需先打开车联无线连接。", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !model.candidates.isEmpty {
                        HStack {
                            Text("发现候选：").font(.caption)
                            ForEach(model.candidates, id: \.self) { address in
                                Button(address) { model.connect(to: address) }.font(.caption).disabled(model.busy)
                            }
                        }
                    }
                }
                Picker("请求分辨率", selection: $model.resolution) {
                    Text("自动适配 iPad").tag("自动适配 iPad")
                    Text("1280×720 · 16:9").tag("1280×720")
                    Text("1920×1080").tag("1920×1080")
                }.pickerStyle(.segmented).disabled(model.busy)
                if model.resolution == "自动适配 iPad" {
                    Text("本次请求 \(model.selectedVideoResolution.label)。手机可能返回固定的 16:9 画面；默认保持正确比例和全部按钮，也可在右上角切换为等比例裁剪铺满。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("连接 DATA 9440", isOn: $model.includeDataChannel)
                    .font(.subheadline).disabled(model.busy)
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("声音由手机蓝牙播放", isOn: $model.phoneBluetoothAudio)
                        .disabled(model.busy)
                    Text("手机先连接汽车蓝牙并启用媒体音频；还需在投屏内三星车联的声音设置中开启“蓝牙通道”。此选项在下次连接生效，iPad 只显示画面。关闭后恢复独立音频通道，当前 iPad 仍不播放声音。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 14) {
                    Button(action: model.retryAutomaticConnection) {
                        Label(model.automaticPaused ? "继续自动连接" : "立即查找连接", systemImage: "wifi")
                    }
                    .buttonStyle(.borderedProminent).disabled(model.busy)
                    .accessibilityIdentifier("automaticConnect")
                    if showManualConnection || !model.automaticallyConnect {
                        Button {
                            dismissKeyboard()
                            model.connect()
                        } label: { Label("按此 IP 连接", systemImage: "link") }
                            .buttonStyle(.bordered).disabled(model.busy || model.phoneIP.isEmpty)
                            .accessibilityIdentifier("connectPhone")
                    }
                    if model.busy || (model.automaticallyConnect && !model.automaticPaused) {
                        Button("暂停", role: .destructive, action: model.disconnect).buttonStyle(.bordered)
                    }
                    Spacer()
                    Button("诊断日志") { model.showDiagnostics = true }
                }
                YinLangRemoteCard(client: yinLang, showsPlayback: false)
                DebugConnectionPanel(model: model)
                Text("默认完整等比例显示，点右上角可切换裁剪铺满。自动连接在本应用前台工作；手动断开会暂停，点击“继续自动连接”恢复。三星车联服务需由手机启动，本应用不能从局域网唤醒它。")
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
                Text("请求 \(model.requestedVideoSize) · 实际 \(model.snapshot.width)×\(model.snapshot.height) · \(model.displayMode.title)")
                    .font(.caption.monospacedDigit()).padding(.horizontal)
                Text(model.snapshot.requestsPhoneBluetooth ? "音频：手机蓝牙模式（连接时协商，实际出声请在手机/汽车确认）" : "音频：独立通道（iPad 当前静音）")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
                Text(String(format: "收流 %.1f / 解码 %.1f FPS · 解码 P50 %.1f / P90 %.1f ms",
                            model.snapshot.video.inputFPS, model.snapshot.video.decodedFPS,
                            model.snapshot.video.decodeP50Milliseconds, model.snapshot.video.decodeP90Milliseconds))
                    .font(.caption.monospacedDigit()).padding(.horizontal)
                Text("视频排队 \(model.snapshot.video.queuedFrames) 帧 / \(model.snapshot.video.queuedBytes) B · 解码中 \(model.snapshot.video.inFlightFrames) · 恢复 \(model.snapshot.video.recoveries) · 丢帧 \(model.snapshot.video.droppedFrames) · 解码错误 \(model.snapshot.video.decodeErrors) · 触控合并 \(model.snapshot.coalescedTouchMoves) / 待发 \(model.snapshot.pendingTouchEvents)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).padding(.horizontal)
                Text("先连接 CMD 7240；成功后连接媒体与触控通道。连接被拒绝时，需先核对手机地址和服务监听状态。")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
                ScrollView {
                    Text(model.logs.isEmpty ? "暂无日志" : model.logs.joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                }
            }
            .navigationTitle("连接诊断")
            .statusBar(hidden: false)
            .persistentSystemOverlays(.automatic)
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
