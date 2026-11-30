import SwiftUI
import GuanXingCore

/// 把当前播放直链交给支持软解的外部播放器。
/// 极影视只输出原始 MKV / H.265 / DTS，iOS 原生播放器解不了，
/// 这类片源需要由 Infuse / VLC / nPlayer 这类自带 FFmpeg 内核的 App 播放。
struct ExternalPlayerSheet: View {
    let model: PlayerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    explanationCard
                    ForEach(ExternalPlayerApp.allCases) { app in
                        appRow(app)
                    }
                    copyRow
                }
                .padding(18)
            }
            .scrollIndicators(.hidden)
            .gxScreenBackground()
            .navigationTitle("其他播放器打开")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(GXTheme.gold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(GXTheme.background)
    }

    private var explanationCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(GXTheme.comet)
                Text("为什么需要换播放器")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }
            Text("极空间极影视不提供服务端转码，只输出原始文件。你的片库里大量是 4K MKV + H.265 10bit HDR + DTS，iOS 自带的播放器无法解码，会出现「只有声音没画面」或根本播不了。下面这些播放器自带解码内核，可以直接播放原盘。")
                .font(.caption)
                .foregroundStyle(GXTheme.secondaryText)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            if let badge = model.currentMediaInfo?.badge, !badge.isEmpty {
                Text("当前文件：\(badge)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(GXTheme.gold)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .gxCard(padding: 15, radius: 15)
    }

    private func appRow(_ app: ExternalPlayerApp) -> some View {
        Button {
            model.openExternal(app)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: app.icon)
                    .font(.system(size: 18))
                    .foregroundStyle(GXTheme.gold)
                    .frame(width: 38, height: 38)
                    .background(GXTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(app.hint)
                        .font(.caption2)
                        .foregroundStyle(GXTheme.secondaryText)
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(GXTheme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .gxCard(padding: 12, radius: 14)
        }
        .buttonStyle(.plain)
    }

    private var copyRow: some View {
        Button {
            model.copyCurrentURL()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc.on.doc")
                    .foregroundStyle(GXTheme.comet)
                VStack(alignment: .leading, spacing: 3) {
                    Text("复制直链")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("粘贴到任意播放器的「打开网络串流」里；链接已带鉴权，无需再登录")
                        .font(.caption2)
                        .foregroundStyle(GXTheme.secondaryText)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .gxCard(padding: 13, radius: 14)
        }
        .buttonStyle(.plain)
    }
}
