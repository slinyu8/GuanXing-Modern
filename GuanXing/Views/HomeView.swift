import SwiftUI
import GuanXingCore

@MainActor
@Observable
final class HomeModel {
    var sections: [String: [VodItem]] = [:]
    var categories: [String] = []
    var selectedCategory = "全部"
    var selectedSourceID: String?
    var isLoading = false
    var errorMessage: String?
    var hasLoaded = false
    var currentPage = 1
    var pageCount = 1
    var heroItem: VodItem?
    private var storedApp: AppModel?

    func bind(_ app: AppModel) {
        storedApp = app
    }

    func load(app: AppModel, force: Bool = false) async {
        if hasLoaded && !force { return }
        let source: VodSource?
        if let selectedSourceID {
            source = app.sources.first { $0.id == selectedSourceID }
        } else {
            source = app.enabledSources.first
        }
        guard let source else {
            errorMessage = "还没有可用的点播源，请先在设置中导入。"
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let client = SourceClient(source: source)
            let page = try await client.latest(page: 1)
            let classes: [VodCategory]
            do {
                classes = try await client.categories()
            } catch {
                classes = []
            }
            sections["最新上线"] = page.items
            heroItem = page.items.randomElement()
            categories = classes
                .filter { ($0.parentID ?? "0") == "0" || $0.parentID == nil }
                .map(\.name)
            currentPage = page.page
            pageCount = page.pageCount
            hasLoaded = true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func refresh() async {
        guard let app = storedApp else { return }
        hasLoaded = false
        await load(app: app, force: true)
    }

    func select(sourceID: String) {
        guard selectedSourceID != sourceID else { return }
        selectedSourceID = sourceID
        selectedCategory = "全部"
        sections = [:]
        categories = []
        heroItem = nil
        hasLoaded = false
    }

    func loadCategory(app: AppModel, category: String) async {
        guard selectedCategory == category else { return }
        guard let source = app.sources.first(where: { $0.id == selectedSourceID }) ?? app.enabledSources.first else {
            return
        }
        isLoading = true
        defer { isLoading = false }
        sections = [:]
        do {
            let client = SourceClient(source: source)
            if category == "全部" {
                let page = try await client.latest()
                sections["最新上线"] = page.items
            } else {
                let categories = try await client.categories()
                guard let matched = categories.first(where: { $0.name == category }) else { return }
                let page = try await client.list(typeID: matched.id, page: 1)
                sections[category] = page.items
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppRouter.self) private var router
    @State private var model = HomeModel()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                hero
                sectionHeader("光影风向标", subtitle: "最近值得看的电影")
                posterRail(Array((model.sections["最新上线"] ?? []).prefix(12)))
                sectionHeader("继续探索", subtitle: "换一个片单，换一种心情")
                categoryStrip
                content
                sourceShelf
            }
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .refreshable { await model.refresh() }
        .background(GXTheme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { model.bind(app); await model.load(app: app) }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { router.openSearch() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "sparkles").foregroundStyle(GXTheme.gold)
                    Text("Marco Movie").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                }
            }.buttonStyle(.plain)
            Spacer()
            Button { router.push(.sourceManager) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "shippingbox")
                    Text(model.currentSourceName).lineLimit(1)
                    Image(systemName: "chevron.down")
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(.white.opacity(0.10), in: Capsule())
            }.buttonStyle(.plain)
            Button { router.openSearch() } label: {
                Image(systemName: "qrcode.viewfinder").font(.system(size: 17, weight: .medium))
                    .frame(width: 34, height: 34).foregroundStyle(.white)
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 18).padding(.top, 8)
    }

