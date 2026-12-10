// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

@MainActor
struct DebugConnectionPanel: View {
    @ObservedObject var model: ReceiverModel
    @State private var showToken = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Windows 局域网调试", systemImage: "desktopcomputer")
                    .font(.headline)
                Spacer()
                if model.debugState.isRunning || model.debugState.isStarting {
                    Button("关闭调试", action: model.stopDebugServer).buttonStyle(.bordered)
                } else {
                    Button("开启调试", action: model.startDebugServer).buttonStyle(.bordered)
                }
            }
            Text(model.debugState.message).font(.subheadline)
                .foregroundStyle(model.debugState.isRunning ? Color.green : Color.secondary)
            if model.debugState.isRunning {
                Text("Windows 与 iPad 接入同一局域网，浏览器打开下方地址，然后输入访问密钥。")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(model.debugAddresses, id: \.self) { address in
                    HStack {
                        Text(address).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Button("复制调试链接") { model.copyDebugAddress(address) }.font(.caption)
                    }
                }
                if model.debugAddresses.isEmpty {
                    Text("没有活动 IPv4 地址，请检查 iPad 的 Wi-Fi。")
                        .font(.caption).foregroundStyle(.orange)
                }
                HStack {
                    Button("复制密钥", action: model.copyDebugToken).font(.caption)
                    Button(showToken ? "隐藏密钥" : "显示密钥") { showToken.toggle() }.font(.caption)
                }
                if showToken, let token = model.debugState.token {
                    Text(token).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
            }
            Text("只读查看状态与日志。每次开启使用新密钥；仅在可信 Wi-Fi 使用，iPad 进入后台后自动关闭。手机无线 ADB 需在三星开发者选项中另行开启。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding().background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
        .onChange(of: model.debugState.isRunning) { if !$0 { showToken = false } }
    }
}
