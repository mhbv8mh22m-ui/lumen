import Foundation

/// 发现模块：TMDB 热门 + 搜索。Key 读 Info.plist 的 TMDBAPIKey，不硬编码；
/// 本机设置里填的 Key 优先。没 Key 不显示假数据。
struct TMDBCard: Identifiable, Hashable {
    var id: Int
    var mediaType: String           // movie / tv
    var title: String
    var overview: String
    var posterPath: String?
    var backdropPath: String?
    var voteAverage: Double
    var year: String
    var posterURL: URL? { posterPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w500\($0)") } }
    var backdropURL: URL? { backdropPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w1280\($0)") } }
    var stars: String {
        let full = Int((voteAverage / 2).rounded())
        return String(repeating: "★", count: max(0, min(5, full)))
            + String(repeating: "☆", count: max(0, 5 - full))
    }
}

enum TMDB {
    static func apiKey(override: String) -> String {
        if !override.isEmpty { return override }
        return (Bundle.main.object(forInfoDictionaryKey: "TMDBAPIKey") as? String) ?? ""
    }

    static func popularMovies(key: String) async -> [TMDBCard] { await fetch(path: "/movie/popular", key: key, type: "movie") }
    static func popularTV(key: String) async -> [TMDBCard] { await fetch(path: "/tv/popular", key: key, type: "tv") }
    static func trendingToday(key: String) async -> [TMDBCard] { await fetch(path: "/trending/all/day", key: key, type: nil) }
    static func nowPlaying(key: String) async -> [TMDBCard] { await fetch(path: "/movie/now_playing", key: key, type: "movie") }
    static func upcoming(key: String) async -> [TMDBCard] { await fetch(path: "/movie/upcoming", key: key, type: "movie") }
    static func topRatedMovies(key: String) async -> [TMDBCard] { await fetch(path: "/movie/top_rated", key: key, type: "movie") }
    static func topRatedTV(key: String) async -> [TMDBCard] { await fetch(path: "/tv/top_rated", key: key, type: "tv") }
    static func airingToday(key: String) async -> [TMDBCard] { await fetch(path: "/tv/airing_today", key: key, type: "tv") }

    /// 按类型发现（电影 genre id）：热门排序、至少 50 人评分，免得冷门片霸榜。
    static func genreMovies(key: String, genreID: Int) async -> [TMDBCard] {
        await fetch(path: "/discover/movie", key: key, type: "movie",
                    extra: [("with_genres", String(genreID)),
                            ("sort_by", "popularity.desc"),
                            ("vote_count.gte", "50")])
    }

    /// 下拉刷新时清货架缓存，强制重拉。
    static func clearCache() async { await ShelfCache.shared.clear() }
    static func search(key: String, keyword: String) async -> [TMDBCard] {
        await fetch(path: "/search/multi", key: key, type: nil, extra: [("query", keyword)])
    }

    /// 预告直链：只认能直播的 m3u8/mp4。TMDB videos 多是 YouTube key，苹果设备不能内嵌播，
    /// 拿不到直链就返回 nil，背景走海报 Ken Burns。
    static func trailerDirectURL(key: String, card: TMDBCard) async -> URL? {
        let obj = await raw(path: "/\(card.mediaType)/\(card.id)/videos", key: key)
        let results = (obj?["results"] as? [[String: Any]]) ?? []
        for v in results {
            guard let k = v["key"] as? String, k.hasPrefix("http"),
                  k.contains(".m3u8") || k.contains(".mp4") else { continue }
            return URL(string: k)
        }
        return nil
    }

    private static func fetch(path: String, key: String, type: String?,
                              extra: [(String, String)] = []) async -> [TMDBCard] {
        guard !key.isEmpty else { return [] }
        // 货架缓存 30 分钟：发现页十几行，4G 下别每次进页全量重拉；
        // 搜索不走缓存（query 每次不同，缓存了也用不上还占地方）。
        let cacheKey = path + "?" + extra.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
        let useCache = !path.hasPrefix("/search")
        if useCache, let hit = await ShelfCache.shared.get(cacheKey) { return hit }
        guard let obj = await raw(path: path, key: key, extra: extra) else { return [] }
        let results = (obj["results"] as? [[String: Any]]) ?? []
        let cards: [TMDBCard] = results.compactMap { r in
            let media = type ?? (r["media_type"] as? String) ?? "movie"
            guard media == "movie" || media == "tv" else { return nil }
            let title = (r["title"] as? String) ?? (r["name"] as? String) ?? ""
            guard !title.isEmpty else { return nil }
            let date = (r["release_date"] as? String) ?? (r["first_air_date"] as? String) ?? ""
            return TMDBCard(id: (r["id"] as? NSNumber)?.intValue ?? 0, mediaType: media, title: title,
                            overview: (r["overview"] as? String) ?? "",
                            posterPath: r["poster_path"] as? String,
                            backdropPath: r["backdrop_path"] as? String,
                            voteAverage: (r["vote_average"] as? NSNumber)?.doubleValue ?? 0,
                            year: String(date.prefix(4)))
        }
        if useCache, !cards.isEmpty { await ShelfCache.shared.set(cacheKey, cards) }
        return cards
    }

    private static func raw(path: String, key: String, extra: [(String, String)] = []) async -> [String: Any]? {
        var c = URLComponents(string: "https://api.themoviedb.org/3\(path)")!
        c.queryItems = [URLQueryItem(name: "api_key", value: key),
                        URLQueryItem(name: "language", value: "zh-CN")]
            + extra.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")  // v4 token 也能用
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

/// 货架结果内存缓存：30 分钟有效，失败（空结果）不缓存，下次进页重试。
actor ShelfCache {
    static let shared = ShelfCache()
    private var store: [String: (Date, [TMDBCard])] = [:]
    func get(_ key: String) -> [TMDBCard]? {
        guard let hit = store[key], Date().timeIntervalSince(hit.0) < 1800 else { return nil }
        return hit.1
    }
    func set(_ key: String, _ cards: [TMDBCard]) { store[key] = (Date(), cards) }
    func clear() { store.removeAll() }
}
