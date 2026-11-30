import SwiftUI
import GuanXingCore

/// 选集 + 线路：线路点一下立即切换，并显示每条线路的真实编码格式与可播状态。
struct EpisodePickerSheet: View {
    let model: PlayerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    lineSection
                    episodeSection
                    externalSection
                }
                .padding(18)
            }
            .scrollIndicators(.hidden)
            .gxScreenBackground()
            .navigationTitle("选集 · 线路")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(GXTheme.gold)
                }
            }
        }
        .presentationBackground(GXTheme.background)
    }

    private var lineSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("播放线路")
                .font(.headline)
                .foregroundStyle(.white)
            Text("点一下立即切换，不用退出播放器")
                .font(.caption)
                .foregroundStyle(GXTheme.secondaryText)
            VStack(spacing: 8) {
                ForEach(model.detail.lines.indices, id: \.self) { index in
                    let line = model.detail.lines[index]
                    let current = index == model.currentLineIndex
                    let native = model.lineCanPlayNatively(index)
                    let failed = model.lineHasFailed(index)
                    Button {
                        model.select(line: index)
                        dismiss()
                    } label: {
                        HStack(alignment: .top, spacing: 11) {
                            Image(systemName: failed
                                  ? "exclamationmark.circle.fill"
                                  : (native ? "play.circle.fill" : "arrow.up.right.square.fill"))
                                .font(.system(size: 17))
                                .foregroundStyle(failed ? GXTheme.danger : (native ? GXTheme.success : GXTheme.gold))
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(line.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    if current {
                                        Text("当前")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(Color.black.opacity(0.8))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(GXTheme.gold, in: Capsule())
                                    }
                                }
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
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(GXTheme.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(13)
                        .background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(current ? GXTheme.gold.opacity(0.6) : GXTheme.stroke, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("选集")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                Text(model.line.name)
                    .font(.caption2)
                    .foregroundStyle(GXTheme.secondaryText)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: 8)], spacing: 8) {
                ForEach(model.line.episodes.indices, id: \.self) { index in
                    let episode = model.line.episodes[index]
                    let current = index == model.currentEpisodeIndex
                    Button {
                        model.select(episode: index)
                        dismiss()
                    } label: {
                        Text(episode.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(current ? Color.black.opacity(0.84) : Color.white.opacity(0.86))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(
                                current ? GXTheme.gold : GXTheme.surface,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var externalSection: some View {
        Button {
            model.showExternalPicker = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 16))
                    .foregroundStyle(GXTheme.comet)
                VStack(alignment: .leading, spacing: 3) {
                    Text("用其他播放器打开")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("4K MKV / H.265 / DTS 建议交给 Infuse、VLC 或 nPlayer")
                        .font(.caption2)
                        .foregroundStyle(GXTheme.secondaryText)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .gxCard(padding: 14, radius: 14)
        }
        .buttonStyle(.plain)
    }
}
