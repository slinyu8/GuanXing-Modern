import SwiftUI
import UIKit
import GuanXingCore

@MainActor
@Observable
final class DetailModel {
    var detail: VodDetail?
    var isLoading = false
    var errorMessage: String?
    var selectedLine = 0
    var episodeOrder = 0
    var episodeIndex = 0
    var showAllEpisodes = false

    var line: PlayLine? {
        guard let detail, detail.lines.indices.contains(selectedLine) else { return nil }
        return detail.lines[selectedLine]
    }

    var episodes: [Episode] {
        guard let line else { return [] }
        return episodeOrder == 0 ? line.episodes : Array(line.episodes.reversed())
    }

    func load(item: VodItem, app: AppModel) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        guard let source = app.source(for: item.sourceID) else {
            errorMessage = "这个源已被移除，请换一个结果。"
            return
        }
        do {
            detail = try await SourceClient(source: source).detail(vodID: item.vodID, link: item.tag)
            if let history = app.history(for: item), let matchedLine = detail?.lines.firstIndex(where: { $0.name == history.lineName }) {
                selectedLine = matchedLine
                episodeIndex = min(max(history.episodeIndex, 0), max(0, (detail?.lines[matchedLine].episodes.count ?? 1) - 1))
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

struct DetailView: View {
    let item: VodItem

    @Environment(AppModel.self) private var app
    @Environment(AppRouter.self) private var router
    @State private var model = DetailModel()
    @State private var showExternalMenu = false
    @State private var externalMessage: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                mediaHero
                actionRow
                if let detail = model.detail {
                    if let content = detail.content, !content.isEmpty { synopsis(content) }
                    if let actor = detail.actor, !actor.isEmpty { castBlock(actor) }
                    linePicker(detail)
                    episodeGrid(detail)
                } else if model.isLoading {
                    loadingBlock
                } else if let error = model.errorMessage {
                    EmptyViewState(
                        icon: "exclamationmark.triangle",
                        title: "暂时打不开这部片",
                        message: error,
                        actionTitle: "重新加载"
                    ) {
                        Task { await model.load(item: item, app: app) }
                    }
                }
            }
            .padding(.bottom, 36)
        }
        .scrollIndicators(.hidden)
        .gxScreenBackground()
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task {
            await model.load(item: item, app: app)
        }
        .confirmationDialog("用其他播放器打开", isPresented: $showExternalMenu, titleVisibility: .visible) {
            Button("Infuse（推荐 4K HDR）") { openExternal(.infuse) }
            Button("VLC") { openExternal(.vlc) }
            Button("nPlayer") { openExternal(.nplayer) }
            Button("系统分享 / 其他 App") { openExternal(.share) }
            Button("复制直链") { copyExternalURL() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("极影视只输出原始文件，MKV / H.265 / DTS 需要由支持软解的播放器播放。")
        }
        .alert(
            "提示",
            isPresented: Binding(
                get: { externalMessage != nil },
                set: { if !$0 { externalMessage = nil } }
            )
        ) {
            Button("好", role: .cancel) { externalMessage = nil }
        } message: {
            Text(externalMessage ?? "")
        }
    }

    @MainActor
    private func currentPlayURL() -> String? {
        guard let line = model.line, line.episodes.indices.contains(model.episodeIndex) else { return nil }
        return line.episodes[model.episodeIndex].url
    }

    @MainActor
    private func openExternal(_ app: ExternalPlayerApp) {
        guard let url = currentPlayURL(), !url.isEmpty else {
            externalMessage = "这部片还没有可用的播放地址"
            return
        }
        if let error = ExternalPlayer.open(app, urlString: url) {
            externalMessage = error
        } else if app != .share {
            externalMessage = "正在用 \(app.displayName) 打开…（首次使用可能需要在该 App 里确认一次）"
        }
    }

    @MainActor
    private func copyExternalURL() {
        guard let url = currentPlayURL() else { return }
        ExternalPlayer.copyToPasteboard(url)
        externalMessage = "直链已复制，可粘贴到任意播放器。"
    }

    private var mediaHero: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    RemoteImage(url: item.pic, title: item.name)
                        .frame(width: GXLayout.screenWidth, height: 535).clipped()
                    LinearGradient(colors: [.black.opacity(0.35), .clear, .black.opacity(0.12), GXTheme.background], startPoint: .top, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(item.name).font(.system(size: 32, weight: .heavy)).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.45), radius: 8)
                        HStack(spacing: 7) {
                            heroMeta(item.year); heroMeta(item.area); heroMeta(item.typeName)
                            if let score = item.score, !score.isEmpty, score != "0.0" { heroMeta("★ \(score)", gold: true) }
                            heroMeta(item.sourceName)
                        }
                        if !item.displayMeta.isEmpty {
                            Text(item.displayMeta).font(.caption).foregroundStyle(.white.opacity(0.65))
                        }
                    }.padding(.horizontal, 20).padding(.bottom, 26)
                }
            }
            .frame(width: GXLayout.screenWidth, height: 535)
            HStack(spacing: 14) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .bold))
                        .frame(width: 38, height: 38).foregroundStyle(.white)
                        .background(.black.opacity(0.28), in: Circle())
                }.buttonStyle(.plain)
                Spacer()
                Button { router.push(.sourceManager) } label: {
                    Image(systemName: "shippingbox").font(.system(size: 15, weight: .semibold))
                        .frame(width: 38, height: 38).foregroundStyle(.white)
                        .background(.black.opacity(0.28), in: Circle())
                }.buttonStyle(.plain)
                Button { showExternalMenu = true } label: {
                    Image(systemName: "arrow.down.to.line").font(.system(size: 15, weight: .semibold))
                        .frame(width: 38, height: 38).foregroundStyle(.white)
                        .background(.black.opacity(0.28), in: Circle())
                }.buttonStyle(.plain)
                Button { app.toggleFavorite(item) } label: {
                    Image(systemName: app.isFavorite(item) ? "heart.fill" : "heart").font(.system(size: 16, weight: .semibold))
                        .frame(width: 38, height: 38).foregroundStyle(app.isFavorite(item) ? GXTheme.gold : .white)
                        .background(.black.opacity(0.28), in: Circle())
                }.buttonStyle(.plain)
            }.padding(.horizontal, 18).padding(.top, 8)
        }
        .frame(width: GXLayout.screenWidth, height: 535, alignment: .top)
        .padding(.horizontal, -18)
    }

    private func heroMeta(_ value: String?, gold: Bool = false) -> some View {
        Text(value ?? "").font(.caption2.weight(.medium))
            .foregroundStyle(gold ? GXTheme.gold : .white.opacity(0.82))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.white.opacity(0.13), in: Capsule())
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                playCurrent()
            } label: {
                HStack {
                    Image(systemName: "play.fill")
                    Text(playButtonTitle)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(GXPrimaryButtonStyle())
            .disabled(model.detail?.lines.isEmpty ?? true)

            Button {
                app.toggleFavorite(item)
            } label: {
                Image(systemName: app.isFavorite(item) ? "star.fill" : "star")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(app.isFavorite(item) ? GXTheme.gold : .white)
                    .frame(width: 46, height: 46)
                    .background(GXTheme.surface, in: Circle())
                    .overlay(Circle().stroke(GXTheme.stroke, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
    }

    private var playButtonTitle: String {
        if let history = app.history(for: item), history.position > 5 {
            return "继续观看 · \(history.episodeName)"
        }
        return "从第一集开始"
    }

    private func castBlock(_ actors: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("演职人员").font(.title3.weight(.bold)).foregroundStyle(.white); Spacer(); Text("\(actors.split(separator: ",").count) 位").font(.caption).foregroundStyle(GXTheme.secondaryText) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(Array(actors.split(separator: ",").prefix(12)), id: \.self) { actor in
                        VStack(spacing: 7) {
                            Circle().fill(GXTheme.surfaceElevated).frame(width: 66, height: 66)
                                .overlay { Text(String(actor.trimmingCharacters(in: .whitespaces).prefix(1))).font(.title2.weight(.semibold)).foregroundStyle(GXTheme.gold) }
                            Text(String(actor)).font(.caption).foregroundStyle(.white.opacity(0.88)).lineLimit(1)
                            Text("演员").font(.caption2).foregroundStyle(GXTheme.secondaryText)
                        }.frame(width: 70)
                    }
                }
            }.scrollClipDisabled()
        }
        .padding(.horizontal, 18)
    }

    private func infoBlock(_ detail: VodDetail) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if let director = detail.director, !director.isEmpty {
                infoLine(label: "导演", value: director)
            }
            if let actor = detail.actor, !actor.isEmpty {
                infoLine(label: "主演", value: actor)
            }
            infoLine(label: "线路", value: "\(detail.lines.count) 条播放线路")
        }
        .padding(.horizontal, 18)
    }

    private func infoLine(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(GXTheme.secondaryText)
                .frame(width: 32, alignment: .leading)
            Text(value)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func linePicker(_ detail: VodDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "播放线路",
                subtitle: "共 \(detail.lines.count) 条 · 进入播放器后也能随时切换"
            )
            VStack(spacing: 8) {
                ForEach(detail.lines.indices, id: \.self) { index in
                    let line = detail.lines[index]
                    let selected = index == model.selectedLine
                    let media = line.episodes.first?.media
                    let native = media?.isNativePlayable ?? true
                    Button {
                        model.selectedLine = index
                        model.episodeIndex = 0
                    } label: {
                        HStack(alignment: .top, spacing: 11) {
                            Image(systemName: native ? "play.circle.fill" : "arrow.up.right.square.fill")
                                .font(.system(size: 17))
                                .foregroundStyle(native ? GXTheme.success : GXTheme.gold)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(line.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                if let badge = line.badge, !badge.isEmpty {
                                    Text(badge)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(native ? GXTheme.success : GXTheme.gold)
                                }
                                if let note = line.note, !note.isEmpty {
                                    Text(note)
                                        .font(.caption2)
                                        .foregroundStyle(GXTheme.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Text("\(line.episodes.count) 个播放地址")
                                    .font(.caption2)
                                    .foregroundStyle(GXTheme.secondaryText.opacity(0.7))
                            }
                            Spacer(minLength: 4)
                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(GXTheme.gold)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(13)
                        .background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(selected ? GXTheme.gold.opacity(0.65) : GXTheme.stroke, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 18)
    }

    private func episodeGrid(_ detail: VodDetail) -> some View {
        let episodes = model.episodes
        let visible = model.showAllEpisodes ? episodes : Array(episodes.prefix(30))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: "选集", subtitle: "共 \(episodes.count) 集")
                Button {
                    model.episodeOrder = model.episodeOrder == 0 ? 1 : 0
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.caption)
                        .foregroundStyle(GXTheme.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(GXTheme.surface, in: Circle())
                }
                .buttonStyle(.plain)
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 54), spacing: 8)],
                spacing: 8
            ) {
                ForEach(visible) { episode in
                    let actualIndex = model.line?.episodes.firstIndex(of: episode) ?? 0
                    Button {
                        play(index: actualIndex)
                    } label: {
                        Text(episode.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(
                                        actualIndex == model.episodeIndex ? GXTheme.gold.opacity(0.75) : GXTheme.stroke,
                                        lineWidth: 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            if episodes.count > 30 {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        model.showAllEpisodes.toggle()
                    }
                } label: {
                    Text(model.showAllEpisodes ? "收起选集" : "展开全部 \(episodes.count) 集")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(GXTheme.gold)
                }
            }
        }
    }

    private func synopsis(_ content: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "剧情简介")
            Text(content)
                .font(.subheadline)
                .foregroundStyle(GXTheme.secondaryText)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 18)
    }

    private var loadingBlock: some View {
        VStack(spacing: 12) {
            ProgressView().tint(GXTheme.gold)
            Text("正在解析播放线路…")
                .font(.caption)
                .foregroundStyle(GXTheme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }

    private func playCurrent() {
        guard let detail = model.detail, let line = model.line, !line.episodes.isEmpty else { return }
        let history = app.history(for: item)
        let index = history.map { min($0.episodeIndex, line.episodes.count - 1) } ?? model.episodeIndex
        let start = history?.position ?? 0
        router.push(.player(PlayerLaunch(
            item: item,
            detail: detail,
            lineName: line.name,
            episodeIndex: max(0, index),
            startPosition: start
        )))
    }

    private func play(index: Int) {
        guard let detail = model.detail, let line = model.line else { return }
        model.episodeIndex = index
        router.push(.player(PlayerLaunch(
            item: item,
            detail: detail,
            lineName: line.name,
            episodeIndex: index,
            startPosition: 0
        )))
    }

    private func triggerHaptic() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
