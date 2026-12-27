import Foundation

// MARK: - 点播站点
struct Site: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var api: String                 // CMS 接口地址（type 0/1）
    var enabled = true
    var userAgent: String = ""
    var referer: String = ""
    var lastTestOK: Bool? = nil     // 源测试结果
    var lastLatencyMs: Int? = nil
    var lastTestAt: Date? = nil
}

struct VodCategory: Identifiable, Hashable {
    var id: String
    var name: String
}

struct VodItem: Identifiable, Codable, Hashable {
    var id: String                  // siteId + vod_id
    var vodId: String
    var siteId: UUID
    var siteName: String
    var name: String
    var poster: String?
    var remarks: String?
    var year: String?
    var score: String?
    var intro: String?
    var typeName: String?
    var lines: [PlayLine] = []
    var scoreValue: Double { Double(score ?? "") ?? 0 }
}

struct PlayLine: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var episodes: [Episode]
    /// m3u8 线：线路名含 m3u8 或首集地址是 .m3u8。
    /// 默认选线只认它（dytt 类测可用实际播不了，
    /// 2026-12-27 用户定只把 m3u8 默认）。
    var isM3U8: Bool {
        name.lowercased().contains("m3u8")
            || (episodes.first?.url.lowercased().contains(".m3u8") ?? false)
    }
}

struct Episode: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var url: String
}

/// 一键查找合并结果：同一部片在多个可用源里合成一条
struct MergedResult: Identifiable {
    var id: String { title }
    var title: String
    var items: [VodItem]            // 每个来源一条
    var sourceCount: Int { items.count }
    var bestScore: Double { items.map(\.scoreValue).max() ?? 0 }
    var poster: String? { items.first?.poster }
}

// MARK: - 直播
struct LiveChannel: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var group: String
    var url: String
    var logo: String?
    var favorite = false
    var lastWatchedAt: Date?
}

struct ChannelGroup: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var count: Int
}

// MARK: - 导入源记录
struct ImportSource: Identifiable, Codable, Hashable {
    enum Kind: String, Codable { case vod, live }
    var id = UUID()
    var kind: Kind
    var label: String               // 链接或文件名
    var itemCount: Int
    var updatedAt = Date()
}

// MARK: - 历史 / 收藏
struct HistoryEntry: Identifiable, Codable, Hashable {
    var id: String                  // url
    var title: String
    var episodeName: String
    var url: String
    var poster: String?
    var siteName: String
    var position: Double = 0        // 续播秒数
    var duration: Double = 0
    var updatedAt = Date()
}

struct FavoriteItem: Identifiable, Codable, Hashable {
    var id: String { "\(siteId)-\(vodId)" }
    var vodId: String
    var siteId: UUID
    var siteName: String
    var name: String
    var poster: String?
    var addedAt = Date()
}

// MARK: - 设置（播放偏好）
enum KernelKind: String, Codable, CaseIterable {
    case avplayer, vlc, mpv
    var label: String {
        switch self {
        case .avplayer: return "AVPlayer（系统核）"
        case .vlc: return "VLC（预留插槽）"
        case .mpv: return "mpv（预留插槽）"
        }
    }
    var available: Bool { self == .avplayer }   // 第一版只接 AV，外核后续再接
}

struct AppSettings: Codable, Equatable {
    var kernel: KernelKind = .avplayer
    var bufferSeconds: Double = 6               // 起播预缓冲
    var defaultLineKeyword: String = ""         // 默认线路名包含此词优先
    var onlyUsableSites = false                 // 只显示可用站点
    var tmdbKeyOverride: String = ""            // 本机填的 Key（优先于 Info.plist）
}
