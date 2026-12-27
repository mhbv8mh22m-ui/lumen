import Foundation

/// CMS JSON 接口：分类 / 列表 / 详情 / 搜索 / 源测试。只接 type 0/1。
enum CMS {
static func categories(site: Site) async -> [VodCategory] {
let (_, classes) = await fetch(site: site, query: [("ac", "videolist"), ("pg", "1")])
return classes
}

static func list(site: Site, typeId: String?, page: Int = 1) async -> [VodItem] {
var q: [(String, String)] = [("ac", "videolist"), ("pg", "\(page)")]
if let typeId,!typeId.isEmpty { q.append(("t", typeId))}
return await fetch(site: site, query: q).0
}

static func detail(site: Site, vodId: String) async -> VodItem? {
await fetch(site: site, query: [("ac", "videolist"), ("ids", vodId)]).0.first
}

static func search(site: Site, keyword: String) async -> [VodItem] {
await fetch(site: site, query: [("ac", "videolist"), ("wd", keyword)]).0
}

/// 一键查找：所有启用站点并发搜同名，合并成一条，按可用源数量多→少、数量相同按评分排。
static func searchAll(sites: [Site], keyword: String) async -> [MergedResult] {
let enabled = sites.filter(\.enabled)
var all: [VodItem] = []
await withTaskGroup(of: [VodItem].self) { group in
for site in enabled { group.addTask { await search(site: site, keyword: keyword)}}
for await items in group { all.append(contentsOf: items)}
}
let grouped = Dictionary(grouping: all) { normalize($0.name)}
return grouped.values.map { items in
MergedResult(title: items[0].name, items: items.sorted { $0.scoreValue > $1.scoreValue})
}.sorted {
if $0.sourceCount != $1.sourceCount { return $0.sourceCount > $1.sourceCount}
return $0.bestScore > $1.bestScore
}
}

/// 分波搜源：每源返回实时回调进度，先到先露，慢源不堵快源。
@MainActor
static func searchWave(sites: [Site], keyword: String,
                       onProgress: @escaping (Int, [VodItem]) -> Void) async {
var done = 0
await withTaskGroup(of: [VodItem].self) { group in
for site in sites { group.addTask { await search(site: site, keyword: keyword)}}
for await items in group {
if Task.isCancelled { group.cancelAll(); return }
done += 1
onProgress(done, items.filter { normalize($0.name).contains(normalize(keyword)) || normalize(keyword).contains(normalize($0.name))})
}
}
}

static func normalize(_ name: String) -> String {
name.lowercased().filter { !$0.isWhitespace && !"·-_:：()（）[]".contains($0)}
}

/// 源测试：逐条测连通，4 秒封顶；返回是否可用 + 延迟。
static func test(site: Site) async -> (ok: Bool, latencyMs: Int) {
let start = Date()
let items = await list(site: site, typeId: nil)
let ms = Int(Date().timeIntervalSince(start) * 1000)
return (!items.isEmpty, ms)
}

// MARK: 内部
private static func fetch(site: Site, query: [(String, String)]) async -> ([VodItem], [VodCategory]) {
guard var c = URLComponents(string: site.api) else { return ([], [])}
var items = c.queryItems ?? []
items.append(contentsOf: query.map { URLQueryItem(name: $0.0, value: $0.1)})
c.queryItems = items
guard let url = c.url else { return ([], [])}
var req = URLRequest(url: url, timeoutInterval: 6)
req.setValue(site.userAgent.isEmpty ? "Mozilla/5.0" : site.userAgent, forHTTPHeaderField: "User-Agent")
if !site.referer.isEmpty { req.setValue(site.referer, forHTTPHeaderField: "Referer")}
guard let (data, _) = try? await URLSession.shared.data(for: req),
let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ([], [])}
let classes = ((obj["class"] as? [[String: Any]]) ?? []).compactMap { cl -> VodCategory? in
guard let name = cl["type_name"] as? String else { return nil}
return VodCategory(id: "\(cl["type_id"] ?? "")", name: name)
}
let list = (obj["list"] as? [[String: Any]]) ?? []
let vods = list.map { v in
VodItem(id: "\(site.id)-\(v["vod_id"] ?? "")",
vodId: "\(v["vod_id"] ?? "")",
siteId: site.id, siteName: site.name,
name: (v["vod_name"] as? String) ?? "",
poster: v["vod_pic"] as? String,
remarks: v["vod_remarks"] as? String,
year: v["vod_year"] as? String,
score: v["vod_score"] as? String,
intro: stripHTML(v["vod_content"] as? String),
typeName: v["type_name"] as? String,
lines: parseLines(from: (v["vod_play_from"] as? String) ?? "",
urls: (v["vod_play_url"] as? String) ?? ""))
}
return (vods, classes)
}

private static func stripHTML(_ s: String?) -> String? {
guard let s else { return nil}
return s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// vod_play_from 以 $$$ 分线路，vod_play_url 同序；集以 # 分、名$址。
static func parseLines(from: String, urls: String) -> [PlayLine] {
let names = from.components(separatedBy: "$$$")
return urls.components(separatedBy: "$$$").enumerated().compactMap { i, chunk in
let eps = chunk.split(separator: "#").compactMap { part -> Episode? in
let kv = part.split(separator: "$", maxSplits: 1)
guard kv.count == 2, kv[1].hasPrefix("http") else { return nil}
return Episode(name: String(kv[0]), url: String(kv[1]))
}
guard !eps.isEmpty else { return nil}
return PlayLine(name: i < names.count && !names[i].isEmpty ? names[i] : "线路\(i + 1)", episodes: eps)
}
}
}
