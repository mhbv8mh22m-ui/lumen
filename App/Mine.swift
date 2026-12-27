import SwiftUI

/// 我的：点播站点管理 / 直播源管理 / 播放偏好 / 历史收藏 / 关于，管理统一收在这里。
struct MineHome: View {
    @EnvironmentObject var store: Store
    var body: some View {
        NavigationStack {
            List {
                Section("源管理") {
                    NavigationLink { SiteManageView() } label: {
                        Label("点播站点管理（\(store.sites.count)）", systemImage: "film.stack")
                    }
                    NavigationLink { ChannelManageView() } label: {
                        Label("直播源管理（\(store.channels.count)）", systemImage: "antenna.radiowaves.left.and.right")
                    }
                }
                Section("我的") {
                    NavigationLink { HistoryView() } label: {
                        Label("观看历史（\(store.history.count)）", systemImage: "clock.arrow.circlepath")
                    }
                    NavigationLink { FavoritesView() } label: {
                        Label("收藏（\(store.favorites.count)）", systemImage: "heart")
                    }
                }
                Section {
                    NavigationLink { SettingsView() } label: { Label("设置", systemImage: "gearshape") }
                    NavigationLink { AboutView() } label: { Label("关于", systemImage: "info.circle") }
                }
            }
            .navigationTitle("我的")
        }
    }
}

/// 站点管理：源测试筛选能用的源（批量测连通带进度、只显示可用开关）、
/// 批量多选删除、订阅 JSON 导入导出备份、请求头编辑。
struct SiteManageView: View {
    @EnvironmentObject var store: Store
    @State private var selection: Set<UUID> = []
    @State private var testing = false
    @State private var testedCount = 0
    @State private var showImport = false
    @State private var showBackup = false
    @State private var editSite: Site?

    private var shown: [Site] {
        store.settings.onlyUsableSites ? store.sites.filter { $0.lastTestOK == true } : store.sites
    }

    var body: some View {
        List {
            Section {
                Button {
                    Task { await testAll() }
                } label: {
                    Label(testing ? "测试中 \(testedCount)/\(store.sites.count)" : "批量测试连通性",
                          systemImage: "speedometer")
                }.disabled(testing || store.sites.isEmpty)
                if testing {
                    ProgressView(value: Double(testedCount), total: Double(max(1, store.sites.count)))
                }
                Toggle("只显示可用站点", isOn: $store.settings.onlyUsableSites)
                Button { showImport = true } label: { Label("导入点播源", systemImage: "plus") }
                Button { showBackup = true } label: { Label("订阅备份导入 / 导出", systemImage: "arrow.up.arrow.down") }
                if !selection.isEmpty {
                    Button("删除选中的 \(selection.count) 个", role: .destructive) {
                        store.deleteSites(ids: selection); selection = []
                    }
                }
            }
            Section("站点") {
                ForEach(shown) { site in
                    HStack(spacing: 10) {
                        Button {
                            if selection.contains(site.id) { selection.remove(site.id) }
                            else { selection.insert(site.id) }
                        } label: {
                            Image(systemName: selection.contains(site.id) ? "checkmark.circle.fill" : "circle")
                        }.buttonStyle(.plain)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(site.name)
                            Text(site.api).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if let ok = site.lastTestOK {
                                Text(ok ? "可用 · \(site.lastLatencyMs ?? 0)ms" : "失效 / 超时")
                                    .font(.caption.bold()).foregroundStyle(ok ? .green : .red)
                            }
                        }
                        Spacer()
                        Toggle("", isOn: binding(for: site)).labelsHidden()
                        Button { editSite = site } label: { Image(systemName: "slider.horizontal.3") }
                            .buttonStyle(.plain)
                    }
                }
                .onDelete { idx in
                    let ids = Set(idx.map { shown[$0].id })
                    store.deleteSites(ids: ids)
                }
            }
        }
        .navigationTitle("点播站点管理")
        .sheet(isPresented: $showImport) { ImportSheet(mode: .vod) }
        .sheet(isPresented: $showBackup) { BackupView() }
        .sheet(item: $editSite) { SiteEditView(site: $0) }
    }

    private func binding(for site: Site) -> Binding<Bool> {
        Binding(get: { store.sites.first { $0.id == site.id }?.enabled ?? false },
                set: { v in
                    if let i = store.sites.firstIndex(where: { $0.id == site.id }) {
                        store.sites[i].enabled = v
                    }
                })
    }

    /// 批量测试：并发逐条测，整体耗时约源数量 ÷ 并发，4 秒封顶。
    private func testAll() async {
        testing = true; testedCount = 0
        defer { testing = false }
        let targets = store.sites
        await withTaskGroup(of: (UUID, Bool, Int).self) { group in
            for site in targets {
                group.addTask {
                    let r = await CMS.test(site: site)
                    return (site.id, r.ok, r.latencyMs)
                }
            }
            for await (id, ok, ms) in group {
                if let i = store.sites.firstIndex(where: { $0.id == id }) {
                    store.sites[i].lastTestOK = ok
                    store.sites[i].lastLatencyMs = ms
                    store.sites[i].lastTestAt = Date()
                    if !ok { store.sites[i].enabled = false }   // 筛掉失效源，只留能用的
                }
                testedCount += 1
            }
        }
    }
}

