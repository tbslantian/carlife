// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// Browses the phone's own playback queue and favorites; selecting a row plays on the phone.
@MainActor
struct YinLangMusicScreen: View {
    @ObservedObject var client: YinLangRemoteClient
    var onClose: () -> Void
    var onPlayer: () -> Void
    @State private var section = MusicSection.queue

    private enum MusicSection: String, CaseIterable, Identifiable {
        case queue = "播放列表"
        case favorites = "我喜欢"
        var id: String { rawValue }
    }

    var body: some View {
        ZStack {
            YinLangPlayerBackdrop(image: client.artwork)
            VStack(alignment: .leading, spacing: 22) {
                header
                HStack(alignment: .top, spacing: 32) {
                    sidebar.frame(width: 246)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(section.rawValue).font(.system(size: 26, weight: .bold))
                            Spacer()
                            Text(countLabel).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.4))
                        }
                        if !client.isConnected {
                            Label("手机暂未连接，列表操作已暂停", systemImage: "wifi.slash")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(.orange.opacity(0.85))
                        } else if !client.libraryMessage.isEmpty {
                            Text(client.libraryMessage).font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.orange.opacity(0.85))
                        }
                        listContent
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .padding(.horizontal, 36)
                .padding(.bottom, 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack {
            Button(action: onClose) {
                Label("车机首页", systemImage: "chevron.left")
                    .font(.system(size: 17, weight: .medium)).frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            Text("音浪").font(.system(size: 18, weight: .semibold))
            Spacer()
            Button(action: onPlayer) {
                Label("播放器", systemImage: "waveform")
                    .font(.system(size: 17, weight: .medium)).frame(minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 28).padding(.top, 8)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 28) {
            Button(action: onPlayer) {
                VStack(alignment: .leading, spacing: 14) {
                    YinLangLargeArtwork(image: client.artwork).frame(width: 148, height: 148)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(client.status?.hasTrack == true ? (client.status?.title ?? "") : "还没有正在播放的歌曲")
                            .font(.system(size: 18, weight: .semibold)).lineLimit(2)
                        Text(client.status?.artist.isEmpty == false ? (client.status?.artist ?? "") : "从手机音浪开始播放")
                            .font(.system(size: 14)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                    }
                    Label("进入播放器", systemImage: "arrow.up.right")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            VStack(spacing: 6) {
                ForEach(MusicSection.allCases) { value in
                    Button { section = value } label: {
                        HStack(spacing: 12) {
                            Image(systemName: value == .queue ? "music.note.list" : "heart")
                                .font(.system(size: 19, weight: .medium)).frame(width: 26)
                            Text(value.rawValue).font(.system(size: 17, weight: .semibold))
                            Spacer()
                        }
                        .padding(.horizontal, 14).frame(height: 54)
                        .background(section == value ? Color.white.opacity(0.12) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(section == value ? 1 : 0.55))
                }
            }
            Spacer(minLength: 0)
            Label("在手机上播放", systemImage: "hifispeaker.fill")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.35))
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private var countLabel: String {
        switch section {
        case .queue: return client.queue.map { "\($0.items.count) 首" } ?? ""
        case .favorites: return client.favorites.map { "\($0.items.count) 首" } ?? ""
        }
    }

    @ViewBuilder private var listContent: some View {
        switch section {
        case .queue:
            if let queue = client.queue {
                if queue.items.isEmpty {
                    emptyState(icon: "music.note.list", title: "播放列表还是空的", subtitle: "在手机音浪选择歌曲，播放列表会同步到这里。")
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 2) {
                            ForEach(queue.items) { item in
                                Button {
                                    Task { await client.selectQueueItem(item) }
                                } label: {
                                    musicRow(number: item.index + 1, title: item.title, artist: item.artist, current: item.isCurrent)
                                }
                                .buttonStyle(.plain).disabled(!client.isConnected || client.isBusy)
                                .accessibilityLabel((item.isCurrent ? "正在播放，" : "播放，") + item.title)
                            }
                            if queue.truncated { truncatedNotice }
                        }
                    }
                }
            } else {
                emptyState(icon: "music.note.list", title: client.isConnected
                           ? (client.libraryMessage.isEmpty ? "正在同步播放列表" : "暂未取得播放列表") : "等待手机连接",
                           subtitle: "这里显示手机音浪的当前播放列表。")
            }
        case .favorites:
            if let favorites = client.favorites {
                if favorites.items.isEmpty {
                    emptyState(icon: "heart", title: "还没有喜欢的歌曲", subtitle: "在手机音浪收藏歌曲后，会同步显示在这里。")
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(favorites.items.enumerated()), id: \.element.id) { index, item in
                                Button {
                                    Task { await client.playFavorite(item) }
                                } label: {
                                    musicRow(number: index + 1, title: item.title, artist: item.artist, current: false)
                                }
                                .buttonStyle(.plain).disabled(!client.isConnected || client.isBusy)
                                .accessibilityLabel("播放喜欢的歌曲，" + item.title)
                            }
                            if favorites.truncated { truncatedNotice }
                        }
                    }
                }
            } else {
                emptyState(icon: "heart", title: client.isConnected
                           ? (client.libraryMessage.isEmpty ? "正在同步喜欢的歌曲" : "暂未取得喜欢的歌曲") : "等待手机连接",
                           subtitle: "收藏保存在手机音浪，iPad 只显示与遥控播放。")
            }
        }
    }

    private func musicRow(number: Int, title: String, artist: String, current: Bool) -> some View {
        HStack(spacing: 16) {
            ZStack {
                if current { Image(systemName: "waveform").font(.system(size: 17, weight: .semibold)) }
                else { Text(String(format: "%02d", number)).font(.system(size: 13, weight: .medium, design: .monospaced)) }
            }
            .foregroundStyle(current ? Color(red: 0.57, green: 0.84, blue: 0.79) : .white.opacity(0.3))
            .frame(width: 30)
            VStack(alignment: .leading, spacing: 7) {
                Text(title.isEmpty ? "未命名歌曲" : title).font(.system(size: 18, weight: current ? .bold : .medium)).lineLimit(1)
                if !artist.isEmpty { Text(artist).font(.system(size: 14)).foregroundStyle(.white.opacity(0.45)).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "play.fill")
                .font(.system(size: 14)).foregroundStyle(.white.opacity(current ? 0.8 : 0.3)).frame(width: 32)
        }
        .padding(.horizontal, 16).frame(minHeight: 78)
        .background(current ? Color.white.opacity(0.07) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
    }

    private func emptyState(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.28))
            Text(title).font(.system(size: 19, weight: .semibold)).foregroundStyle(.white.opacity(0.65))
            Text(subtitle).font(.system(size: 14)).foregroundStyle(.white.opacity(0.4)).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var truncatedNotice: some View {
        Text("仅显示当前可用的一部分歌曲，完整列表请在手机查看。")
            .font(.caption).foregroundStyle(.white.opacity(0.4)).padding(.vertical, 16)
    }
}
