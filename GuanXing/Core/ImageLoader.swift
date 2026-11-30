import SwiftUI
import UIKit
import GuanXingCore

// MARK: - 布局常量
//
// 之前首页 / 搜索 / 片库用的是 .adaptive 列 + Color.clear.aspectRatio + overlay，
// 在某些 iOS 版本上父视图给不出确定尺寸，海报区域会塌成 0x0 —— 表现就是
// 「所有封面都不显示，只剩文字和占位色块」。
// 这里统一改成由屏幕宽度算出来的固定列宽，任何层级都能拿到确定的 frame。

enum GXLayout {
    static let horizontalPadding: CGFloat = 18
    static let gridSpacing: CGFloat = 10

    static var screenWidth: CGFloat { UIScreen.main.bounds.width }
    static var contentWidth: CGFloat { max(280, screenWidth - horizontalPadding * 2) }

    static var posterColumns: Int {
        let count = Int(floor((contentWidth + gridSpacing) / (104 + gridSpacing)))
        return max(2, min(6, count))
    }

    static var posterWidth: CGFloat {
        let columns = CGFloat(posterColumns)
        return (contentWidth - gridSpacing * (columns - 1)) / columns
    }

    static var posterColumnsSpec: [GridItem] {
        Array(
            repeating: GridItem(.fixed(posterWidth), spacing: gridSpacing),
            count: posterColumns
        )
    }
}

// MARK: - URL 容错

enum ImageURLSupport {
    /// 采集站返回的封面地址五花八门：转义斜杠、HTML 实体、协议相对、缺 scheme、
    /// 中文/空格、http 图床在部分网络下失败。这里给出一组按顺序尝试的候选。
    static func candidates(from raw: String) -> [String] {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        text = text
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\u002F", with: "/")
            .replacingOccurrences(of: "\\u002f", with: "/")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: " ", with: "%20")

        if text.hasPrefix("//") {
            text = "https:" + text
        } else if !text.hasPrefix("http://") && !text.hasPrefix("https://") {
            // 少数源直接给 "img.xxx.com/a.jpg"
            text = "https://" + text
        }

        var output: [String] = []
        func append(_ value: String) {
            guard !value.isEmpty, !output.contains(value) else { return }
            // URL(string:) 对未转义的中文/特殊字符会返回 nil，这里补一次百分号编码
            if URL(string: value) != nil {
                output.append(value)
            } else if let encoded = value.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) {
                output.append(encoded)
            }
        }
        append(text)
        // http 图床失败时再试一次 https，反之亦然
        if text.hasPrefix("http://") {
            append("https://" + String(text.dropFirst(7)))
        } else if text.hasPrefix("https://") {
            append("http://" + String(text.dropFirst(8)))
        }
        return output
    }

    static func refererCandidates(_ explicit: String?, imageURL: String) -> [String?] {
        var values: [String?] = [explicit, nil]
        if let components = URLComponents(string: imageURL),
           let scheme = components.scheme, let host = components.host {
            var origin = "\(scheme)://\(host)"
            if let port = components.port { origin += ":\(port)" }
            values.append(origin + "/")
        }
        var seen: [String?] = []
        for value in values where !seen.contains(value) { seen.append(value) }
        return seen
    }
}

// MARK: - 图片管线

