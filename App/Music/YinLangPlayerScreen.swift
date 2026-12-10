// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

/// The native iPad presentation of the phone's player. No local audio engine is created.
@MainActor
struct YinLangPlayerScreen: View {
    @ObservedObject var client: YinLangRemoteClient
    var onClose: () -> Void
    var onMusic: () -> Void
    @State private var scrubMilliseconds = 0.0
    @State private var isScrubbing = false
    @State private var scrubTrackRevision: String?
    @State private var showsLyrics = true

    private var position: Int { client.status?.positionMs ?? 0 }
    private var duration: Int { max(0, client.status?.durationMs ?? 0) }
    private var wantsPause: Bool { client.status?.playing == true || client.status?.preparing == true }
    private var canControl: Bool { client.isConnected && !client.isBusy && client.status?.hasTrack == true }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 650
            let coverSide = max(140, min(geometry.size.width * 0.33, geometry.size.height - (compact ? 245 : 290)))
            ZStack {
                YinLangPlayerBackdrop(image: client.artwork)
                VStack(spacing: 0) {
                    header
                    HStack(alignment: .center, spacing: compact ? 30 : 52) {
                        VStack(alignment: .leading, spacing: compact ? 16 : 22) {
                            YinLangLargeArtwork(image: client.artwork)
                                .frame(width: coverSide, height: coverSide)
                            if showsLyrics { metadata }
                        }
                        .frame(width: coverSide, alignment: .leading)
                        VStack(spacing: compact ? 16 : 24) {
                            if showsLyrics {
                                YinLangSynchronizedLyrics(client: client)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                Spacer(minLength: 0)
                                metadata
                                Spacer(minLength: 0)
                            }
                            transport
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.horizontal, compact ? 32 : 48)
                    .padding(.top, compact ? 8 : 16)
                    .padding(.bottom, compact ? 16 : 28)
                }
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .onAppear { scrubMilliseconds = Double(position) }
        .onChange(of: position) { next in
            if !isScrubbing { scrubMilliseconds = Double(next) }
        }
        .onChange(of: client.status?.trackRevision) { _ in
            isScrubbing = false
            scrubTrackRevision = nil
            scrubMilliseconds = Double(position)
        }
        .onChange(of: client.isConnected) { connected in
            if !connected { isScrubbing = false; scrubTrackRevision = nil }
        }
    }

    private var header: some View {
        HStack(spacing: 20) {
            Button(action: onClose) {
                Label("车机首页", systemImage: "chevron.left")
                    .font(.system(size: 17, weight: .medium))
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            HStack(spacing: 0) {
                modeButton("封面", lyrics: false)
                modeButton("歌词", lyrics: true)
            }.padding(3).background(.white.opacity(0.05), in: Capsule())
            Spacer()
            Button(action: onMusic) {
                Label("音乐", systemImage: "square.grid.2x2")
                    .font(.system(size: 17, weight: .medium))
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 28)
        .padding(.top, 8)
    }

    private func modeButton(_ title: String, lyrics: Bool) -> some View {
        Button { showsLyrics = lyrics } label: {
            Text(title).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(showsLyrics == lyrics ? 1 : 0.45))
                .frame(width: 64, height: 34)
                .background(showsLyrics == lyrics ? Color.white.opacity(0.11) : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(showsLyrics == lyrics ? .isSelected : [])
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(client.status?.hasTrack == true ? (client.status?.title ?? "") : "等待一首好歌")
                .font(.system(size: 25, weight: .bold))
                .lineLimit(2).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let state = client.status, state.hasTrack {
                Text(state.artist.isEmpty ? "音浪" : state.artist)
                    .font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                if !state.album.isEmpty {
                    Text(state.album).font(.system(size: 14)).foregroundStyle(.white.opacity(0.46)).lineLimit(1)
                }
            }
            Label(client.isConnected ? "声音由手机播放" : "手机暂未连接", systemImage: "hifispeaker.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(client.isConnected ? Color.white.opacity(0.4) : Color.orange.opacity(0.9))
                .padding(.top, 6)
            if !client.isConnected {
                Text(client.connectionMessage).font(.caption).foregroundStyle(.white.opacity(0.55))
                    .lineLimit(3)
            }
        }
    }

    private var transport: some View {
        VStack(spacing: 12) {
            VStack(spacing: 2) {
                Slider(value: Binding(
                    get: { min(Double(duration), max(0, isScrubbing ? scrubMilliseconds : Double(position))) },
                    set: { scrubMilliseconds = $0 }
                ), in: 0...Double(max(1, duration)), onEditingChanged: { editing in
                    isScrubbing = editing
                    if editing { scrubTrackRevision = client.status?.trackRevision }
                    else if let revision = scrubTrackRevision, revision == client.status?.trackRevision {
                        scrubTrackRevision = nil
                        let target = Int(scrubMilliseconds)
                        Task { await client.seek(to: target) }
                    }
                })
                .tint(.white)
                .disabled(!canControl || duration <= 0 || client.status?.capabilities?.contains("seek") != true)
                .accessibilityLabel("播放进度")
                HStack {
                    Text(yinLangTime(isScrubbing ? Int(scrubMilliseconds) : position))
                    Spacer()
                    Text(yinLangTime(duration))
                }
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.52))
            }
            HStack(spacing: 34) {
                Button {
                    Task { await client.send("previous") }
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 27, weight: .semibold)).frame(width: 60, height: 64)
                }
                .disabled(!canControl || client.status?.canPrevious != true)
                .accessibilityLabel("上一首")
                Button {
                    Task { await client.send(wantsPause ? "pause" : "play") }
                } label: {
                    ZStack {
                        Circle().fill(.white)
                        Image(systemName: wantsPause ? "pause.fill" : "play.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(Color(red: 0.10, green: 0.12, blue: 0.16))
                            .offset(x: wantsPause ? 0 : 2)
                    }.frame(width: 76, height: 76)
                }
                .disabled(!canControl)
                .accessibilityLabel(wantsPause ? "暂停" : "播放")
                Button {
                    Task { await client.send("next") }
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 27, weight: .semibold)).frame(width: 60, height: 64)
                }
                .disabled(!canControl || client.status?.canNext != true)
                .accessibilityLabel("下一首")
            }
            .buttonStyle(.plain)
            .opacity(canControl ? 1 : 0.4)
            .frame(maxWidth: .infinity)
        }
    }
}

