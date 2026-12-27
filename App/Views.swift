import SwiftUI

/// Tab 顺序：发现 → 点播 → 直播 → 我的。
/// 源管理做页面内按钮，不单独加 Tab；粘贴入口在点播/直播页的 +，管理统一收进「我的」。
struct RootView: View {
    var body: some View {
        TabView {
            DiscoverHome().tabItem { Label("发现", systemImage: "sparkles") }
            VodHome().tabItem { Label("点播", systemImage: "film") }
            LiveHome().tabItem { Label("直播", systemImage: "tv") }
            MineHome().tabItem { Label("我的", systemImage: "gearshape") }
        }
        .tint(Color(red: 0.95, green: 0.78, blue: 0.42))
        .preferredColorScheme(.dark)
    }
}

/// 大背景海报墙风格：全屏模糊背景 + 毛玻璃前景卡。
struct PosterWallBackground: View {
    var imageURL: URL?
    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.09).ignoresSafeArea()
            if let imageURL {
                // 背景图必须限死在屏幕尺寸内并裁切：
                // scaledToFill 不给 frame 时图片原尺寸会把
                // ZStack/ScrollView 内容撑到几千宽，文字全被
                // 挤出屏幕（真机一键查找结果排版坏掉）。
                GeometryReader { geo in
                    AsyncImage(url: imageURL) { img in
                        img.resizable().scaledToFill()
                    } placeholder: { Color.clear }
                    .frame(width: geo.size.width,
                           height: geo.size.height)
                    .clipped()
                }
                .ignoresSafeArea()
                .blur(radius: 40)
                .overlay(Color.black.opacity(0.45).ignoresSafeArea())
            }
        }
    }
}

struct GlassCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.12)))
    }
}

struct PosterImage: View {
    var urlString: String?
    var height: CGFloat = 160
    var body: some View {
        AsyncImage(url: urlString.flatMap(URL.init)) { img in
            img.resizable().scaledToFill()
        } placeholder: {
            ZStack { Color.white.opacity(0.08); Image(systemName: "film").foregroundStyle(.secondary) }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct VodPosterCard: View {
    let item: VodItem
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PosterImage(urlString: item.poster)
            Text(item.name).font(.subheadline).lineLimit(1)
            HStack(spacing: 6) {
                if let r = item.remarks, !r.isEmpty {
                    Text(r).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if item.scoreValue > 0 {
                    Text(String(format: "%.1f", item.scoreValue))
                        .font(.caption.bold()).foregroundStyle(.yellow)
                }
            }
        }
    }
}

/// 导入页：两种粘贴对象——订阅配置 URL（sites 数组 JSON）/ 单个 CMS 地址；
/// 直播为 m3u 链接。TV 端唤起键盘时可用手机当遥控键盘粘贴（系统原生支持）。
struct ImportSheet: View {
    enum Mode { case vod, live }
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let mode: Mode
    @State private var link = ""
    @State private var pasted = ""
    @State private var msg = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section(mode == .vod ? "订阅配置链接 / CMS 地址" : "m3u 订阅链接") {
                    TextField("粘贴链接", text: $link)
                        #if os(iOS)
                        .keyboardType(.URL).autocorrectionDisabled()
                        #endif
                    Button(busy ? "导入中…" : "导入链接") { Task { await importLink() } }
                        .disabled(busy || link.isEmpty)
                }
                #if os(iOS)
                Section(mode == .vod ? "或粘贴 JSON 配置" : "或粘贴 m3u 文本") {
                    TextEditor(text: $pasted).frame(minHeight: 120)
                    Button("导入粘贴内容") { importPasted() }.disabled(pasted.isEmpty)
                }
                #endif
                if !msg.isEmpty { Section { Text(msg) } }
            }
            .navigationTitle(mode == .vod ? "导入点播源" : "导入直播源")
            .toolbar { Button("完成") { dismiss() } }
        }
    }

    private func importLink() async {
        busy = true; defer { busy = false }
        if mode == .vod {
            let (added, unsupported) = await store.importVodFromURL(link)
            msg = "新增 \(added) 个站点" + (unsupported > 0 ? "，\(unsupported) 个插件源第一版不支持" : "")
        } else {
            msg = "新增 \(await store.importLiveFromURL(link)) 个频道"
        }
    }

    private func importPasted() {
        if mode == .vod {
            let (added, unsupported) = store.importVod(text: pasted, label: "粘贴导入")
            msg = "新增 \(added) 个站点" + (unsupported > 0 ? "，\(unsupported) 个插件源第一版不支持" : "")
        } else {
            msg = "新增 \(store.importLive(text: pasted, label: "粘贴导入")) 个频道"
        }
    }
}