actor ImagePipeline {
    static let shared = ImagePipeline()

    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 180 * 1024 * 1024
        )
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 25
        session = URLSession(configuration: configuration)
        memory.countLimit = 240
    }

    func image(for raw: String, referer: String? = nil) async -> UIImage? {
        let candidates = ImageURLSupport.candidates(from: raw)
        guard !candidates.isEmpty else { return nil }
        for candidate in candidates {
            if let cached = memory.object(forKey: candidate as NSString) { return cached }
        }

        let key = candidates[0]
        if let running = inFlight[key] { return await running.value }

        let task = Task<UIImage?, Never> {
            for candidate in candidates {
                for ref in ImageURLSupport.refererCandidates(referer, imageURL: candidate) {
                    guard let url = URL(string: candidate) else { continue }
                    var request = URLRequest(url: url)
                    request.timeoutInterval = 12
                    request.setValue(GuanXingHTTPUserAgent.value, forHTTPHeaderField: "User-Agent")
                    request.setValue("image/avif,image/webp,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
                    if let ref { request.setValue(ref, forHTTPHeaderField: "Referer") }
                    do {
                        let (data, response) = try await session.data(for: request)
                        if let http = response as? HTTPURLResponse,
                           !(200..<300).contains(http.statusCode) { continue }
                        guard !data.isEmpty, let decoded = UIImage(data: data) else { continue }
                        memory.setObject(decoded, forKey: candidate as NSString)
                        return decoded
                    } catch {
                        continue
                    }
                }
            }
            return nil
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    /// 设置页的「封面自检」：逐个请求真实图床并回报状态，方便定位网络 / ATS / 防盗链问题。
    func probe(_ raw: String) async -> String {
        guard let candidate = ImageURLSupport.candidates(from: raw).first,
              let url = URL(string: candidate) else { return "✗ URL 无法解析" }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(GuanXingHTTPUserAgent.value, forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "未知"
            let decoded = UIImage(data: data) != nil
            return "\(decoded ? "✓" : "✗") HTTP \(code) · \(data.count / 1024) KB · \(type)"
        } catch {
            return "✗ \(error.localizedDescription)"
        }
    }

    func clearCache() {
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }
}

enum GuanXingHTTPUserAgent {
    static let value = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
}

// MARK: - 远程图片视图

struct RemoteImage: View {
    let url: String?
    var referer: String? = nil
    var contentMode: ContentMode = .fill
    /// 加载失败时展示片名，避免出现一块没有信息的黑方块。
    var title: String? = nil

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        // GeometryReader 保证图片拿到的是「确定的宽高」，而不是一个可能塌成 0 的
        // 布局提案。所有调用方都已经给了明确 frame，因此不会再出现 0 宽问题。
        GeometryReader { geo in
            ZStack {
                placeholder
                    .frame(width: geo.size.width, height: geo.size.height)

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .clipped()
        .task(id: "\(url ?? "")|\(referer ?? "")") {
            await load()
        }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [GXTheme.surfaceElevated, GXTheme.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 8) {
                Image(systemName: failed ? "film" : "photo")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(GXTheme.secondaryText.opacity(0.55))
                if failed, let title, !title.isEmpty {
                    Text(title)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(GXTheme.secondaryText.opacity(0.8))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                } else if !failed {
                    ProgressView()
                        .tint(GXTheme.secondaryText)
                        .scaleEffect(0.8)
                }
            }
        }
    }

    @MainActor
    private func load() async {
        image = nil
        failed = false
        guard let url, !url.isEmpty else {
            failed = true
            return
        }
        let loaded = await ImagePipeline.shared.image(for: url, referer: referer)
        // 不再用 .transition(.opacity)：系统开启「减弱动态效果」或列表快速滚动时，
        // 插入动画偶尔会卡在 opacity 0，看起来就像图片永远没加载出来。
        image = loaded
        failed = loaded == nil
    }
}

// MARK: - 海报卡片

struct PosterCard: View {
    let item: VodItem
    var width: CGFloat?
    var showSource = true

    private let ratio: CGFloat = 0.7

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            poster
                .overlay(alignment: .topLeading) {
                    if let score = item.score, !score.isEmpty, score != "0.0", score != "0" {
                        Text(score)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.black.opacity(0.78))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(GXTheme.gold, in: Capsule())
                            .padding(7)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let remarks = item.remarks, !remarks.isEmpty {
                        Text(remarks)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.62), in: Capsule())
                            .padding(7)
                    }
                }
            Text(item.name)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.94))
                .lineLimit(2)
                .lineSpacing(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showSource {
                Text(item.sourceName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(GXTheme.secondaryText.opacity(0.8))
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }

    private var poster: some View {
        // 明确宽高：不再依赖 Color.clear + aspectRatio 的隐式布局。
        let resolved = width ?? GXLayout.posterWidth
        let height = resolved / ratio
        return RemoteImage(url: item.pic, title: item.name)
            .frame(width: resolved, height: height)
            .overlay(alignment: .bottom) {
                // 底部压暗一层，角标文字在浅色海报上也看得清
                LinearGradient(
                    colors: [.clear, .black.opacity(0.58)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .frame(maxWidth: .infinity, height: height * 0.42)
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.07), lineWidth: 1)
            )
    }
}

struct SourceHealthBadge: View {
    let health: SourceHealth?

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.caption2.weight(.medium))
                .foregroundStyle(color)
        }
    }

    private var color: Color {
        switch health?.state {
        case .healthy: return GXTheme.success
        case .slow: return GXTheme.gold
        case .failed: return GXTheme.danger
        case .checking: return GXTheme.comet
        case .unknown, .none: return GXTheme.secondaryText
        }
    }

    private var text: String {
        switch health?.state {
        case .healthy:
            if let latency = health?.latency { return String(format: "%.1fs", latency) }
            return "可用"
        case .slow:
            if let latency = health?.latency { return String(format: "%.1fs 较慢", latency) }
            return "较慢"
        case .failed: return "连接失败"
        case .checking: return "检测中"
        case .unknown, .none: return "未检测"
        }
    }
}
