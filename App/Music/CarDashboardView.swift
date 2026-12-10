// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

/// Local home for the receiver. CarLife stays a separate, complete navigation view.
@MainActor
struct CarDashboardView: View {
    @ObservedObject var model: ReceiverModel
    @ObservedObject var music: YinLangRemoteClient
    var onNavigation: () -> Void
    var onMusic: () -> Void
    var onPlayer: () -> Void
    var onSettings: () -> Void

    private let accent = Color(red: 0.47, green: 0.83, blue: 0.94)
    private var carConnected: Bool { model.snapshot.phase == .streaming }
    private var wantsPause: Bool { music.status?.playing == true || music.status?.preparing == true }
    private var hasTrack: Bool { music.status?.hasTrack == true }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 650 || geometry.size.width < 1050
            let cardHeight = max(350, geometry.size.height - (compact ? 145 : 166))
            ZStack {
                LinearGradient(colors: [Color(red: 0.065, green: 0.087, blue: 0.12),
                                        Color(red: 0.025, green: 0.037, blue: 0.055)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
                Circle().fill(accent.opacity(0.07)).frame(width: 560, height: 560)
                    .blur(radius: 90).offset(x: geometry.size.width * 0.36, y: -260)
                    .allowsHitTesting(false)
                HStack(spacing: compact ? 20 : 28) {
                    navigationRail(compact: compact)
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: compact ? 18 : 25) {
                            topLine
                            HStack(alignment: .top, spacing: compact ? 18 : 24) {
                                navigationCard(compact: compact)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: cardHeight)
                                musicCard(compact: compact)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: cardHeight)
                            }
                            footer
                        }
                        .padding(.vertical, compact ? 12 : 20)
                    }
                }
                .padding(.leading, compact ? 14 : 20)
                .padding(.trailing, compact ? 24 : 32)
                .padding(.vertical, 12)
            }
        }
        .foregroundStyle(.white)
    }

    private var topLine: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("驾驶空间").font(.system(size: 23, weight: .semibold))
            Text("CARLIFEPAD").font(.system(size: 10, weight: .medium, design: .rounded))
                .tracking(2.4).foregroundStyle(.white.opacity(0.28))
            Spacer()
            HStack(spacing: 7) {
                Circle().fill(carConnected ? accent : Color.white.opacity(0.35)).frame(width: 6, height: 6)
                Text(carConnected ? "车联已连接" : "等待车联")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.62))
        }
    }

    private func navigationRail(compact: Bool) -> some View {
        VStack(spacing: compact ? 16 : 26) {
            ZStack {
                RoundedRectangle(cornerRadius: 15).fill(accent.opacity(0.12))
                    .frame(width: 48, height: 48)
                Image(systemName: "car.side.fill").font(.system(size: 23, weight: .medium))
                    .foregroundStyle(accent)
            }
            .padding(.top, 14)
            Spacer(minLength: 4)
            railButton("首页", symbol: "square.grid.2x2.fill", selected: true) {}
            railButton("音乐", symbol: "music.note", action: onMusic)
            railButton("导航", symbol: "location.north.line.fill", action: onNavigation)
            Spacer(minLength: 4)
            railButton("设置", symbol: "slider.horizontal.3", action: onSettings)
                .padding(.bottom, 14)
        }
        .frame(width: compact ? 72 : 88)
        .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 25))
        .overlay(RoundedRectangle(cornerRadius: 25).strokeBorder(.white.opacity(0.045)))
    }

    private func railButton(_ title: String, symbol: String, selected: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 22, weight: .medium))
                    .frame(height: 25)
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(selected ? accent : .white.opacity(0.47))
            .frame(width: 58, height: 65)
            .background(selected ? accent.opacity(0.09) : .clear,
                        in: RoundedRectangle(cornerRadius: 17))
            .contentShape(RoundedRectangle(cornerRadius: 17))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dashboard_\(title)")
    }

    private func navigationCard(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                        .font(.system(size: compact ? 68 : 88, weight: .light, design: .rounded))
                        .monospacedDigit().tracking(-3)
                        .minimumScaleFactor(0.6).lineLimit(1)
                    Text(context.date, format: .dateTime.month(.wide).day().weekday(.wide)
                        .locale(Locale(identifier: "zh_CN")))
                        .font(.system(size: compact ? 14 : 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.48))
                }
            }
            Spacer(minLength: 22)
            HStack(spacing: 10) {
                Image(systemName: "location.north.line.fill")
                    .font(.system(size: 17, weight: .medium)).foregroundStyle(accent)
                Text("下一程，从这里出发").font(.system(size: compact ? 17 : 20, weight: .semibold))
            }
            Text(carConnected ? "打开手机车联导航，继续你的行程。" : "打开手机三星车联，连接就绪后进入导航。")
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.46))
                .lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            Button(action: onNavigation) {
                HStack {
                    Text(carConnected ? "进入导航" : "查看车联连接")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 18).frame(height: 54)
                .background(accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 17))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("dashboard_openNavigation")
            .padding(.top, compact ? 21 : 28)
        }
        .padding(compact ? 24 : 32)
        .background(
            LinearGradient(colors: [.white.opacity(0.045), .white.opacity(0.015)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.055)))
    }

    private func musicCard(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 21 : 28) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "waveform").foregroundStyle(accent)
                    Text("音浪").fontWeight(.semibold)
                }
                .font(.system(size: 15))
                Spacer()
                Text(musicConnectionLabel)
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.43))
            }
            Button(action: hasTrack ? onPlayer : onMusic) {
                HStack(alignment: .center, spacing: compact ? 17 : 22) {
                    artwork(size: compact ? 116 : 156)
                    VStack(alignment: .leading, spacing: 9) {
                        Text(trackTitle)
                            .font(.system(size: compact ? 20 : 23, weight: .semibold))
                            .lineLimit(3).multilineTextAlignment(.leading)
                            .foregroundStyle(.white.opacity(0.94))
                        Text(hasTrack ? (music.status?.artist ?? "") : "打开音浪，选择一首歌")
                            .font(.system(size: 13)).foregroundStyle(.white.opacity(0.48)).lineLimit(2)
                        if hasTrack, let album = music.status?.album, !album.isEmpty {
                            Text(album).font(.system(size: 11)).foregroundStyle(.white.opacity(0.27)).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasTrack ? "打开音浪播放器" : "打开音浪主页")
            Spacer(minLength: 0)
            if hasTrack, let state = music.status, state.durationMs > 0 {
                VStack(spacing: 8) {
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.09))
                            Capsule().fill(accent.opacity(0.8))
                                .frame(width: bar.size.width * CGFloat(min(1, max(0, Double(state.positionMs) / Double(state.durationMs)))))
                        }
                    }.frame(height: 3)
                    HStack {
                        Text(time(state.positionMs))
                        Spacer()
                        Text(time(state.durationMs))
                    }
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit().foregroundStyle(.white.opacity(0.33))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("播放进度 \(time(state.positionMs))，总时长 \(time(state.durationMs))")
            }
            HStack(spacing: compact ? 20 : 30) {
                control("上一首", symbol: "backward.end.fill", command: "previous",
                        enabled: music.status?.canPrevious == true)
                control(wantsPause ? "暂停" : "播放", symbol: wantsPause ? "pause.fill" : "play.fill",
                        command: wantsPause ? "pause" : "play", enabled: hasTrack, prominent: true)
                control("下一首", symbol: "forward.end.fill", command: "next",
                        enabled: music.status?.canNext == true)
                Spacer(minLength: 0)
                Button(action: music.isPaired ? onMusic : onSettings) {
                    Image(systemName: music.isPaired ? "music.note.list" : "link")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white.opacity(0.53))
                        .frame(width: 46, height: 54)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(music.isPaired ? "打开音浪主页" : "配对手机音浪")
            }
            if !music.isPaired {
                Button(action: onSettings) {
                    HStack(spacing: 6) {
                        Text("配对手机音浪").font(.system(size: 12, weight: .medium))
                        Image(systemName: "arrow.right").font(.system(size: 10, weight: .medium))
                    }.foregroundStyle(accent)
                }.buttonStyle(.plain)
            } else if !music.isConnected {
                Text("正在等待已配对的手机音浪")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.34))
            }
        }
        .padding(compact ? 24 : 30)
        .background(
            LinearGradient(colors: [Color(red: 0.115, green: 0.16, blue: 0.20),
                                    Color(red: 0.069, green: 0.095, blue: 0.13)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.07)))
    }

    private func artwork(size: CGFloat) -> some View {
        ZStack {
            LinearGradient(colors: [accent.opacity(0.18), .white.opacity(0.025)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image = music.artwork, hasTrack {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "waveform").font(.system(size: size * 0.32, weight: .ultraLight))
                    .foregroundStyle(accent.opacity(0.65))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.22), radius: 20, y: 9)
        .accessibilityHidden(true)
    }

    private func control(_ label: String, symbol: String, command: String,
                         enabled: Bool, prominent: Bool = false) -> some View {
        Button {
            Task { await music.send(command) }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: prominent ? 24 : 20, weight: .semibold))
                .foregroundStyle(prominent ? Color(red: 0.05, green: 0.12, blue: 0.16) : .white.opacity(0.8))
                .frame(width: prominent ? 62 : 46, height: prominent ? 62 : 54)
                .background(prominent ? accent : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled || !music.isConnected || music.isBusy)
        .opacity(enabled && music.isConnected ? 1 : 0.25)
        .accessibilityLabel(label)
        .accessibilityIdentifier("dashboard_\(command)")
    }

    private var footer: some View {
        HStack(spacing: 7) {
            Image(systemName: "hifispeaker.fill").font(.system(size: 10))
            Text("声音由手机当前音频设备播放").font(.system(size: 11))
            Spacer()
        }
        .foregroundStyle(.white.opacity(0.28))
        .padding(.horizontal, 5)
    }

    private var trackTitle: String {
        guard hasTrack else { return "让喜欢的音乐，\n陪你一路" }
        let title = music.status?.title ?? ""
        return title.isEmpty ? "正在播放" : title
    }

    private var musicConnectionLabel: String {
        guard music.isPaired else { return "尚未配对" }
        guard music.isConnected else { return "等待手机" }
        guard hasTrack else { return "已连接" }
        if music.status?.preparing == true { return "正在准备" }
        return wantsPause ? "正在播放" : "已暂停"
    }

    private func time(_ milliseconds: Int) -> String {
        let seconds = max(0, milliseconds) / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
