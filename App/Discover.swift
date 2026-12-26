import SwiftUI
import AVKit

/// 发现：TMDB 热门大背景海报墙。背景条目取热门前 10，
/// 海报 + 视频混合轮播（有预告直链播视频，没有走海报 Ken Burns），静音淡入淡出，
/// 离开页面暂停。点卡进详情，一键查找点播源。
struct DiscoverHome: View {
    @EnvironmentObject var store: Store
    @State private var movies: [TMDBCard] = []
    @State private var shows: [TMDBCard] = []
    @State private var keyword = ""
    @State private var results: [TMDBCard] = []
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
                            cardRow(title: "搜索结果", cards: results)
                        } else {
                            if let hero = backdrop.indices.contains(bgIndex) ? backdrop[bgIndex] : nil {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(hero.title).font(.largeTitle.bold()).lineLimit(2)
                                    Text("\(hero.year)  \(hero.stars)  \(String(format: "%.1f", hero.voteAverage))")
                                        .foregroundStyle(.yellow)
                                    Text(hero.overview).lineLimit(3).foregroundStyle(.white.opacity(0.85))
                                }
                                .frame(maxWidth: 640, alignment: .leading)
                                .padding(.top, 120)
                            }
                            cardRow(title: "热门电影", cards: movies)
                            cardRow(title: "热门剧集", cards: shows)
                        }
                    }.padding()
                }
            }
            .navigationTitle("发现")
            .searchable(text: $keyword, prompt: "搜电影 / 剧集")
            .onSubmit(of: .search) { Task { results = await TMDB.search(key: key, keyword: keyword) } }
            .task { await load() }
            .refreshable { await load() }
            .navigationDestination(for: TMDBCard.self) { DiscoverDetail(card: $0) }
        }
    }

    private func load() async {
        guard !key.isEmpty, !loading else { return }
        loading = true; defer { loading = false }
        async let m = TMDB.popularMovies(key: key)
        async let t = TMDB.popularTV(key: key)
        movies = await m; shows = await t
    }

    private func cardRow(title: String, cards: [TMDBCard]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(cards) { card in
                        NavigationLink(value: card) {
                            VStack(alignment: .leading, spacing: 6) {
                                AsyncImage(url: card.posterURL) { img in
                                    img.resizable().scaledToFill()
                                } placeholder: { Color.white.opacity(0.08) }
                                .frame(width: 130, height: 190)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                Text(card.title).font(.subheadline).lineLimit(1).frame(width: 130, alignment: .leading)
                                Text("\(card.stars) \(String(format: "%.1f", card.voteAverage))")
                                    .font(.caption).foregroundStyle(.yellow)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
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
