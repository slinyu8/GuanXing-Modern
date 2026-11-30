import SwiftUI

/// 现代流媒体风格主题：干净深色、高对比、克制的强调色。
/// 保留所有既有常量名与视图组件名，避免其它文件编译报错。
enum GXTheme {
    // 纯黑灰阶体系，去掉偏蓝的科幻底色
    static let background = Color(red: 0.055, green: 0.055, blue: 0.062)
    static let surface = Color(red: 0.105, green: 0.105, blue: 0.118)
    static let surfaceElevated = Color(red: 0.16, green: 0.16, blue: 0.175)
    static let stroke = Color.white.opacity(0.10)
    static let secondaryText = Color(red: 0.68, green: 0.69, blue: 0.72)

    // 强调色改为明亮的流媒体红，克制使用
    static let accent = Color(red: 0.98, green: 0.32, blue: 0.36)
    static let gold = accent
    static let goldSoft = Color(red: 0.86, green: 0.24, blue: 0.28)
    static let comet = Color(red: 0.36, green: 0.72, blue: 0.98)
    static let success = Color(red: 0.30, green: 0.80, blue: 0.52)
    static let danger = Color(red: 0.98, green: 0.36, blue: 0.38)

    // 简单的深色渐变，取代原科幻渐变
    static let heroGradient = LinearGradient(
        colors: [
            Color(red: 0.16, green: 0.14, blue: 0.15),
            Color(red: 0.09, green: 0.085, blue: 0.09),
            background
        ],
        startPoint: .top,
        endPoint: .bottom
    )
}

/// 保留空实现：现代风格不再绘制星空，避免大面积闪烁元素。
struct StarfieldBackground: View {
    var body: some View {
        EmptyView()
    }
}

struct GXCardModifier: ViewModifier {
    var padding: CGFloat = 16
    var radius: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(GXTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(GXTheme.stroke, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.20), radius: 14, x: 0, y: 6)
    }
}

extension View {
    func gxCard(padding: CGFloat = 16, radius: CGFloat = 18) -> some View {
        modifier(GXCardModifier(padding: padding, radius: radius))
    }

    func gxScreenBackground() -> some View {
        background(GXTheme.background.ignoresSafeArea())
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            // 左侧强调竖条：让分区层级一眼可辨，替代纯文字堆砌
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(GXTheme.accent)
                .frame(width: 3, height: subtitle == nil ? 20 : 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(GXTheme.secondaryText)
                }
            }
            Spacer(minLength: 6)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(GXTheme.accent)
            }
        }
    }
}

struct Pill: View {
    let text: String
    var tint: Color = GXTheme.accent

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tint.opacity(0.16), in: Capsule())
    }
}

struct EmptyViewState: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(GXTheme.accent)
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(GXTheme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(GXPrimaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
    }
}

struct GXPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .padding(.vertical, 13)
            .background(GXTheme.accent, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

struct GXSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(GXTheme.surfaceElevated, in: Capsule())
            .overlay(Capsule().stroke(GXTheme.stroke, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
