import Foundation

public struct PlaybackRequest: Sendable, Hashable {
    public var url: String
    public var headers: [String: String]
    /// 非 nil 表示这条线路没有解析出可播放地址。
    /// 旧实现会把原始网页 URL 直接交给 AVPlayer，结果就是「线路播放失败」，
    /// 现在改为明确带出原因，播放器可以自动切到下一条线路。
    public var failureReason: String?

    public init(url: String, headers: [String: String] = [:], failureReason: String? = nil) {
        self.url = url
        self.headers = headers
        self.failureReason = failureReason
    }
}

public enum PlaybackResolver {
    public static func headers(for source: VodSource, extra: [String: String] = [:]) -> [String: String] {
        var headers = source.headers
        if headers["Referer"] == nil, let origin = URLNormalizer.origin(of: source.api) {
            headers["Referer"] = origin + "/"
        }
        if headers["User-Agent"] == nil {
            headers["User-Agent"] = GuanXingHTTP.userAgent
        }
        for (key, value) in extra { headers[key] = value }
        return headers
    }

    public static func resolve(
        episodeURL raw: String,
        source: VodSource,
        parsers: [ParseEndpoint] = []
    ) async -> PlaybackRequest {
        let headers = headers(for: source)
        let value = firstPlayableAddress(in: normalizeRaw(raw))
        guard !value.isEmpty else {
            return PlaybackRequest(url: raw, headers: headers, failureReason: "这条线路没有有效的播放地址")
        }
        if URLNormalizer.isDirectMedia(value) {
            return PlaybackRequest(url: value, headers: headers)
        }

        if let extracted = await extractFromWebPage(value, headers: headers), !extracted.isEmpty {
            return PlaybackRequest(url: extracted, headers: headers)
        }

        for parser in parsers.prefix(4) {
            guard let parserURL = buildParserURL(base: parser.url, target: value),
                  let text = try? await GuanXingHTTP.getText(parserURL, headers: headers, timeout: 10),
                  let extracted = extractPlayableURL(fromText: text),
                  !extracted.isEmpty else { continue }
            let normalized = normalizeRaw(extracted)
            return PlaybackRequest(
                url: normalized.hasPrefix("http") ? normalized : (URLNormalizer.resolve(normalized, base: parserURL) ?? normalized),
                headers: headers
            )
        }

        // 关键：不再把网页地址原样丢给 AVPlayer（那必然报「播放失败」）。
        return PlaybackRequest(
            url: value,
            headers: headers,
            failureReason: "这条线路没能解析出视频地址（可能是失效链接或网页播放页）"
        )
    }

    /// 采集站偶尔把整组地址塞进一条记录（第1集$http…#第2集$http… 或用逗号分隔）。
    /// 取第一个真正像 URL 的片段，避免把整串丢进播放器。
    private static func firstPlayableAddress(in raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("$") || trimmed.contains(",") else { return trimmed }
        let parts = trimmed.components(separatedBy: CharacterSet(charactersIn: "$,;"))
        for part in parts {
            let candidate = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.lowercased().hasPrefix("http://") || candidate.lowercased().hasPrefix("https://") {
                return candidate
            }
        }
        return trimmed
    }

    private static func normalizeRaw(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\u002F", with: "/")
            .replacingOccurrences(of: "\\u002f", with: "/")
            .replacingOccurrences(of: "\\u0026", with: "&")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: " ", with: "")
    }

    public static func extractPlayableURL(fromText text: String) -> String? {
        let unescaped = text
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\u002F", with: "/")
            .replacingOccurrences(of: "\\u002f", with: "/")
            .replacingOccurrences(of: "\\u0026", with: "&")
            .replacingOccurrences(of: "&amp;", with: "&")

        if let data = unescaped.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data),
           let found = findPlayableURL(in: object) {
            return found
        }

        let patterns = [
            #""(?:url|playUrl|playURL|src|video|m3u8|link|video_url|source)"\s*:\s*"([^"]+)""#,
            #"(?:url|playUrl|video_url|source)\s*=\s*['"]([^'"]+)['"]"#,
            #"https?://[^\s"'<>\\]+?\.m3u8[^\s"'<>\\]*"#,
            #"https?://[^\s"'<>\\]+?\.mp4[^\s"'<>\\]*"#,
            #"https?://[^\s"'<>\\]+?\.flv[^\s"'<>\\]*"#,
            #"const\s+vid\s*=\s*['"]([^'"]+)['"]"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                continue
            }
            let source = unescaped as NSString
            for match in regex.matches(in: unescaped, range: NSRange(location: 0, length: source.length)) {
                let range = match.numberOfRanges > 1 ? match.range(at: 1) : match.range
                guard range.location != NSNotFound else { continue }
                let candidate = source.substring(with: range)
                let lower = candidate.lowercased()
                if [".m3u8", ".mp4", ".flv", ".m4v", ".mov", ".ts"].contains(where: { lower.contains($0) }) {
                    return candidate
                }
            }
        }
        return nil
    }

    private static func findPlayableURL(in object: Any) -> String? {
        if let string = object as? String {
            let lower = string.lowercased()
            return [".m3u8", ".mp4", ".flv", ".m4v", ".mov"].contains(where: { lower.contains($0) })
                ? string : nil
        }
        if let dict = object as? [String: Any] {
            for key in ["url", "playUrl", "playURL", "src", "video", "m3u8", "link", "video_url", "source"] {
                if let value = dict[key] as? String,
                   [".m3u8", ".mp4", ".flv"].contains(where: { value.lowercased().contains($0) }) {
                    return value
                }
            }
            for value in dict.values {
                if let found = findPlayableURL(in: value) { return found }
            }
        }
        if let array = object as? [Any] {
            for value in array {
                if let found = findPlayableURL(in: value) { return found }
            }
        }
        return nil
    }

    private static func extractFromWebPage(_ urlString: String, headers: [String: String]) async -> String? {
        guard let html = try? await GuanXingHTTP.getText(urlString, headers: headers, timeout: 12) else {
            return nil
        }
        guard let found = extractPlayableURL(fromText: html) else { return nil }
        let normalized = normalizeRaw(found)
        if normalized.hasPrefix("http") { return normalized }
        if normalized.hasPrefix("//") { return "https:" + normalized }
        return URLNormalizer.resolve(normalized, base: urlString)
    }

    private static func buildParserURL(base: String, target: String) -> String? {
        let encoded = URLNormalizer.escapeQuery(target)
        if base.contains("{url}") {
            return base.replacingOccurrences(of: "{url}", with: encoded)
        }
        if base.contains("?") {
            return base + encoded
        }
        return base + "?url=" + encoded
    }
}
