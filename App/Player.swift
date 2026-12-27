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
    @Environment(\.dismiss) private var dismiss
    @State var request: PlayRequest
    var liveChannels: [LiveChannel] = []        // 直播时传当前列表，上下切台
    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var observer: Any?
    @State private var isLandscape = false
    @State private var isPlaying = true
    @State private var currentSeconds = 0.0
    @State private var durationSeconds = 0.0
    @State private var showControls = true
    @State private var rate = 1.0
    @State private var uiObserver: Any?
    @State private var hideTask: Task<Void, Never>?
    @State private var locked = false
    @State private var waitSeconds = 0
    @State private var hasFrame = false
    @State private var isBuffering = false
    @State private var wantsPlay = true

    var body: some View {
        GeometryReader { geo in
        let landscape = geo.size.width > geo.size.height
        // 竖屏 16:9 居中不拉满黑边，横屏铺满，跟随方向切换。
        let videoWidth = geo.size.width
        let videoHeight = landscape ? geo.size.height : geo.size.width * 9 / 16
        ZStack {
            Color.black.ignoresSafeArea()
            if let player {
                #if os(iOS)
                // 自定义中文控件，不用系统英文控件。
                PlayerLayerView(player: player)
                    .frame(width: videoWidth, height: videoHeight)
                    .clipped()
                    .ignoresSafeArea(edges: landscape ? .all : [])
                    .onTapGesture(count: 2) { location in
                        if !locked, !request.isLive {
                            seek(by: location.x < geo.size.width / 2 ? -10 : 10)
                        }
                    }
                    .onTapGesture { pokeControls() }
                #else
                VideoPlayer(player: player).ignoresSafeArea()
                #endif
            }
            if player != nil, !failed, !hasFrame || isBuffering {
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text(hasFrame ? "正在缓冲…"
                         : (waitSeconds > 0 ? "正在加载画面 · \(waitSeconds) 秒" : "正在加载画面"))
                        .foregroundStyle(.white)
                        .font(.subheadline.weight(.semibold))
                }
                .padding(18)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 16))
            }
            if failed {
                VStack(spacing: 12) {
                    Text("这条线路播不了").foregroundStyle(.white)
                    HStack(spacing: 14) {
                        Button("重试") { start() }.buttonStyle(.borderedProminent)
                        Button("换一条线路") { dismiss() }.buttonStyle(.bordered)
                    }
                }
            }
            #if os(iOS)
            if player != nil, showControls {
                VStack {
                    Spacer()
                    HStack(spacing: 18) {
                        Button { togglePlay() } label: {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.title2)
                        }
                        .accessibilityLabel(isPlaying ? "暂停" : "播放")
                        if !request.isLive {
                            Button { seek(by: -10) } label: {
                                Image(systemName: "gobackward.10")
                            }
                            .accessibilityLabel("后退10秒")
                            Button { seek(by: 10) } label: {
                                Image(systemName: "goforward.10")
                            }
                            .accessibilityLabel("前进10秒")
                        }
                        Menu {
                            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0],
                                    id: \.self) { value in
                                Button {
                                    rate = value
                                    player?.rate = Float(value)
                                    isPlaying = true
                                    pokeControls()
                                } label: {
                                    Text(value == 1.0 ? "正常速度"
                                         : String(format: "%.2g倍速", value))
                                }
                            }
                        } label: {
                            Text(rate == 1.0 ? "倍速"
                                 : String(format: "%.2g×", rate))
                                .font(.subheadline.weight(.semibold))
                        }
                        Spacer()
                        Button {
                            locked.toggle()
                            pokeControls()
                        } label: {
                            Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                        }
                        .accessibilityLabel(locked ? "解锁" : "锁定")
                        Button {
                            OrientationController.request(
                                landscape: !isLandscape)
                        } label: {
                            Image(systemName: isLandscape
                                  ? "arrow.down.right.and.arrow.up.left"
                                  : "arrow.up.left.and.arrow.down.right")
                        }
                        .accessibilityLabel(isLandscape
                                            ? "回竖屏" : "全屏")
                        if request.isLive {
                            Text("直播中")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.red, in: Capsule())
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    if !request.isLive, durationSeconds > 0 {
                        HStack(spacing: 10) {
                            Text(timeText(currentSeconds))
                                .font(.caption.monospacedDigit())
                            Slider(value: Binding(
                                get: { min(currentSeconds,
                                           durationSeconds) },
                                set: { currentSeconds = $0 }),
                                   in: 0...durationSeconds) { editing in
                                if !editing {
                                    player?.seek(to: CMTime(
                                        seconds: currentSeconds,
                                        preferredTimescale: 600))
                                    pokeControls()
                                }
                            }
                            .tint(.white)
                            Text(timeText(durationSeconds))
                                .font(.caption.monospacedDigit())
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                    }
                }
                .padding(.bottom, request.isLive
                         && liveChannels.count > 1 ? 76 : 24)
                .background(
                    LinearGradient(colors: [.clear,
                                            .black.opacity(0.55)],
                                   startPoint: .center,
                                   endPoint: .bottom)
                        .ignoresSafeArea()
                        .allowsHitTesting(false))
            }
            #endif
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
            #if os(iOS)
            // 横屏全屏时导航栏藏起，留自己的返回与回竖屏按钮。
            if isLandscape {
                VStack {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.left")
                                .font(.headline)
                                .padding(12)
                                .background(.black.opacity(0.45), in: Circle())
                                .foregroundStyle(.white)
                        }
                        Spacer()
                        Text(request.episodeName.isEmpty
                             ? request.title
                             : "\(request.title) \(request.episodeName)")
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer()
                        Color.clear.frame(width: 44, height: 44)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    Spacer()
                }
            }
            #endif
        }
        .onChange(of: geo.size) { _, size in
            isLandscape = size.width > size.height
        }
        .onAppear { isLandscape = geo.size.width > geo.size.height }
        }
        .navigationTitle(request.episodeName.isEmpty ? request.title : "\(request.title) \(request.episodeName)")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar(isLandscape ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(isLandscape)
        #endif
        .onAppear {
            store.hideCapsuleBar = true
            #if os(iOS)
            OrientationController.setPlayerActive(true)
            #endif
            start()
        }
        .onDisappear {
            store.hideCapsuleBar = false
            teardown()
            #if os(iOS)
            OrientationController.setPlayerActive(false)
            OrientationController.request(landscape: false)
            #endif
        }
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
        isPlaying = true
        wantsPlay = true
        isBuffering = false
        rate = 1.0
        currentSeconds = request.resumeAt
        durationSeconds = 0
        #if os(iOS)
        uiObserver = p.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main) { t in
            currentSeconds = t.seconds
            let dur = p.currentItem?.duration.seconds ?? 0
            durationSeconds = dur.isFinite ? dur : 0
            isPlaying = p.rate > 0
            if p.timeControlStatus == .playing { hasFrame = true }
            isBuffering = hasFrame && wantsPlay
                && (p.timeControlStatus == .waitingToPlayAtSpecifiedRate
                    || (p.currentItem?.isPlaybackBufferEmpty == true
                        && p.currentItem?.isPlaybackLikelyToKeepUp == false))
        }
        pokeControls()
        #endif
        hasFrame = false
        isBuffering = false
        waitSeconds = 0
        p.play()
        Task { @MainActor in
            for tick in 1...40 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard player === p else { return }
                waitSeconds = tick / 4
                if p.currentItem?.status == .failed {
                    failed = true
                    isBuffering = false
                    return
                }
                if p.timeControlStatus == .playing
                    || (p.currentItem?.status == .readyToPlay
                        && (p.rate > 0 || p.currentTime().seconds > 0.1)) {
                    hasFrame = true
                    isBuffering = false
                    return
                }
            }
            if player === p, !hasFrame {
                failed = true
                isBuffering = false
            }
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

    private func togglePlay() {
        guard let player else { return }
        if isPlaying { player.pause(); wantsPlay = false; isBuffering = false }
        else { player.rate = Float(rate); wantsPlay = true }
        isPlaying.toggle()
        pokeControls()
    }

    private func seek(by seconds: Double) {
        guard let player else { return }
        let target = max(0, currentSeconds + seconds)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        currentSeconds = target
        pokeControls()
    }

    private func pokeControls() {
        showControls = true
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled, isPlaying { showControls = false }
        }
    }

    private func timeText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d",
                          total / 3600, total % 3600 / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func teardown() {
        hideTask?.cancel()
        if let observer, let player { player.removeTimeObserver(observer) }
        if let uiObserver, let player {
            player.removeTimeObserver(uiObserver)
        }
        observer = nil
        uiObserver = nil
        player?.pause()
        player = nil
    }
}


#if os(iOS)
import UIKit

/// AVPlayerLayer 直出画面，控件全中文自绘，不走系统英文控件。
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            // 层永远等于视图 bounds，完整画面 resizeAspect 不裁切。
            playerLayer.frame = bounds
            playerLayer.videoGravity = .resizeAspect
        }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .black
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        view.playerLayer.videoGravity = .resizeAspect
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
        view.setNeedsLayout()
    }

    // 严格按 SwiftUI 给的尺寸（竖屏 16:9 区），不取视频原始尺寸放大。
    func sizeThatFits(_ proposal: ProposedViewSize,
                      uiView: LayerView,
                      context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0,
               height: proposal.height ?? 0)
    }
}
#endif
