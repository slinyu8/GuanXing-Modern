import Foundation
import SwiftUI
import UIKit

// MARK: - 外部播放器
//
// 极影视（极空间 NAS）不提供服务端转码，只输出原始 MKV / H.265 10bit / DTS，
// 而 iOS 自带的 AVPlayer 无法解码这些格式（表现为「只有声音没画面」或播不了）。
// 这类片源最稳妥的方式是把带鉴权的直链交给支持软解的播放器，
// 例如 Infuse / VLC / nPlayer，它们自带 FFmpeg 内核，可以完整播放 4K HDR 原盘。

enum ExternalPlayerApp: String, CaseIterable, Identifiable {
    case infuse
    case vlc
    case nplayer
    case share

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .infuse: return "Infuse"
        case .vlc: return "VLC"
        case .nplayer: return "nPlayer"
        case .share: return "系统分享 / 其他 App"
        }
    }

    var icon: String {
        switch self {
        case .infuse: return "play.rectangle.fill"
        case .vlc: return "cone.fill"
        case .nplayer: return "play.circle.fill"
        case .share: return "square.and.arrow.up"
        }
    }

    var hint: String {
        switch self {
        case .infuse: return "对 4K HDR / MKV / DTS 支持最好"
        case .vlc: return "免费、全格式软解"
        case .nplayer: return "支持局域网直连与多种封装"
        case .share: return "把链接交给手机上任意已安装的播放器"
        }
    }

    /// 生成可尝试的 URL Scheme 列表（不同版本支持的格式不一样，逐个试）。
    func makeURLs(for rawURL: String) -> [URL] {
        guard !rawURL.isEmpty else { return [] }
        var result: [URL] = []
        switch self {
        case .infuse:
            if let encoded = encodedParameter(rawURL),
               let url = URL(string: "infuse://x-callback-url/play?url=\(encoded)") {
                result.append(url)
            }
            if let url = URL(string: "infuse://" + rawURL) { result.append(url) }
        case .vlc:
            if let url = URL(string: "vlc://" + rawURL) { result.append(url) }
            if let encoded = encodedParameter(rawURL),
               let url = URL(string: "vlc-x-callback://x-callback-url/stream?url=\(encoded)") {
                result.append(url)
            }
        case .nplayer:
            if let url = URL(string: "nplayer-" + rawURL) { result.append(url) }
        case .share:
            break
        }
        return result
    }

    private func encodedParameter(_ value: String) -> String? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed)
    }
}

@MainActor
enum ExternalPlayer {
    /// 打开外部播放器。返回 nil 表示成功，否则返回错误说明。
    static func open(_ app: ExternalPlayerApp, urlString: String) -> String? {
        if app == .share {
            presentShare(urlString: urlString)
            return nil
        }
        let candidates = app.makeURLs(for: urlString)
        guard let url = candidates.first(where: { UIApplication.shared.canOpenURL($0) })
                ?? candidates.first else {
            return "播放地址无效，无法交给外部播放器"
        }
        UIApplication.shared.open(url, options: [:]) { success in
            if !success {
                Task { @MainActor in presentShare(urlString: urlString) }
            }
        }
        return nil
    }

    /// 兜底：系统分享面板，用户可以把链接拷走或交给任意已安装的 App。
    static func presentShare(urlString: String) {
        guard let host = topViewController() else { return }
        var items: [Any] = [urlString]
        if let url = URL(string: urlString) { items = [url] }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = host.view
        controller.popoverPresentationController?.sourceRect = CGRect(
            x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1
        )
        host.present(controller, animated: true)
    }

    static func copyToPasteboard(_ urlString: String) {
        UIPasteboard.general.string = urlString
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var controller = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}