struct SiteEditView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var site: Site
    var body: some View {
        NavigationStack {
            Form {
                Section("站点") {
                    TextField("名称", text: $site.name)
                    TextField("接口地址", text: $site.api)
                }
                Section("请求头") {
                    TextField("User-Agent（留空用默认）", text: $site.userAgent)
                    TextField("Referer（留空不带）", text: $site.referer)
                }
                Button("保存") {
                    if let i = store.sites.firstIndex(where: { $0.id == site.id }) {
                        store.sites[i] = site
                    }
                    dismiss()
                }
            }.navigationTitle("编辑站点")
        }
    }
}

/// 直播源管理：导入、刷新状态、批量删除、收藏标记。
struct ChannelManageView: View {
    @EnvironmentObject var store: Store
    @State private var selection: Set<UUID> = []
    @State private var showImport = false
    var body: some View {
        List {
            Section {
                Button { showImport = true } label: { Label("导入直播源", systemImage: "plus") }
                if !selection.isEmpty {
                    Button("删除选中的 \(selection.count) 个频道", role: .destructive) {
                        store.deleteChannels(ids: selection); selection = []
                    }
                }
                ForEach(store.importSources.filter { $0.kind == .live }.prefix(5)) { src in
                    HStack {
                        Text(src.label).font(.caption).lineLimit(1)
                        Spacer()
                        Text("\(src.itemCount) 个").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("频道") {
                ForEach(store.channels) { ch in
                    HStack(spacing: 10) {
                        Button {
                            if selection.contains(ch.id) { selection.remove(ch.id) }
                            else { selection.insert(ch.id) }
                        } label: {
                            Image(systemName: selection.contains(ch.id) ? "checkmark.circle.fill" : "circle")
                        }.buttonStyle(.plain)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(ch.name)
                            Text("\(ch.group) · \(ch.url)").font(.caption)
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if ch.favorite { Image(systemName: "heart.fill").foregroundStyle(.red) }
                    }
                }
                .onDelete { idx in
                    store.deleteChannels(ids: Set(idx.map { store.channels[$0].id }))
                }
            }
        }
        .navigationTitle("直播源管理")
        .sheet(isPresented: $showImport) { ImportSheet(mode: .live) }
    }
}

/// 订阅 JSON 导入导出备份。
struct BackupView: View {
    @EnvironmentObject var store: Store
    @State private var text = ""
    @State private var msg = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("导出（复制保存）") {
                    #if os(iOS)
                    TextEditor(text: .constant(store.exportJSON())).frame(minHeight: 140)
                    #else
                    Text("站点 \(store.sites.count) 个 · 频道 \(store.channels.count) 个，备份导出请在手机端操作")
                        .foregroundStyle(.secondary)
                    #endif
                }
                #if os(iOS)
                Section("导入备份（粘贴 JSON）") {
                    TextEditor(text: $text).frame(minHeight: 120)
                    Button("导入并覆盖") {
                        msg = store.importBackup(text) ? "导入成功" : "格式不对，没导入"
                    }.disabled(text.isEmpty)
                    if !msg.isEmpty { Text(msg) }
                }
                #endif
            }.navigationTitle("订阅备份")
        }
    }
}