@MainActor
private struct YinLangSynchronizedLyrics: View {
    @ObservedObject var client: YinLangRemoteClient
    @State private var followsPlayback = true
    @State private var resumeTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var lines: [YinLangLyricLine] {
        guard client.lyrics?.trackRevision == client.status?.trackRevision else { return [] }
        return client.lyrics?.lines ?? []
    }
    private var activeID: Int? {
        guard let position = client.status?.positionMs else { return nil }
        return lines.last(where: { $0.timeMs >= 0 && $0.timeMs <= position })?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("歌词").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                Spacer()
                if !followsPlayback {
                    Button("跟随播放") {
                        resumeTask?.cancel()
                        followsPlayback = true
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(minHeight: 32)
                    .buttonStyle(.plain)
                }
            }.frame(height: 32)
            if lines.isEmpty {
                VStack(spacing: 14) {
                    if client.lyrics?.loading == true {
                        ProgressView().tint(.white.opacity(0.55))
                        Text("正在读取歌词")
                    } else {
                        Image(systemName: "quote.bubble").font(.system(size: 34, weight: .light))
                        Text(client.lyricsMessage.isEmpty
                             ? (client.status?.hasTrack == true ? "这首歌暂无歌词" : "选择歌曲，开始聆听")
                             : client.lyricsMessage)
                    }
                }
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white.opacity(0.42))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 26) {
                            Color.clear.frame(height: 46)
                            ForEach(lines) { line in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(line.text.isEmpty ? "♪" : line.text)
                                        .font(.system(size: line.id == activeID ? 29 : 25, weight: .bold))
                                        .foregroundStyle(.white.opacity(line.id == activeID ? 1 : 0.32))
                                    if !line.translation.isEmpty {
                                        Text(line.translation).font(.system(size: 16, weight: .medium))
                                            .foregroundStyle(.white.opacity(line.id == activeID ? 0.66 : 0.25))
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(line.id)
                            }
                            Color.clear.frame(height: 84)
                        }
                        .padding(.vertical, 10)
                    }
                    .mask(LinearGradient(stops: [
                        .init(color: .clear, location: 0), .init(color: .black, location: 0.10),
                        .init(color: .black, location: 0.88), .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom))
                    .simultaneousGesture(DragGesture(minimumDistance: 8)
                        .onChanged { _ in
                            resumeTask?.cancel()
                            followsPlayback = false
                        }
                        .onEnded { _ in
                            resumeTask?.cancel()
                            resumeTask = Task { @MainActor in
                                do { try await Task.sleep(nanoseconds: 8_000_000_000) }
                                catch { return }
                                guard !Task.isCancelled else { return }
                                followsPlayback = true
                            }
                        })
                    .onChange(of: activeID) { id in
                        if followsPlayback { follow(id, using: proxy) }
                    }
                    .onChange(of: followsPlayback) { follow in
                        if follow { self.follow(activeID, using: proxy) }
                    }
                    .onChange(of: lines.count) { _ in
                        if followsPlayback { follow(activeID, using: proxy) }
                    }
                    .onAppear { follow(activeID, using: proxy) }
                }
                .id(client.status?.trackRevision ?? "")
            }
        }
        .onChange(of: client.status?.trackRevision) { _ in
            resumeTask?.cancel()
            followsPlayback = true
        }
        .onDisappear { resumeTask?.cancel() }
    }

    private func follow(_ id: Int?, using proxy: ScrollViewProxy) {
        guard let id else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
            proxy.scrollTo(id, anchor: .center)
        }
    }
}

struct YinLangPlayerBackdrop: View {
    let image: UIImage?
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(red: 0.07, green: 0.09, blue: 0.12)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .blur(radius: 95).opacity(0.25)
                }
                LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.40)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct YinLangLargeArtwork: View {
    let image: UIImage?
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: [Color(red: 0.23, green: 0.28, blue: 0.33), Color(red: 0.12, green: 0.15, blue: 0.21)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else { Image(systemName: "music.note").font(.system(size: geometry.size.width * 0.25, weight: .light)).foregroundStyle(.white.opacity(0.3)) }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 24, y: 12)
        .accessibilityHidden(true)
    }
}

func yinLangTime(_ milliseconds: Int) -> String {
    let seconds = max(0, milliseconds) / 1000
    if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) }
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}
