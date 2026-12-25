import SwiftUI
import AVKit

/// 播放内核插槽（选定的 2B）：第一版只接 AVPlayer，VLC/mpv 后续按此协议接入，
/// 上层界面不改。
protocol PlaybackKernel {
    var kind: KernelKind { get }
    func makePlayer(url: URL, headers: [String: String], bufferSeconds: Double) -> AVPlayer
}

struct AVKernel: PlaybackKernel {
    let kind: KernelKind = .avplayer
    func makePlayer(url: URL, headers: [String: String], bufferSeconds: Double) -> AVPlayer {
        let asset = AVURLAsset(url: url, options: headers.isEmpty ? nil :
            ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = bufferSeconds   // 小预缓冲先出画
        return AVPlayer(playerItem: item)
    }
}

enum KernelFactory {
    static func kernel(for kind: KernelKind) -> PlaybackKernel {
        switch kind {
        case .avplayer: return AVKernel()
        case .vlc, .mpv: return AVKernel()   // 插槽预留，未接入前回落系统核
        }
    }
}

struct PlayRequest: Identifiable, Hashable {
    var id: String { url }
    var title: String
    var episodeName: String = ""
    var url: String
    var poster: String?
    var siteName: String = ""
    var headers: [String: String] = [:]
    var resumeAt: Double = 0
    var isLive = false
}

/// 全屏播放页：点播记进度续播；直播上下切台、记住上次频道。
struct PlayerView: View {
    @EnvironmentObject var store: Store
    @State var request: PlayRequest
    var liveChannels: [LiveChannel] = []        // 直播时传当前列表，上下切台
    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var observer: Any?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player { VideoPlayer(player: player).ignoresSafeArea() }
            else if failed {
                VStack(spacing: 12) {
                    Text("这条线播不出来").foregroundStyle(.white)
                    Button("重试") { start() }.buttonStyle(.borderedProminent)
                }
            } else { ProgressView().tint(.white) }
            if request.isLive, liveChannels.count > 1 {
                VStack {
                    Spacer()
                    HStack(spacing: 16) {
                        Button { switchChannel(step: -1) } label: { Label("上一台", systemImage: "chevron.up") }
                        Button { switchChannel(step: 1) } label: { Label("下一台", systemImage: "chevron.down") }
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.bottom, 28)
                }
            }
        }
        .navigationTitle(request.episodeName.isEmpty ? request.title : "\(request.title) \(request.episodeName)")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear { start() }
        .onDisappear { teardown() }
    }

    private func start() {
        teardown()
        failed = false
        guard let url = URL(string: request.url) else { failed = true; return }
        let kernel = KernelFactory.kernel(for: store.settings.kernel)
        let p = kernel.makePlayer(url: url, headers: request.headers,
                                  bufferSeconds: request.isLive ? 2 : store.settings.bufferSeconds)
        player = p
        if !request.isLive {
            store.recordHistory(HistoryEntry(id: request.url, title: request.title,
                                             episodeName: request.episodeName, url: request.url,
                                             poster: request.poster, siteName: request.siteName,
                                             position: request.resumeAt))
            if request.resumeAt > 5 {
                p.seek(to: CMTime(seconds: request.resumeAt, preferredTimescale: 600))
            }
            observer = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 600),
                                                 queue: .main) { t in
                let dur = p.currentItem?.duration.seconds ?? 0
                store.updatePosition(url: request.url, position: t.seconds,
                                     duration: dur.isFinite ? dur : 0)
            }
        }
        p.play()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            if player === p, p.currentItem?.status == .failed { failed = true }
        }
    }

    private func switchChannel(step: Int) {
        guard let i = liveChannels.firstIndex(where: { $0.url == request.url }) else { return }
        let next = liveChannels[(i + step + liveChannels.count) % liveChannels.count]
        store.lastChannelId = next.id
        if let j = store.channels.firstIndex(where: { $0.id == next.id }) {
            store.channels[j].lastWatchedAt = Date()
        }
        request = PlayRequest(title: next.name, url: next.url, isLive: true)
        start()
    }

    private func teardown() {
        if let observer, let player { player.removeTimeObserver(observer) }
        observer = nil
        player?.pause()
        player = nil
    }
}
