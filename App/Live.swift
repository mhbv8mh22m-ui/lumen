import SwiftUI

/// 直播聚合台：只管理 m3u 频道列表（收藏、分组、最近观看），不内置内容。
/// 播放页起播、上下切台、记住上次频道。
struct LiveHome: View {
    @EnvironmentObject var store: Store
    @State private var group = "全部"
    @State private var keyword = ""
    @State private var showImport = false
    @State private var showManage = false
    @State private var play: PlayRequest?

    private var groups: [ChannelGroup] {
        var counts: [String: Int] = [:]
        for ch in store.channels { counts[ch.group, default: 0] += 1 }
        return [ChannelGroup(name: "全部", count: store.channels.count),
                ChannelGroup(name: "收藏", count: store.channels.filter(\.favorite).count),
                ChannelGroup(name: "最近", count: store.channels.filter { $0.lastWatchedAt != nil }.count)]
            + counts.keys.sorted().map { ChannelGroup(name: $0, count: counts[$0] ?? 0) }
    }

    private var shown: [LiveChannel] {
        var list = store.channels
        switch group {
        case "全部": break
        case "收藏": list = list.filter(\.favorite)
        case "最近": list = list.filter { $0.lastWatchedAt != nil }
            .sorted { ($0.lastWatchedAt ?? .distantPast) > ($1.lastWatchedAt ?? .distantPast) }
        default: list = list.filter { $0.group == group }
        }
        if !keyword.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(keyword) } }
        return list
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PosterWallBackground(imageURL: nil)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if store.channels.isEmpty {
                            GlassCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("还没导入直播").font(.title3.bold())
                                    Text("点右上角 + 粘贴 m3u 订阅链接导入频道。")
                                        .foregroundStyle(.secondary)
                                }
                            }.padding(.top, 40)
                        }
                        if let last = store.channels.first(where: { $0.id == store.lastChannelId }) {
                            Button { start(last) } label: {
                                Label("继续看：\(last.name)", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity).padding(.vertical, 6)
                            }.buttonStyle(.borderedProminent)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(groups) { g in
                                    Button("\(g.name) \(g.count)") { group = g.name }
                                        .buttonStyle(.borderedProminent)
                                        .tint(g.name == group ? .blue : .gray.opacity(0.5))
                                }
                            }
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 14)], spacing: 14) {
                            ForEach(shown) { ch in
                                channelCard(ch)
                            }
                        }
                    }.padding()
                }
            }
            .navigationTitle("直播")
            .searchable(text: $keyword, prompt: "搜频道")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { showManage = true } label: { Label("源管理", systemImage: "list.bullet.rectangle") }
                    Button { showImport = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showImport) { ImportSheet(mode: .live) }
            .sheet(isPresented: $showManage) { ChannelManageView() }
            .navigationDestination(item: $play) { PlayerView(request: $0, liveChannels: shown) }
        }
    }

    private func channelCard(_ ch: LiveChannel) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("LIVE").font(.caption2.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.red, in: Capsule())
                    Spacer()
                    Button {
                        if let i = store.channels.firstIndex(where: { $0.id == ch.id }) {
                            store.channels[i].favorite.toggle()
                        }
                    } label: {
                        Image(systemName: ch.favorite ? "heart.fill" : "heart")
                            .foregroundStyle(ch.favorite ? .red : .secondary)
                    }.buttonStyle(.plain)
                }
                if let logo = ch.logo, let url = URL(string: logo) {
                    AsyncImage(url: url) { img in img.resizable().scaledToFit() }
                        placeholder: { Color.clear }
                        .frame(height: 36)
                }
                Button { start(ch) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ch.name).font(.headline).lineLimit(1)
                        Text(ch.group).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
            }
        }
    }

    private func start(_ ch: LiveChannel) {
        store.lastChannelId = ch.id
        if let i = store.channels.firstIndex(where: { $0.id == ch.id }) {
            store.channels[i].lastWatchedAt = Date()
        }
        play = PlayRequest(title: ch.name, url: ch.url, isLive: true)
    }
}
