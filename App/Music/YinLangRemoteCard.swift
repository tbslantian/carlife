// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

/// A remote for the user's paired YinLang player. Audio stays on the phone.
@MainActor
struct YinLangRemoteCard: View {
    @ObservedObject var client: YinLangRemoteClient
    var showsPlayback = true
    @State private var showPairing = false
    @State private var pairingLink = ""
    @State private var pairingError: String?
    @State private var isPairing = false
    @State private var confirmUnpair = false
    @FocusState private var isPairingFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label(showsPlayback ? "音浪" : "音浪配对", systemImage: "music.note").font(.title2.bold())
                Spacer()
                if client.isPaired {
                    Button("重新配对") { showPairing.toggle() }
                        .buttonStyle(.bordered)
                }
            }

            Label(client.connectionMessage, systemImage: client.isConnected ? "wifi" : "wifi.slash")
                .font(.subheadline)
                .foregroundStyle(client.isConnected ? Color.green : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if client.isPaired && showsPlayback {
                playback
            }

            Label("声音由手机播放到汽车蓝牙；iPad 只显示和遥控。", systemImage: "hifispeaker.fill")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !client.isPaired || showPairing {
                pairing
            }
        }
        .padding(20)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
        .alert("解除音浪配对？", isPresented: $confirmUnpair) {
            Button("取消", role: .cancel) {}
            Button("解除配对", role: .destructive) {
                client.unpair()
                pairingLink = ""
                pairingError = nil
                showPairing = false
            }
        } message: {
            Text("将移除这台 iPad 保存的配对信息，手机上的播放会继续。")
        }
    }

    private var playback: some View {
        VStack(spacing: 18) {
            HStack(alignment: .center, spacing: 18) {
                artwork
                VStack(alignment: .leading, spacing: 6) {
                    Text(trackTitle)
                        .font(.title3.weight(.semibold))
                        .lineLimit(3)
                    if let state = client.status, state.hasTrack {
                        if !state.artist.isEmpty {
                            Text(state.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        }
                        if !state.album.isEmpty {
                            Text(state.album).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Text(!client.isConnected ? "上次播放信息" :
                             (state.preparing ? "正在准备播放…" : (state.playing ? "正在播放" : "已暂停")))
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("在手机音浪中选择歌曲，即可在这里查看和控制。")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let state = client.status, state.hasTrack, state.durationMs > 0 {
                VStack(spacing: 7) {
                    ProgressView(value: Double(max(0, min(state.positionMs, state.durationMs))),
                                 total: Double(state.durationMs))
                        .accessibilityLabel("播放进度")
                    HStack {
                        Text(time(state.positionMs))
                        Spacer()
                        Text(time(state.durationMs))
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 20) {
                commandButton("上一首", symbol: "backward.end.fill", command: "previous",
                              enabled: client.status?.canPrevious == true)
                commandButton(wantsPause ? "暂停" : "播放",
                              symbol: wantsPause ? "pause.fill" : "play.fill",
                              command: wantsPause ? "pause" : "play",
                              enabled: client.status?.hasTrack == true, primary: true)
                commandButton("下一首", symbol: "forward.end.fill", command: "next",
                              enabled: client.status?.canNext == true)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var artwork: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.07))
            if let image = client.artwork {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 32)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 100, height: 100)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityHidden(true)
    }

    private var trackTitle: String {
        guard let state = client.status, state.hasTrack else { return "等待手机音浪" }
        return state.title.isEmpty ? "正在播放的歌曲" : state.title
    }

    private var wantsPause: Bool { client.status?.playing == true || client.status?.preparing == true }

    private func commandButton(_ title: String, symbol: String, command: String,
                               enabled: Bool, primary: Bool = false) -> some View {
        Button {
            Task { await client.send(command) }
        } label: {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: primary ? 28 : 22, weight: .semibold))
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
        }
        .buttonStyle(.bordered)
        .tint(primary ? .cyan : .gray)
        .disabled(!enabled || !client.isConnected || client.isBusy || isPairing)
        .accessibilityLabel(title)
        .accessibilityIdentifier("yinLang_\(command)")
    }

    private var pairing: some View {
        VStack(alignment: .leading, spacing: 12) {
            if client.isPaired { Divider() }
            Text(client.isPaired ? "更新配对" : "首次配对").font(.headline)
            Text("手机音浪 → 设置 → CarLifePad 遥控，开启后复制配对链接，在下方粘贴。两台设备需要连接同一 Wi-Fi 或手机热点。")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("粘贴音浪配对链接", text: $pairingLink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
                .focused($isPairingFocused)
                .privacySensitive()
                .disabled(isPairing)
                .accessibilityIdentifier("yinLangPairingLink")
                .onChange(of: pairingLink) { _ in pairingError = nil }
            HStack(spacing: 12) {
                PasteButton(payloadType: String.self) { strings in
                    pairingLink = String((strings.first ?? "").prefix(2048))
                    pairingError = nil
                }
                .buttonStyle(.bordered)
                .disabled(isPairing)
                Button {
                    isPairingFocused = false
                    isPairing = true
                    pairingError = nil
                    Task {
                        do {
                            try await client.pair(link: pairingLink)
                            pairingLink = ""
                            showPairing = false
                        } catch {
                            pairingError = error is LocalizedError
                                ? error.localizedDescription
                                : "配对未完成，请检查链接、手机遥控开关和 Wi-Fi 连接。"
                        }
                        isPairing = false
                    }
                } label: {
                    if isPairing { ProgressView() }
                    else { Label("验证并配对", systemImage: "link") }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isPairing || client.isBusy || pairingLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("yinLangPair")
                Spacer()
            }
            if let error = pairingError {
                Text(error).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("配对后自动连接已配对手机。手机音浪需保持运行；重新配对后使用新链接。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if client.isPaired {
                Button("解除本机配对", role: .destructive) { confirmUnpair = true }
                    .buttonStyle(.bordered).disabled(isPairing)
            }
        }
    }

    private func time(_ milliseconds: Int) -> String {
        let seconds = max(0, milliseconds) / 1000
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
