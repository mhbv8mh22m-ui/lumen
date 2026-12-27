import SwiftUI

/// Muse One 界面皮 + 光幕直路骨：发现点海报直达现在播放。
/// 上画面区海报+播放键，下状态条、源纯文字行、线路列表、选集、介绍。
/// 搜源先前 30 个露进度，点源停搜列线路，选线独占网速，
/// 播不了提醒重试/换线，不自动硬播。解析就是 CMS 直链，无插件层。
struct NowPlayingView: View {
    @EnvironmentObject var store: Store
    let card: TMDBCard

    @State private var sources: [VodItem] = []
    @State private var searchedCount = 0
    @State private var totalCount = 0
    @State private var searching = false
    @State private var remainingSites: [Site] = []
    @State private var picked: VodItem?
    @State private var lineStates: [UUID: LineState] = [:]
    @State private var selectedLineId: UUID?   // 默认线：探测完自动切到可用线
    @State private var userPickedLine = false
    @State private var status = "选一个源播放"
    @State private var play: PlayRequest?
    @State private var searchTask: Task<Void, Never>?
    @State private var probeTask: Task<Void, Never>?

    enum LineState: Equatable {
        case probing, ok(Int), bad, pending
        var label: String {
            switch self {
            case .probing: return "测速中"
            case .ok(let ms): return "可用 · \(ms)ms"
            case .bad: return "不可用"
            case .pending: return "待解析"
            }
        }
        var color: Color {
            switch self {
            case .probing: return .yellow
            case .ok: return .green
            case .bad: return .gray
            case .pending: return .orange
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                statusBar
                if let picked {
                    lineSection(picked)
                    episodeSection(picked)
                } else {
                    sourceSection
                }
                introSection
            }
            .frame(maxWidth: .infinity)
        }
        .background(Theme.deepSea)
        .navigationTitle(card.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        #endif
        .navigationDestination(item: $play) { PlayerView(request: $0) }
        .task { startSearch() }
        .onDisappear { searchTask?.cancel(); probeTask?.cancel() }
    }

