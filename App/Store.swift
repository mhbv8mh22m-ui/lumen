import Foundation

/// 存储走 JSON 文件（选定的 1B 方案）：全部本机保存，历史/收藏不上传。
@MainActor final class Store: ObservableObject {
    @Published var sites: [Site] = [] { didSet { save() } }
    @Published var channels: [LiveChannel] = [] { didSet { save() } }
    @Published var importSources: [ImportSource] = [] { didSet { save() } }
    @Published var history: [HistoryEntry] = [] { didSet { save() } }
    @Published var favorites: [FavoriteItem] = [] { didSet { save() } }
    @Published var settings = AppSettings() { didSet { save() } }
    @Published var lastChannelId: UUID? { didSet { save() } }
    @Published var hideCapsuleBar = false   // 播放页隐藏胶囊底栏，不落盘

    private struct Snapshot: Codable {
        var sites: [Site] = []
        var channels: [LiveChannel] = []
        var importSources: [ImportSource] = []
        var history: [HistoryEntry] = []
        var favorites: [FavoriteItem] = []
        var settings = AppSettings()
        var lastChannelId: UUID?
    }

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("lumen.json")
    }()
    private var loading = false

    init() {
        loading = true
        if let data = try? Data(contentsOf: fileURL),
           let s = try? JSONDecoder().decode(Snapshot.self, from: data) {
            sites = s.sites; channels = s.channels; importSources = s.importSources
            history = s.history; favorites = s.favorites; settings = s.settings
            lastChannelId = s.lastChannelId
        }
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let s = Snapshot(sites: sites, channels: channels, importSources: importSources,
                         history: history, favorites: favorites, settings: settings,
                         lastChannelId: lastChannelId)
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: fileURL, options: .atomic) }
    }

    // MARK: 点播导入：订阅配置 URL / 粘贴 JSON / 单个 CMS 地址
    /// 返回 (新增站点数, 不支持的 type3 数)
    func importVod(text: String, label: String) -> (Int, Int) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("http"), !t.contains("{") {
            let site = Site(name: URL(string: t)?.host ?? "站点", api: t)
            if !sites.contains(where: { $0.api == t }) { sites.append(site) }
            importSources.insert(ImportSource(kind: .vod, label: label, itemCount: 1), at: 0)
            return (1, 0)
        }
        guard let data = t.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["sites"] as? [[String: Any]] else { return (0, 0) }
        var added = 0, unsupported = 0
        for s in arr {
            let type = (s["type"] as? Int) ?? -1
            guard let api = s["api"] as? String, api.hasPrefix("http") else { continue }
            if type == 3 { unsupported += 1; continue }        // 插件源第一版标记不支持
            guard type == 0 || type == 1 else { continue }
            if sites.contains(where: { $0.api == api }) { continue }
            sites.append(Site(name: (s["name"] as? String) ?? "站点", api: api)); added += 1
        }
        importSources.insert(ImportSource(kind: .vod, label: label, itemCount: added), at: 0)
        return (added, unsupported)
    }

    func importVodFromURL(_ urlString: String) async -> (Int, Int) {
        let t = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: t) else { return (0, 0) }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let text = String(data: data, encoding: .utf8) else { return (0, 0) }
        if text.contains("\"sites\"") { return importVod(text: text, label: t) }
        return importVod(text: t, label: t)   // 不是 JSON 就当单个 CMS 地址
    }

    // MARK: 直播导入：m3u 链接或粘贴文本
    func importLive(text: String, label: String) -> Int {
        var group = "未分组"; var pending: (name: String, group: String, logo: String?)?
        var added = 0
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXTINF") {
                let name = line.split(separator: ",").last.map { String($0).trimmingCharacters(in: .whitespaces) } ?? "频道"
                if let g = Self.attr("group-title", in: line) { group = g }
                pending = (name, group, Self.attr("tvg-logo", in: line))
            } else if line.hasPrefix("http"), let p = pending {
                if !channels.contains(where: { $0.url == line && $0.name == p.name }) {
                    channels.append(LiveChannel(name: p.name, group: p.group, url: line, logo: p.logo)); added += 1
                }
                pending = nil
            }
        }
        importSources.insert(ImportSource(kind: .live, label: label, itemCount: added), at: 0)
        return added
    }

    func importLiveFromURL(_ urlString: String) async -> Int {
        let t = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: t) else { return 0 }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let text = String(data: data, encoding: .utf8) else { return 0 }
        return importLive(text: text, label: t)
    }

    private static func attr(_ key: String, in line: String) -> String? {
        guard let r = line.range(of: "\(key)=\"") else { return nil }
        return String(line[r.upperBound...].prefix { $0 != "\"" })
    }

    // MARK: 批量管理 / 备份
    func deleteSites(ids: Set<UUID>) { sites.removeAll { ids.contains($0.id) } }
    func deleteChannels(ids: Set<UUID>) { channels.removeAll { ids.contains($0.id) } }

    func exportJSON() -> String {
        let s = Snapshot(sites: sites, channels: channels, importSources: importSources,
                         history: history, favorites: favorites, settings: settings,
                         lastChannelId: lastChannelId)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? enc.encode(s)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    func importBackup(_ text: String) -> Bool {
        guard let data = text.data(using: .utf8),
              let s = try? JSONDecoder().decode(Snapshot.self, from: data) else { return false }
        sites = s.sites; channels = s.channels; importSources = s.importSources
        history = s.history; favorites = s.favorites; settings = s.settings
        lastChannelId = s.lastChannelId
        return true
    }

    // MARK: 历史 / 收藏
    func recordHistory(_ e: HistoryEntry) {
        history.removeAll { $0.id == e.id }
        history.insert(e, at: 0)
        if history.count > 100 { history = Array(history.prefix(100)) }
    }
    func updatePosition(url: String, position: Double, duration: Double) {
        guard let i = history.firstIndex(where: { $0.id == url }) else { return }
        history[i].position = position; history[i].duration = duration; history[i].updatedAt = Date()
    }
    func toggleFavorite(_ item: VodItem) {
        if favorites.contains(where: { $0.id == "\(item.siteId)-\(item.vodId)" }) {
            favorites.removeAll { $0.id == "\(item.siteId)-\(item.vodId)" }
        } else {
            favorites.insert(FavoriteItem(vodId: item.vodId, siteId: item.siteId,
                                          siteName: item.siteName, name: item.name, poster: item.poster), at: 0)
        }
    }
    func isFavorite(_ item: VodItem) -> Bool {
        favorites.contains { $0.id == "\(item.siteId)-\(item.vodId)" }
    }
}
