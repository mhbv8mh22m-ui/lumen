import SwiftUI
import AVKit

/// 发现：TMDB 热门大背景海报墙。背景条目取热门前 10，
/// 海报 + 视频混合轮播（有预告直链播视频，没有走海报 Ken Burns），静音淡入淡出，
/// 离开页面暂停。点卡进详情，一键查找点播源。
struct DiscoverHome: View {
    @EnvironmentObject var store: Store
    @State private var movies: [TMDBCard] = []
    @State private var shows: [TMDBCard] = []
    @State private var shelves: [DiscoverShelf] = []
    @State private var keyword = ""
    @State private var results: [TMDBCard] = []
    @State private var searchedKeyword = ""
    @State private var bgIndex = 0
    @State private var loading = false

    private var key: String { TMDB.apiKey(override: store.settings.tmdbKeyOverride) }
    private var backdrop: [TMDBCard] { Array((movies + shows).prefix(10)) }

    var body: some View {
        NavigationStack {
            ZStack {
                BackgroundCarousel(cards: backdrop, index: $bgIndex)
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if key.isEmpty {
                            GlassCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("发现").font(.title.bold())
                                    Text("填自己的 TMDB Key 后显示热门大背景海报墙；没填不显示假数据。去「我的 → 设置」填，或写进 Info.plist 的 TMDBAPIKey。")
                                        .foregroundStyle(.secondary)
                                }
                            }.padding(.top, 60)
                        } else if !keyword.isEmpty {
                            if results.isEmpty && searchedKeyword == keyword {
                                Text("没找到，换个名字试试").foregroundStyle(.secondary)
                                    .padding(.top, 60)
                            } else {
                                cardRow(title: "搜索结果", cards: results, style: .standard)
                            }
                        } else {
                            if let hero = backdrop.indices.contains(bgIndex) ? backdrop[bgIndex] : nil {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(hero.title)
                                        .font(.system(.largeTitle, design: .serif).weight(.bold))
                                        .lineLimit(2)
                                    if hero.voteAverage > 0 {
                                        Text("\(hero.year)  ★ \(String(format: "%.1f", hero.voteAverage))")
                                            .foregroundStyle(Theme.gold)
                                            .font(.headline)
                                    }
                                    Text(hero.overview).lineLimit(3).foregroundStyle(.white.opacity(0.85))
                                    NavigationLink(value: hero) {
                                        Label("找片源播放", systemImage: "play.fill")
                                            .font(.headline.weight(.bold))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 22).padding(.vertical, 12)
                                            .background(.white, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .frame(maxWidth: 640, alignment: .leading)
                                .padding(.top, 120)
                            }
                            ForEach(shelves) { shelf in
                                if !shelf.cards.isEmpty {
                                    cardRow(title: shelf.title, cards: shelf.cards, style: shelf.style)
                                }
                            }
                        }
                    }.padding()
                    .padding(.bottom, 96)
                }
            }
            .navigationTitle("发现")
            .searchable(text: $keyword, prompt: "搜电影 / 剧集")
            .onSubmit(of: .search) { Task { results = await TMDB.search(key: key, keyword: keyword); searchedKeyword = keyword } }
            .task(id: key) { await load() }
            .refreshable { await load(force: true) }
            .navigationDestination(for: TMDBCard.self) { NowPlayingView(card: $0) }
        }
    }

    /// 先拉热门电影/剧集喂大背景，再分批拉其余货架（每批 4 行），
    /// 4G 下不一次十几路全开；单行失败为空就隐藏，不拖垮整页。
    private func load(force: Bool = false) async {
        guard !key.isEmpty, !loading else { return }
        loading = true; defer { loading = false }
        if force { await TMDB.clearCache() }
        async let m = TMDB.popularMovies(key: key)
        async let t = TMDB.popularTV(key: key)
        movies = await m; shows = await t

        var planned = DiscoverShelf.plan
        for i in planned.indices {
            if planned[i].id == "popular-movie" { planned[i].cards = movies }
            if planned[i].id == "popular-tv" { planned[i].cards = shows }
        }
        shelves = planned

        let pending = planned.filter { $0.cards.isEmpty }
        let batchSize = 4
        var cursor = 0
        while cursor < pending.count {
            let batch = Array(pending[cursor..<min(cursor + batchSize, pending.count)])
            cursor += batch.count
            await withTaskGroup(of: (String, [TMDBCard]).self) { group in
                for shelf in batch {
                    group.addTask { (shelf.id, await shelf.fetch(key: key)) }
                }
                for await (id, cards) in group {
                    if let i = shelves.firstIndex(where: { $0.id == id }) {
                        shelves[i].cards = cards
                    }
                }
            }
        }
    }

    private func cardRow(title: String, cards: [TMDBCard], style: ShelfStyle) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // 货架垫实底，不透大图，字不糊。
            Text(title).font(.title3.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(cards, id: \.self) { card in
                        NavigationLink(value: card) {
                            VStack(alignment: .leading, spacing: 6) {
                                AsyncImage(url: style == .wide
                                           ? (card.backdropURL ?? card.posterURL)
                                           : card.posterURL) { img in
                                    img.resizable().scaledToFill()
                                } placeholder: { Color.white.opacity(0.08) }
                                .frame(width: style.width, height: style.height)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                Text(card.title).font(.subheadline).lineLimit(1)
                                    .frame(width: style.width, alignment: .leading)
                                Text("\(card.stars) \(String(format: "%.1f", card.voteAverage))")
                                    .font(.caption).foregroundStyle(.yellow)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(Theme.shelf.opacity(0.92), in: RoundedRectangle(cornerRadius: 18))
    }
}

/// 货架卡片尺寸：大竖卡 / 标准竖卡 / 横版剧照卡 / 小竖卡，错落但整齐。
enum ShelfStyle {
    case large, standard, wide, small
    var width: CGFloat {
        switch self {
        case .large: return 160
        case .standard: return 130
        case .wide: return 220
        case .small: return 104
        }
    }
    var height: CGFloat {
        switch self {
        case .large: return 235
        case .standard: return 190
        case .wide: return 124
        case .small: return 152
        }
    }
}

/// 一行分类货架：标题 + 尺寸 + 取数方式。plan 是发现页全部行序。
struct DiscoverShelf: Identifiable {
    var id: String
    var title: String
    var style: ShelfStyle
    var cards: [TMDBCard] = []
    var kind: Kind

    enum Kind {
        case trending, popularMovie, popularTV, nowPlaying, upcoming
        case topMovie, topTV, airingToday, genre(Int)
    }

    func fetch(key: String) async -> [TMDBCard] {
        switch kind {
        case .trending: return await TMDB.trendingToday(key: key)
        case .popularMovie: return await TMDB.popularMovies(key: key)
        case .popularTV: return await TMDB.popularTV(key: key)
        case .nowPlaying: return await TMDB.nowPlaying(key: key)
        case .upcoming: return await TMDB.upcoming(key: key)
        case .topMovie: return await TMDB.topRatedMovies(key: key)
        case .topTV: return await TMDB.topRatedTV(key: key)
        case .airingToday: return await TMDB.airingToday(key: key)
        case .genre(let id): return await TMDB.genreMovies(key: key, genreID: id)
        }
    }

    static let plan: [DiscoverShelf] = [
        .init(id: "trending", title: "今日热门", style: .large, kind: .trending),
        .init(id: "popular-movie", title: "热门电影", style: .standard, kind: .popularMovie),
        .init(id: "popular-tv", title: "热门剧集", style: .standard, kind: .popularTV),
        .init(id: "now-playing", title: "正在热映", style: .wide, kind: .nowPlaying),
        .init(id: "upcoming", title: "即将上映", style: .wide, kind: .upcoming),
        .init(id: "top-movie", title: "高分电影", style: .large, kind: .topMovie),
        .init(id: "top-tv", title: "高分剧集", style: .standard, kind: .topTV),
        .init(id: "airing-today", title: "今日播出", style: .standard, kind: .airingToday),
        .init(id: "genre-action", title: "动作", style: .small, kind: .genre(28)),
        .init(id: "genre-comedy", title: "喜剧", style: .small, kind: .genre(35)),
        .init(id: "genre-romance", title: "爱情", style: .small, kind: .genre(10749)),
        .init(id: "genre-scifi", title: "科幻", style: .small, kind: .genre(878)),
        .init(id: "genre-animation", title: "动画", style: .small, kind: .genre(16)),
        .init(id: "genre-mystery", title: "悬疑", style: .small, kind: .genre(9648)),
        .init(id: "genre-horror", title: "恐怖", style: .small, kind: .genre(27)),
        .init(id: "genre-drama", title: "剧情", style: .small, kind: .genre(18)),
    ]
}

/// 背景轮播：每 8 秒切下一条；有预告直链静音循环播，没有海报缓慢缩放。
struct BackgroundCarousel: View {
    @EnvironmentObject var store: Store
    let cards: [TMDBCard]
    @Binding var index: Int
    @State private var trailer: AVPlayer?
    @State private var active = true

    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.09).ignoresSafeArea()
            if cards.indices.contains(index) {
                let card = cards[index]
                if let trailer {
                    VideoPlayer(player: trailer).ignoresSafeArea().disabled(true)
                } else {
                    KenBurns(url: card.backdropURL ?? card.posterURL)
                }
            }
            LinearGradient(colors: [.black.opacity(0.25), .black.opacity(0.75)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        }
        .task(id: cards.map(\.id)) { await cycle() }
        .onDisappear { active = false; trailer?.pause() }
        .onAppear { active = true; trailer?.play() }
    }

    private func cycle() async {
        guard !cards.isEmpty else { return }
        while !Task.isCancelled {
            let card = cards[index % cards.count]
            trailer?.pause(); trailer = nil
            let key = TMDB.apiKey(override: store.settings.tmdbKeyOverride)
            if let url = await TMDB.trailerDirectURL(key: key, card: card) {
                let p = AVPlayer(url: url); p.isMuted = true
                trailer = p; if active { p.play() }
            }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if Task.isCancelled { break }
            withAnimation(.easeInOut(duration: 1.2)) { index = (index + 1) % cards.count }
        }
    }
}

struct KenBurns: View {
    var url: URL?
    @State private var zoom = false
    var body: some View {
        GeometryReader { geo in
            AsyncImage(url: url) { img in
                img.resizable().scaledToFill()
                    .scaleEffect(zoom ? 1.12 : 1.0)
                    .animation(.easeInOut(duration: 8), value: zoom)
            } placeholder: { Color.clear }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .onAppear { zoom = true }
    }
}

/// 发现详情：底部「点播源结果」一键查找，合并同名、可用源多的排前，点开显示全部来源。
struct DiscoverDetail: View {
    @EnvironmentObject var store: Store
    let card: TMDBCard
    @State private var merged: [MergedResult] = []
    @State private var searching = false
    @State private var searched = false
    @State private var expanded: Set<String> = []

    var body: some View {
        ZStack {
            PosterWallBackground(imageURL: card.backdropURL)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(card.title).font(.largeTitle.bold()).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(card.year)  \(card.stars)  TMDB \(String(format: "%.1f", card.voteAverage))")
                        .foregroundStyle(.yellow)
                    Text(card.overview).foregroundStyle(.white.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        Task { await findSources() }
                    } label: {
                        Label(searching ? "正在一键查找…" : "一键查找点播源",
                              systemImage: "magnifyingglass")
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(searching)

                    if searching {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在查找可用源…").foregroundStyle(.secondary)
                        }
                    } else if searched && merged.isEmpty {
                        Text(store.sites.isEmpty
                             ? "还没导入点播站点，先去点播页点 + 导入"
                             : "已启用的源里没找到这部，换个名字或多导入几个源")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(merged) { result in
                        GlassCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Button {
                                    if expanded.contains(result.id) { expanded.remove(result.id) }
                                    else { expanded.insert(result.id) }
                                } label: {
                                    HStack {
                                        Text(result.title).font(.headline).foregroundStyle(.primary)
                                            .lineLimit(1).truncationMode(.tail)
                                            .layoutPriority(1)
                                        Spacer()
                                        Text("\(result.sourceCount) 个可用源")
                                            .font(.caption.bold()).foregroundStyle(.green)
                                        Image(systemName: expanded.contains(result.id) ? "chevron.up" : "chevron.down")
                                    }
                                }.buttonStyle(.plain)
                                if expanded.contains(result.id) {
                                    ForEach(result.items) { item in
                                        NavigationLink(value: item) {
                                            HStack(spacing: 8) {
                                                Text(item.siteName)
                                                    .lineLimit(1)
                                                    .truncationMode(.tail)
                                                    .layoutPriority(1)
                                                Spacer(minLength: 8)
                                                if item.scoreValue > 0 {
                                                    Text(String(format: "%.1f", item.scoreValue))
                                                        .foregroundStyle(.yellow)
                                                }
                                                if let r = item.remarks { Text(r).foregroundStyle(.secondary).lineLimit(1) }
                                                Image(systemName: "play.circle")
                                            }.padding(.vertical, 6)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .contentShape(Rectangle())
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 96)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .navigationTitle(card.title)
        .navigationDestination(for: VodItem.self) { VodDetail(item: $0) }
    }

    private func findSources() async {
        searching = true; defer { searching = false }
        merged = await CMS.searchAll(sites: store.sites, keyword: card.title)
        searched = true
        if let first = merged.first { expanded = [first.id] }
    }
}