    private var hero: some View {
        ZStack {
            Color.black
            AsyncImage(url: card.backdropURL ?? card.posterURL) { img in
                img.resizable().scaledToFill()
            } placeholder: { Color.white.opacity(0.08) }
            .frame(maxWidth: .infinity)
            .frame(height: 300)
            .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.55)],
                           startPoint: .center, endPoint: .bottom)
            .frame(height: 300)
            Button { tapPlay() } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 76, height: 76)
                    .background(Color.black.opacity(0.45), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放")
            VStack(alignment: .leading, spacing: 4) {
                Spacer()
                Text(card.title).font(.title.bold()).lineLimit(2).truncationMode(.tail).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if !card.year.isEmpty { Text(card.year) }
                    if card.voteAverage > 0 {
                        Text("★ \(String(format: "%.1f", card.voteAverage))")
                            .foregroundStyle(Theme.gold)
                    }
                }
                .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .frame(height: 300)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 300)
        .clipped()
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            if searching || picked != nil && lineStates.values.contains(.probing) {
                ProgressView().controlSize(.small).tint(.white)
            }
            Text(status).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Spacer(minLength: 0)
            if picked != nil {
                Button("返回源列表") { backToSources() }
                    .font(.caption.weight(.bold)).foregroundStyle(Theme.gold)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(Theme.statusBar)
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("选一个源播放").font(.headline.weight(.bold))
                if totalCount > 0 {
                    Text("已搜 \(searchedCount)/\(totalCount) · 已找到 \(sources.count) 个")
                        .font(.caption).foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            if sources.isEmpty {
                Text(searching ? "找到源会列在这里，点哪个播哪个"
                     : (store.sites.isEmpty ? "还没导入点播站点，先去点播页导入"
                        : "没有找到片源"))
                    .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 18).padding(.bottom, 18)
            }
            ForEach(sources) { source in
                Button { pickSource(source) } label: {
                    HStack(spacing: 10) {
                        Text(source.siteName).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                        Spacer(minLength: 8)
                        if let label = Self.resolutionLabel(source.remarks ?? "") {
                            Text(label).font(.caption.bold())
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(.white.opacity(0.14), in: Capsule())
                        } else if let r = source.remarks, !r.isEmpty {
                            Text(r).font(.footnote).foregroundStyle(.white.opacity(0.8)).lineLimit(1).truncationMode(.tail).frame(maxWidth: 120, alignment: .trailing)
                        }
                        Image(systemName: "chevron.right").font(.footnote.bold())
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(.horizontal, 18).frame(maxWidth: .infinity).frame(height: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().overlay(.white.opacity(0.08)).padding(.leading, 18)
            }
            if !remainingSites.isEmpty && !searching {
                Button("继续搜索剩余 \(remainingSites.count) 个源") { continueSearch() }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.gold)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
            }
        }
        .foregroundStyle(.white)
    }

    private func lineSection(_ item: VodItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("选一条线路播放").font(.headline.weight(.bold))
                .padding(.horizontal, 18).padding(.vertical, 14)
            if item.lines.isEmpty {
                Text("这个源没返回线路 · 返回换源").font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 18).padding(.bottom, 18)
            }
            ForEach(item.lines) { line in
                let state = lineStates[line.id] ?? .probing
                Button { pickLine(line, in: item) } label: {
                    HStack(spacing: 10) {
                        Circle().fill(state.color).frame(width: 9, height: 9)
                        Text(line.name).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                        if let label = Self.resolutionLabel(line.name + " " + (line.episodes.first?.url ?? "")) {
                            Text(label).font(.caption.bold())
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(.white.opacity(0.14), in: Capsule())
                        }
                        if line.id == selectedLineId {
                            Text("已选").font(.caption.bold())
                                .foregroundStyle(.black)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Theme.gold, in: Capsule())
                        }
                        Spacer(minLength: 8)
                        Text("共\(line.episodes.count)集").font(.footnote)
                            .foregroundStyle(.white.opacity(0.7))
                        Text(state.label).font(.footnote.weight(.semibold))
                            .foregroundStyle(state.color)
                    }
                    .padding(.horizontal, 18).frame(maxWidth: .infinity).frame(height: 48)
                    .background(line.id == selectedLineId ? Color.white.opacity(0.10) : .clear)
                    .opacity(state == .bad ? 0.45 : 1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().overlay(.white.opacity(0.08)).padding(.leading, 18)
            }
        }
        .foregroundStyle(.white)
    }

    private func episodeSection(_ item: VodItem) -> some View {
        Group {
            if let line = item.lines.first(where: { $0.id == selectedLineId }) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("选集 · \(line.name)").font(.headline.weight(.bold))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 10) {
                        ForEach(line.episodes) { ep in
                            Button(ep.name) { playEpisode(ep, in: item) }
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                                .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                                .buttonStyle(.plain)
                        }
                    }
                }
                .padding(18)
                .foregroundStyle(.white)
            } else if !item.lines.isEmpty {
                Text(lineStates.values.contains(.probing)
                     ? "正在测速线路，选到可用线后显示选集"
                     : "线路都测不通 · 返回换源")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                    .padding(18)
            }
        }
    }

    private var introSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !card.overview.isEmpty {
                Text("介绍").font(.headline.weight(.bold))
                Text(card.overview).foregroundStyle(.white.opacity(0.85))
            }
        }
        .padding(18)
        .foregroundStyle(.white)
    }

    // MARK: 搜源：先前 30，进度实时露，剩余点按钮才搜
    private func startSearch() {
        guard sources.isEmpty, !searching else { return }
        let enabled = store.sites.filter(\.enabled)
            .sorted { a, b in
                let ao = a.lastTestOK == true, bo = b.lastTestOK == true
                if ao != bo { return ao }
                return (a.lastLatencyMs ?? 99999) < (b.lastLatencyMs ?? 99999)
            }
        let first = Array(enabled.prefix(30))
        remainingSites = Array(enabled.dropFirst(30))
        totalCount = first.count
        runSearch(sites: first)
    }

    private func continueSearch() {
        let rest = remainingSites
        remainingSites = []
        totalCount += rest.count
        runSearch(sites: rest)
    }

    private func runSearch(sites: [Site]) {
        searching = true
        searchTask = Task {
            await CMS.searchWave(sites: sites, keyword: card.title) { done, found in
                searchedCount += 1
                _ = done
                let fresh = found.filter { item in
                    !sources.contains(where: { $0.id == item.id })
                }
                sources.append(contentsOf: fresh)
                sources.sort { $0.scoreValue > $1.scoreValue }
            }
            searching = false
        }
    }

    private func pickSource(_ source: VodItem) {
        searchTask?.cancel()
        searching = false
        selectedLineId = nil
        userPickedLine = false
        status = "正在测速线路…"
        Task {
            var full = source
            if full.lines.isEmpty,
               let site = store.sites.first(where: { $0.id == source.siteId }),
               let detail = await CMS.detail(site: site, vodId: source.vodId) {
                full = detail
            }
            picked = full
            probeLines(full)
        }
    }

    private func backToSources() {
        probeTask?.cancel()
        picked = nil
        lineStates = [:]
        selectedLineId = nil
        userPickedLine = false
        status = "选一个源播放"
    }

    /// 线路探测：直链 HEAD 先行、被拦 Range 1KB，4 秒封顶并发 4。
    private func probeLines(_ item: VodItem) {
        lineStates = Dictionary(uniqueKeysWithValues: item.lines.map { ($0.id, LineState.probing) })
        probeTask?.cancel()
        probeTask = Task {
            for chunk in stride(from: 0, to: item.lines.count, by: 4) {
                if Task.isCancelled { return }
                let batch = Array(item.lines[chunk..<min(chunk + 4, item.lines.count)])
                await withTaskGroup(of: (UUID, LineState).self) { group in
                    for line in batch {
                        group.addTask { (line.id, await Self.probe(line.episodes.first?.url ?? "")) }
                    }
                    for await (id, state) in group {
                        if !Task.isCancelled {
                            lineStates[id] = state
                            recomputeDefaultLine(item)
                        }
                    }
                }
            }
        }
    }

    /// 探测完自动切默认线：最快可用线优先；还没可用线且测速未完不乱选
    /// 无用线；全测完无可用才退待解析线；全不可用不选。
    private func recomputeDefaultLine(_ item: VodItem) {
        guard !userPickedLine else { return }
        // 只把 m3u8 默认：有 m3u8 线只在 m3u8 里选
        // 可用最快；没有 m3u8 才退其他可用线。
        let hasM3U8 = item.lines.contains { $0.isM3U8 }
        let pool = item.lines.filter { !hasM3U8 || $0.isM3U8 }
        let okLines = pool.compactMap { line -> (PlayLine, Int)? in
            if case .ok(let ms) = lineStates[line.id] ?? .probing { return (line, ms) }
            return nil
        }.sorted { $0.1 < $1.1 }
        if let best = okLines.first {
            if selectedLineId != best.0.id {
                selectedLineId = best.0.id
                status = "已选可用线路 · \(best.0.name)"
            }
            return
        }
        if pool.contains(where: { lineStates[$0.id] == .probing }) { return }
        if let pending = pool.first(where: { lineStates[$0.id] == .pending }) {
            selectedLineId = pending.id
            status = "选一条线路播放"
        } else if !item.lines.isEmpty {
            selectedLineId = nil
            status = hasM3U8
                ? "m3u8 线路测不通 · 手动选其他线路或返回换源"
                : "线路都测不通 · 返回换源"
        }
    }

    static func probe(_ urlString: String) async -> LineState {
        guard let url = URL(string: urlString), urlString.hasPrefix("http") else { return .pending }
        let start = Date()
        var req = URLRequest(url: url, timeoutInterval: 4)
        req.httpMethod = "HEAD"
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        if let (_, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse {
            if http.statusCode == 404 || http.statusCode == 410 { return .bad }
            if (200..<400).contains(http.statusCode) {
                return .ok(Int(Date().timeIntervalSince(start) * 1000))
            }
        }
        var get = URLRequest(url: url, timeoutInterval: 4)
        get.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        get.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        if let (_, resp) = try? await URLSession.shared.data(for: get),
           let http = resp as? HTTPURLResponse {
            if http.statusCode == 404 || http.statusCode == 410 { return .bad }
            if (200..<400).contains(http.statusCode) {
                return .ok(Int(Date().timeIntervalSince(start) * 1000))
            }
            return .pending
        }
        return .bad
    }

    private func pickLine(_ line: PlayLine, in item: VodItem) {
        if lineStates[line.id] == .bad {
            status = "这条线路测不通 · 选一条能播的"
            return
        }
        userPickedLine = true
        selectedLineId = line.id
        guard let ep = resumeEpisode(line) ?? line.episodes.first else { return }
        playEpisode(ep, in: item)
    }

    private func resumeEpisode(_ line: PlayLine) -> Episode? {
        line.episodes.first { ep in store.history.contains(where: { $0.id == ep.url }) }
    }

    private func tapPlay() {
        guard let picked else {
            status = sources.isEmpty ? "正在找源，找到点源播放" : "先选下面一个源"
            return
        }
        let hasM3U8 = picked.lines.contains { $0.isM3U8 }
        func isOK(_ line: PlayLine) -> Bool {
            if case .ok = lineStates[line.id] ?? .probing { return true }
            return false
        }
        let best = picked.lines.first { $0.id == selectedLineId }
            ?? picked.lines.first { (!hasM3U8 || $0.isM3U8) && isOK($0) }
        guard let line = best, let ep = resumeEpisode(line) ?? line.episodes.first else {
            status = lineStates.values.contains(.probing)
                ? "正在测速，等可用线路出来再播"
                : "线路都测不通 · 返回换源"
            return
        }
        playEpisode(ep, in: picked)
    }

    private func playEpisode(_ ep: Episode, in item: VodItem) {
        // 选线独占网速：停搜、停探测，后台不抢。
        searchTask?.cancel()
        probeTask?.cancel()
        searching = false
        let site = store.sites.first { $0.id == item.siteId }
        var headers: [String: String] = [:]
        if let ua = site?.userAgent, !ua.isEmpty { headers["User-Agent"] = ua }
        if let ref = site?.referer, !ref.isEmpty { headers["Referer"] = ref }
        let resume = store.history.first { $0.id == ep.url }?.position ?? 0
        play = PlayRequest(title: item.name, episodeName: ep.name, url: ep.url,
                           poster: item.poster, siteName: item.siteName,
                           headers: headers, resumeAt: resume)
    }

    static func resolutionLabel(_ text: String) -> String? {
        let t = text.lowercased()
        if t.contains("4k") || t.contains("2160") { return "4K" }
        if t.contains("2k") || t.contains("1440") { return "2K" }
        for value in ["1080", "720", "576", "480", "360"] {
            if t.contains(value + "p") || t.contains(value + "P") { return value + "P" }
        }
        if t.contains("蓝光") { return "蓝光" }
        if t.contains("高清") || t.contains("hd") { return "HD" }
        return nil
    }
}
