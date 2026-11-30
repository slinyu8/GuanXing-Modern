import SwiftUI
import GuanXingCore

/// 播放过程中随时切换线路：列出所有线路、真实编码格式、可播状态。
/// 采集站线路失败后会自动换线路，这里也可以手动指定任意一条。
struct LinePickerSheet: View {
    let model: PlayerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    summaryCard
                    ForEach(model.detail.lines.indices, id: \.self) { index in
                        lineRow(index)
                    }
                    externalHint
                }
                .padding(18)
            }
            .scrollIndicators(.hidden)
            .gxScreenBackground()
            .navigationTitle("切换线路")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(GXTheme.gold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(GXTheme.background)
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch")
                    .foregroundStyle(GXTheme.gold)
                Text("共 \(model.totalLineCount) 条线路")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                if let badge = model.currentMediaInfo?.badge {
                    Text(badge)
                        .font(.caption2)
                        .foregroundStyle(GXTheme.secondaryText)
                }
            }
            Text("播放中可以直接切换，进度会从当前这一集重新开始。线路失败时 App 也会自动尝试下一条。")
                .font(.caption)
                .foregroundStyle(GXTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .gxCard(padding: 14, radius: 14)
    }

    private func lineRow(_ index: Int) -> some View {
        let line = model.detail.lines[index]
        let isCurrent = index == model.currentLineIndex
        let failed = model.lineHasFailed(index)
        let native = model.lineCanPlayNatively(index)
        return Button {
            model.select(line: index)
            dismiss()
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(statusColor(failed: failed, native: native, current: isCurrent).opacity(0.16))
                        .frame(width: 32, height: 32)
                    Image(systemName: failed ? "exclamationmark" : (native ? "play.fill" : "arrow.up.right.square"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(statusColor(failed: failed, native: native, current: isCurrent))
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(line.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if isCurrent {
                            Text("播放中")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.black.opacity(0.8))
                                .padding(.horizontal, 7)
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
                        .foregroundStyle(GXTheme.secondaryText.opacity(0.75))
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
                    .stroke(isCurrent ? GXTheme.gold.opacity(0.6) : GXTheme.stroke, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func statusColor(failed: Bool, native: Bool, current: Bool) -> Color {
        if failed { return GXTheme.danger }
        if current { return GXTheme.gold }
        return native ? GXTheme.success : GXTheme.comet
    }

    private var externalHint: some View {
        Button {
            model.showExternalPicker = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.and.arrow.up")
                    .foregroundStyle(GXTheme.comet)
                VStack(alignment: .leading, spacing: 3) {
                    Text("用其他播放器打开当前地址")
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