/// 设置页：播放偏好（内核选择、默认线路、缓冲）、TMDB Key、清空历史/收藏。
struct SettingsView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            Section("播放") {
                Picker("播放内核", selection: $store.settings.kernel) {
                    ForEach(KernelKind.allCases, id: \.self) { k in
                        Text(k.available ? k.label : "\(k.label)（后续接入）").tag(k)
                    }
                }
                Text("第一版只接 AVPlayer 跑通 HLS/m3u8，VLC/mpv 插槽已预留。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("起播预缓冲")
                    Spacer()
                    Text("\(Int(store.settings.bufferSeconds)) 秒").foregroundStyle(.secondary)
                }
                #if os(iOS)
                Slider(value: $store.settings.bufferSeconds, in: 2...30, step: 1)
                #else
                HStack(spacing: 16) {
                    Button("-") { store.settings.bufferSeconds = max(2, store.settings.bufferSeconds - 1) }
                    Button("+") { store.settings.bufferSeconds = min(30, store.settings.bufferSeconds + 1) }
                }
                #endif
                TextField("默认线路名包含（留空不指定）", text: $store.settings.defaultLineKeyword)
            }
            Section("发现") {
                TextField("TMDB Key（留空读 Info.plist）", text: $store.settings.tmdbKeyOverride)
                    #if os(iOS)
                    .autocorrectionDisabled()
                    #endif
            }
            Section("数据") {
                Button("清空观看历史", role: .destructive) { store.history = [] }
                Button("清空收藏", role: .destructive) { store.favorites = [] }
            }
        }.navigationTitle("设置")
    }
}

struct HistoryView: View {
    @EnvironmentObject var store: Store
    @State private var play: PlayRequest?
    var body: some View {
        List(store.history) { h in
            Button {
                play = PlayRequest(title: h.title, episodeName: h.episodeName, url: h.url,
                                   poster: h.poster, siteName: h.siteName, resumeAt: h.position)
            } label: {
                HStack(spacing: 12) {
                    PosterImage(urlString: h.poster, height: 64).frame(width: 46)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(h.title) \(h.episodeName)").lineLimit(1)
                        if h.duration > 0 {
                            ProgressView(value: min(h.position, h.duration), total: h.duration)
                        }
                        Text(h.siteName).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.buttonStyle(.plain)
        }
        .navigationTitle("观看历史")
        .navigationDestination(item: $play) { PlayerView(request: $0) }
    }
}

struct FavoritesView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        List {
            ForEach(store.favorites) { f in
                HStack(spacing: 12) {
                    PosterImage(urlString: f.poster, height: 64).frame(width: 46)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(f.name).lineLimit(1)
                        Text(f.siteName).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { store.favorites.remove(atOffsets: $0) }
        }.navigationTitle("收藏")
    }
}

struct AboutView: View {
    var body: some View {
        List {
            Section {
                Text("光幕 LUMEN").font(.title3.bold())
                Text("发现 / 点播 / 直播三线，TV 与手机同一套代码。不内置任何片源，只播你自己导入的订阅；历史和收藏只存本机。")
                    .foregroundStyle(.secondary)
            }
        }.navigationTitle("关于")
    }
}
