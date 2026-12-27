import SwiftUI

/// 点播主流程：站点 → 分类 → 海报墙 → 详情选集 → 播放。
/// 页面内有源管理按钮，右上角 + 粘贴导入。
struct VodHome: View {
    @EnvironmentObject var store: Store
    @State private var siteId: UUID?
    @State private var categories: [VodCategory] = []
    @State private var categoryId: String?
    @State private var items: [VodItem] = []
    @State private var page = 1
    @State private var keyword = ""
    @State private var merged: [MergedResult] = []
    @State private var showImport = false
    @State private var showManage = false
    @State private var loading = false

    private var visibleSites: [Site] {
        store.sites.filter { $0.enabled && (!store.settings.onlyUsableSites || $0.lastTestOK == true) }
    }
    private var site: Site? { visibleSites.first { $0.id == siteId } ?? visibleSites.first }

    var body: some View {
        NavigationStack {
            ZStack {
                PosterWallBackground(imageURL: items.first?.poster.flatMap(URL.init))
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if store.sites.isEmpty {
                            GlassCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("还没导入站点").font(.title3.bold())
                                    Text("点右上角 + 粘贴订阅配置链接或 CMS 地址导入。")
                                        .foregroundStyle(.secondary)
                                }
                            }.padding(.top, 40)
                        }
                        if !keyword.isEmpty {
                            mergedList
                        } else {
                            sitePicker
                            categoryRow
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 115), spacing: 14)], spacing: 16) {
                                ForEach(items) { item in
                                    NavigationLink(value: item) { VodPosterCard(item: item) }
                                        .buttonStyle(.plain)
                                }
                            }
                            if !items.isEmpty {
                                Button(loading ? "加载中…" : "加载更多") { Task { await loadMore() } }
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }.padding()
                }
            }
            .navigationTitle("点播")
            .searchable(text: $keyword, prompt: "跨源搜片名")
            .onSubmit(of: .search) {
                Task { merged = await CMS.searchAll(sites: store.sites, keyword: keyword) }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { showManage = true } label: { Label("源管理", systemImage: "list.bullet.rectangle") }
                    Button { showImport = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showImport) { ImportSheet(mode: .vod) }
            .sheet(isPresented: $showManage) { SiteManageView() }
            .navigationDestination(for: VodItem.self) { VodDetail(item: $0) }
            .task(id: site?.id) { await reload() }
            .onChange(of: categoryId) { Task { await reloadItems() } }
        }
    }

    private var sitePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(visibleSites) { s in
                    Button(s.name) { siteId = s.id; categoryId = nil }
                        .buttonStyle(.borderedProminent)
                        .tint(s.id == site?.id ? .blue : .gray.opacity(0.5))
                }
            }
        }
    }

    private var categoryRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button("全部") { categoryId = nil }
                    .buttonStyle(.bordered).tint(categoryId == nil ? .blue : .gray)
                ForEach(categories) { c in
                    Button(c.name) { categoryId = c.id }
                        .buttonStyle(.bordered).tint(categoryId == c.id ? .blue : .gray)
                }
            }
        }
    }

    /// 跨源搜索合并：同名合成一条，可用源多的排前，点开显示全部。
    private var mergedList: some View {
        VStack(spacing: 12) {
            ForEach(merged) { result in
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(result.title).font(.headline)
                            Spacer()
                            Text("\(result.sourceCount) 个可用源").font(.caption.bold()).foregroundStyle(.green)
                        }
                        ForEach(result.items) { item in
                            NavigationLink(value: item) {
                                HStack {
                                    Text(item.siteName)
                                    Spacer()
                                    if let r = item.remarks { Text(r).foregroundStyle(.secondary) }
                                    Image(systemName: "chevron.right").font(.caption)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            if merged.isEmpty { Text("没搜到，换个关键词").foregroundStyle(.secondary) }
        }
    }

    private func reload() async {
        guard let site else { items = []; categories = []; return }
        categories = await CMS.categories(site: site)
        await reloadItems()
    }
    private func reloadItems() async {
        guard let site else { return }
        loading = true; defer { loading = false }
        page = 1
        items = await CMS.list(site: site, typeId: categoryId, page: 1)
    }
    private func loadMore() async {
        guard let site, !loading else { return }
        loading = true; defer { loading = false }
        page += 1
        items.append(contentsOf: await CMS.list(site: site, typeId: categoryId, page: page))
    }
}

/// 详情选集：多线路切换，默认线路按设置优先，点集播放。
struct VodDetail: View {
    @EnvironmentObject var store: Store
    @State var item: VodItem
    @State private var lineIndex = 0
    @State private var play: PlayRequest?
    @State private var lineStates: [UUID: NowPlayingView.LineState] = [:]
    @State private var hasDefaultLine = false   // 探测选出可用线前不露选集
    @State private var userPickedLine = false
    @State private var probeTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            PosterWallBackground(imageURL: item.poster.flatMap(URL.init))
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        PosterImage(urlString: item.poster, height: 200).frame(width: 140)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.name).font(.title.bold())
                            Text([item.year, item.typeName, item.scoreValue > 0 ? "评分 \(item.score ?? "")" : nil]
                                .compactMap { $0 }.joined(separator: " · "))
                                .foregroundStyle(.secondary)
                            Text(item.siteName).font(.caption)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(.ultraThinMaterial, in: Capsule())
                            Button {
                                store.toggleFavorite(item)
                            } label: {
                                Label(store.isFavorite(item) ? "已收藏" : "收藏",
                                      systemImage: store.isFavorite(item) ? "heart.fill" : "heart")
                            }.buttonStyle(.bordered)
                        }
                    }
                    if let intro = item.intro, !intro.isEmpty {
                        Text(intro).foregroundStyle(.white.opacity(0.9))
                    }
                    if item.lines.count > 1 {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("线路").font(.headline.weight(.bold))
                                .padding(.vertical, 8)
                            ForEach(item.lines.indices, id: \.self) { i in
                                let state = lineStates[item.lines[i].id] ?? .probing
                                Button {
                                    if state == .bad { return }
                                    userPickedLine = true
                                    hasDefaultLine = true
                                    lineIndex = i
                                } label: {
                                    HStack(spacing: 10) {
                                        Circle().fill(state.color)
                                            .frame(width: 9, height: 9)
                                        Text(item.lines[i].name)
                                            .font(.subheadline.weight(.semibold)).lineLimit(1)
                                        if let label = NowPlayingView.resolutionLabel(
                                            item.lines[i].name + " " + (item.lines[i].episodes.first?.url ?? "")) {
                                            Text(label).font(.caption.bold())
                                                .padding(.horizontal, 7).padding(.vertical, 2)
                                                .background(.white.opacity(0.14), in: Capsule())
                                        }
                                        if hasDefaultLine && i == lineIndex {
                                            Text("已选").font(.caption.bold())
                                                .foregroundStyle(.black)
                                                .padding(.horizontal, 7).padding(.vertical, 2)
                                                .background(Theme.gold, in: Capsule())
                                        }
                                        Spacer(minLength: 8)
                                        Text("共\(item.lines[i].episodes.count)集")
                                            .font(.footnote).foregroundStyle(.secondary)
                                        Text(state.label)
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(state.color)
                                    }
                                    .frame(height: 44).contentShape(Rectangle())
                                    .background(hasDefaultLine && i == lineIndex
                                                ? Color.white.opacity(0.10) : .clear)
                                    .opacity(state == .bad ? 0.45 : 1)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if !hasDefaultLine && !item.lines.isEmpty {
                        Text(lineStates.values.contains(.probing)
                             ? "正在测速线路，选到可用线后显示选集"
                             : (item.lines.contains { $0.isM3U8 }
                                ? "m3u8 线路测不通，手动选其他线路或换个源"
                                : "线路都测不通，换个源试试"))
                            .foregroundStyle(.secondary)
                    } else if item.lines.indices.contains(lineIndex) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 10) {
                            ForEach(item.lines[lineIndex].episodes) { ep in
                                Button(ep.name) { playEpisode(ep) }
                                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                                    .buttonStyle(.plain)
                            }
                        }
                    } else {
                        Text("这条没有可播线路，换个源试试").foregroundStyle(.secondary)
                    }
                }.padding()
            }
        }
        .navigationTitle(item.name)
        .navigationDestination(item: $play) { PlayerView(request: $0) }
        .task {
            if item.lines.isEmpty, let site = store.sites.first(where: { $0.id == item.siteId }),
               let full = await CMS.detail(site: site, vodId: item.vodId) {
                item = full
            }
            probeLines()
        }
        .onDisappear { probeTask?.cancel() }
    }

    /// 线路探测后默认切最快可用线（设置关键词线可用时优先它），
    /// 不默认第一条无用线；用户亲手选过不再自动切。
    private func probeLines() {
        guard !item.lines.isEmpty else { return }
        lineStates = Dictionary(uniqueKeysWithValues:
            item.lines.map { ($0.id, NowPlayingView.LineState.probing) })
        probeTask?.cancel()
        let lines = item.lines
        probeTask = Task {
            for chunk in stride(from: 0, to: lines.count, by: 4) {
                if Task.isCancelled { return }
                let batch = Array(lines[chunk..<min(chunk + 4, lines.count)])
                await withTaskGroup(of: (UUID, NowPlayingView.LineState).self) { group in
                    for line in batch {
                        group.addTask { (line.id, await NowPlayingView.probe(line.episodes.first?.url ?? "")) }
                    }
                    for await (id, state) in group {
                        if !Task.isCancelled {
                            lineStates[id] = state
                            recomputeDefaultLine()
                        }
                    }
                }
            }
        }
    }

    private func recomputeDefaultLine() {
        guard !userPickedLine else { return }
        // 只把 m3u8 默认：有 m3u8 线就只在 m3u8 里选
        // （可用最快，设置关键词只在 m3u8 里优先）；
        // 没有 m3u8 才退其他可用线。dytt 类测可用实际
        // 播不了，不作默认。
        let hasM3U8 = item.lines.contains { $0.isM3U8 }
        let pool = item.lines.indices.filter { !hasM3U8 || item.lines[$0].isM3U8 }
        let kw = store.settings.defaultLineKeyword
        if !kw.isEmpty,
           let i = pool.first(where: { item.lines[$0].name.contains(kw) }),
           case .ok = lineStates[item.lines[i].id] ?? .probing {
            lineIndex = i; hasDefaultLine = true; return
        }
        let ok = pool.compactMap { i -> (Int, Int)? in
            if case .ok(let ms) = lineStates[item.lines[i].id] ?? .probing { return (i, ms) }
            return nil
        }.sorted { $0.1 < $1.1 }
        if let best = ok.first {
            lineIndex = best.0; hasDefaultLine = true; return
        }
        if pool.contains(where: { lineStates[item.lines[$0].id] == .probing }) { return }
        if let i = pool.first(where: { lineStates[item.lines[$0].id] == .pending }) {
            lineIndex = i; hasDefaultLine = true
        } else {
            hasDefaultLine = false
        }
    }

    private func playEpisode(_ ep: Episode) {
        let site = store.sites.first { $0.id == item.siteId }
        var headers: [String: String] = [:]
        if let ua = site?.userAgent, !ua.isEmpty { headers["User-Agent"] = ua }
        if let ref = site?.referer, !ref.isEmpty { headers["Referer"] = ref }
        let resume = store.history.first { $0.id == ep.url }?.position ?? 0
        play = PlayRequest(title: item.name, episodeName: ep.name, url: ep.url,
                           poster: item.poster, siteName: item.siteName,
                           headers: headers, resumeAt: resume)
    }
}