    private var hero: some View {
        ZStack(alignment: .topLeading) {
            if let item = model.heroItem {
                Button { router.push(.detail(item)) } label: {
                    ZStack(alignment: .bottomLeading) {
                        RemoteImage(url: item.pic, title: item.name)
                            .frame(width: GXLayout.screenWidth, height: 590)
                            .clipped()
                        LinearGradient(colors: [.black.opacity(0.48), .clear, .black.opacity(0.18), GXTheme.background], startPoint: .top, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles").font(.caption2)
                                Text("今日首推 · \(item.sourceName)")
                            }
                            .font(.caption2.weight(.semibold)).foregroundStyle(GXTheme.gold)
                            Text(item.name).font(.system(size: 34, weight: .heavy)).foregroundStyle(.white)
                                .lineLimit(2).shadow(color: .black.opacity(0.5), radius: 8)
                            HStack(spacing: 8) {
                                meta(item.year); meta(item.area)
                                if let score = item.score, !score.isEmpty, score != "0.0" { meta("★ \(score)", gold: true) }
                                meta(item.sourceName)
                            }
                            Button { router.push(.detail(item)) } label: {
                                Label("立即观看", systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold)).foregroundStyle(.black.opacity(0.85))
                                    .padding(.horizontal, 24).padding(.vertical, 12)
                                    .background(GXTheme.gold, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 22).padding(.bottom, 36)
                    }
                    .frame(width: GXLayout.screenWidth, height: 590)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                pageDots
            } else {
                Color.black.frame(height: 560).overlay {
                    if model.isLoading { ProgressView().tint(GXTheme.gold) }
                }
            }
            header.zIndex(3)
        }
        .frame(width: GXLayout.screenWidth, height: 590, alignment: .topLeading)
        .padding(.horizontal, -18)
    }

    private var pageDots: some View {
        HStack(spacing: 5) {
            Capsule().fill(GXTheme.gold).frame(width: 16, height: 4)
            ForEach(0..<3, id: \.self) { _ in Capsule().fill(.white.opacity(0.35)).frame(width: 4, height: 4) }
        }
        .frame(maxWidth: .infinity).padding(.bottom, 15)
    }

    private func sectionHeader(_ title: String, subtitle: String? = nil) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 21, weight: .bold)).foregroundStyle(.white)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(GXTheme.secondaryText) }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(GXTheme.secondaryText)
        }.padding(.horizontal, 18)
    }

    private func posterRail(_ items: [VodItem]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(items) { item in
                    Button { router.push(.detail(item)) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            RemoteImage(url: item.pic, title: item.name)
                                .frame(width: 150, height: 210)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(alignment: .topTrailing) {
                                    if let score = item.score, !score.isEmpty, score != "0.0" {
                                        Text(score).font(.caption2.weight(.bold)).foregroundStyle(.black.opacity(0.8))
                                            .padding(.horizontal, 7).padding(.vertical, 4)
                                            .background(GXTheme.gold, in: Capsule()).padding(8)
                                    }
                                }
                            Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                            Text([item.year, item.typeName].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption2).foregroundStyle(GXTheme.secondaryText).lineLimit(1)
                        }.frame(width: 150, alignment: .leading)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 18)
        }.scrollClipDisabled()
    }

    private func meta(_ value: String?, gold: Bool = false) -> some View {
        Text(value ?? "").font(.caption2.weight(.medium))
            .foregroundStyle(gold ? GXTheme.gold : .white.opacity(0.76))
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(.white.opacity(0.12), in: Capsule())
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(["全部"] + model.categories, id: \.self) { title in
                    Button {
                        model.selectedCategory = title
                        Task { await model.loadCategory(app: app, category: title) }
                    } label: {
                        Text(title).font(.subheadline.weight(.medium))
                            .foregroundStyle(model.selectedCategory == title ? .black.opacity(0.85) : .white.opacity(0.8))
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .background(model.selectedCategory == title ? GXTheme.gold : GXTheme.surface, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 18)
        }.scrollClipDisabled()
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            if model.isLoading && model.sections.isEmpty {
                ProgressView().tint(GXTheme.gold).frame(maxWidth: .infinity)
            } else if let error = model.errorMessage, model.sections.isEmpty {
                EmptyViewState(icon: "wifi.exclamationmark", title: "没有连上片源", message: error, actionTitle: "重试") {
                    Task { await model.load(app: app, force: true) }
                }
            } else {
                ForEach(model.sections.keys.sorted(), id: \.self) { key in
                    if let items = model.sections[key], !items.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            sectionHeader(key, subtitle: "共 \(items.count) 部")
                            posterRail(items)
                        }
                    }
                }
            }
        }
    }

    private var sourceShelf: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("我的片源", subtitle: "\(app.sources.count) 个片源 · 点按切换")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(app.sources) { source in
                        Button {
                            model.select(sourceID: source.id)
                            Task { await model.load(app: app, force: true) }
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(source.isEnabled ? GXTheme.success : GXTheme.secondaryText).frame(width: 6, height: 6)
                                Text(source.name).font(.caption.weight(.medium)).foregroundStyle(.white)
                            }.padding(.horizontal, 13).padding(.vertical, 10)
                            .background(GXTheme.surface, in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 18)
            }.scrollClipDisabled()
        }
    }
}

private extension HomeModel {
    var currentSourceName: String {
        storedApp?.sources.first { $0.id == selectedSourceID }?.name
            ?? storedApp?.enabledSources.first?.name ?? "切换片源"
    }
}
