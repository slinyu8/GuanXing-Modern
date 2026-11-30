import Foundation

// MARK: - 媒体格式识别
//
// iOS 自带的 AVPlayer 只认得 mp4/m4v/mov 容器 + H.264/部分 HEVC + AAC/AC3 音轨，
// 遇到 MKV、H.265 10bit HDR、DTS/TrueHD 会出现「只有声音没画面」或直接失败。
//
// 极影视（极空间 NAS 的 Emby 兼容层）的 MediaSources.MediaStreams 是空数组，
// 编码信息只写在 Name / Path 文件名里，例如：
//   2026.2160p.60fps.WEB-DL.H265.10bit.DTS.5.1.mkv
//   he.Shadow's.Edge.2025.1080p.WEB-DL.H264.AAC.2Audio-OurTV.mp4
// 所以这里同时支持「标准 Emby MediaStreams」与「文件名推断」两条路径。

public struct MediaFormatInfo: Codable, Hashable, Sendable {
    public var container: String
    public var videoCodec: String
    public var audioCodec: String
    public var quality: String
    public var isTenBit: Bool
    public var isHDR: Bool
    /// iOS 原生 AVPlayer 是否能直接解码（true = 可在 App 内播放）
    public var isNativePlayable: Bool
    /// 短标签，展示在线路按钮 / 海报角标上
    public var badge: String
    /// 给用户的解释与建议
    public var advice: String

    public init(
        container: String = "",
        videoCodec: String = "",
        audioCodec: String = "",
        quality: String = "",
        isTenBit: Bool = false,
        isHDR: Bool = false,
        isNativePlayable: Bool = false,
        badge: String = "",
        advice: String = ""
    ) {
        self.container = container
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec
        self.quality = quality
        self.isTenBit = isTenBit
        self.isHDR = isHDR
        self.isNativePlayable = isNativePlayable
        self.badge = badge
        self.advice = advice
    }
}

public enum MediaFormatDetector {
    /// 从一个 Emby MediaSource 字典里解析格式。
    /// - 标准 Emby/Jellyfin：MediaStreams 里带 Codec / BitDepth / Profile；
    /// - 极影视：MediaStreams 为空，改用 Name + Path 的文件名推断。
    public static func detect(_ source: [String: Any]) -> MediaFormatInfo {
        var container = (source["Container"] as? String ?? "").lowercased()
        let path = (source["Path"] as? String ?? "").lowercased()
        let name = (source["Name"] as? String ?? "").lowercased()
        let text = name + " " + path

        if container.isEmpty {
            for ext in ["mkv", "mp4", "m4v", "mov", "ts", "avi", "iso", "flv", "webm"] {
                if path.hasSuffix(".\(ext)") || text.contains(".\(ext)") {
                    container = ext
                    break
                }
            }
        }

        var video = ""
        var audio = ""
        var tenBit = false
        var hdr = false

        // 优先用标准 MediaStreams
        if let streams = source["MediaStreams"] as? [[String: Any]], !streams.isEmpty {
            for stream in streams {
                let type = (stream["Type"] as? String ?? "").lowercased()
                let codec = (stream["Codec"] as? String ?? "").lowercased()
                if type == "video" && video.isEmpty {
                    video = normalizeVideo(codec)
                    tenBit = (stream["BitDepth"] as? Int ?? 0) >= 10
                    let profile = (stream["VideoRange"] as? String ?? "").lowercased()
                    hdr = profile.contains("hdr") || (stream["Profile"] as? String ?? "").lowercased().contains("10")
                } else if type == "audio" && audio.isEmpty {
                    audio = normalizeAudio(codec)
                }
            }
        }

        // 文件名兜底（极影视必走这里）
        if video.isEmpty { video = normalizeVideo(detectVideo(from: text)) }
        if audio.isEmpty { audio = normalizeAudio(detectAudio(from: text)) }
        tenBit = tenBit || text.contains("10bit") || text.contains("10-bit") || text.contains("10 bit")
        hdr = hdr || text.contains("hdr") || text.contains("dolbyvision") || text.contains("dovi") || text.contains("hlg")

        let quality = detectQuality(from: text)
        let playable = isPlayable(container: container, video: video, audio: audio, tenBit: tenBit, hdr: hdr)

        var parts: [String] = []
        if !container.isEmpty { parts.append(container.uppercased()) }
        if !video.isEmpty { parts.append(video) }
        if tenBit { parts.append("10bit") } else if hdr { parts.append("HDR") }
        if !audio.isEmpty { parts.append(audio) }
        if parts.isEmpty { parts.append("原画") }
        let badge = parts.joined(separator: " · ")

        let advice: String
        if playable {
            advice = "这个格式 iOS 原生播放器可以直接播放。"
        } else {
            var reasons: [String] = []
            if !container.isEmpty, !Self.nativeContainers.contains(container) {
                reasons.append("\(container.uppercased()) 容器")
            }
            if video == "H.265" || hdr || tenBit { reasons.append("H.265/HDR 视频") }
            if !audio.isEmpty, !Self.nativeAudios.contains(audio) { reasons.append("\(audio) 音轨") }
            let reasonText = reasons.isEmpty ? "该编码" : reasons.joined(separator: "、")
            advice = "极影视不提供服务端转码，iOS 原生播放器无法解码\(reasonText)。请用「其他播放器打开」交给 Infuse / VLC / nPlayer 播放。"
        }

        return MediaFormatInfo(
            container: container,
            videoCodec: video,
            audioCodec: audio,
            quality: quality,
            isTenBit: tenBit,
            isHDR: hdr,
            isNativePlayable: playable,
            badge: badge,
            advice: advice
        )
    }

    private static let nativeContainers: Set<String> = ["mp4", "m4v", "mov", "m4a"]
    private static let nativeAudios: Set<String> = ["AAC", "MP3", "AC3", "EAC3", "ALAC"]

    private static func isPlayable(
        container: String,
        video: String,
        audio: String,
        tenBit: Bool,
        hdr: Bool
    ) -> Bool {
        // 容器不对，AVFoundation 连 demux 都做不到
        if !container.isEmpty, !nativeContainers.contains(container) { return false }
        // 10bit / HDR 在 AVPlayer 上不可靠，且往往伴随 DTS
        if tenBit || hdr { return false }
        // HEVC 只在 mp4 且 8bit 时勉强可用；保险起见仍标记为需要外部播放器
        if video == "H.265" || video == "AV1" || video == "VP9" { return false }
        if !audio.isEmpty, !nativeAudios.contains(audio) { return false }
        // 信息不全时保持谨慎，避免再次出现「有声音没画面」
        if container.isEmpty && video.isEmpty { return false }
        return true
    }

    private static func detectVideo(from text: String) -> String {
        if text.contains("h265") || text.contains("h.265") || text.contains("x265") || text.contains("hevc") {
            return "h265"
        }
        if text.contains("h264") || text.contains("h.264") || text.contains("x264") || text.contains("avc") {
            return "h264"
        }
        if text.contains("av1") || text.contains("av01") { return "av1" }
        if text.contains("vp9") { return "vp9" }
        return ""
    }

    private static func detectAudio(from text: String) -> String {
        if text.contains("truehd") || text.contains("atmos") { return "truehd" }
        if text.contains("dts") { return "dts" }
        if text.contains("flac") { return "flac" }
        if text.contains("eac3") || text.contains("ddp") || text.contains("dd+") { return "eac3" }
        if text.contains("ac3") || text.contains("dd5") { return "ac3" }
        if text.contains("aac") { return "aac" }
        if text.contains("mp3") { return "mp3" }
        return ""
    }

    private static func detectQuality(from text: String) -> String {
        if text.contains("2160p") || text.contains("4k") || text.contains("uhd") { return "4K" }
        if text.contains("1080p") || text.contains("1080i") { return "1080P" }
        if text.contains("720p") { return "720P" }
        if text.contains("480p") { return "480P" }
        return ""
    }

    private static func normalizeVideo(_ raw: String) -> String {
        switch raw.lowercased() {
        case "h265", "hevc", "h.265", "x265": return "H.265"
        case "h264", "avc", "h.264", "x264": return "H.264"
        case "av1", "av01": return "AV1"
        case "vp9": return "VP9"
        default: return raw.isEmpty ? "" : raw.uppercased()
        }
    }

    private static func normalizeAudio(_ raw: String) -> String {
        switch raw.lowercased() {
        case "aac": return "AAC"
        case "mp3": return "MP3"
        case "ac3", "ac-3": return "AC3"
        case "eac3", "e-ac-3", "ddp": return "EAC3"
        case "dts", "dca", "dtshd": return "DTS"
        case "truehd", "atmos": return "TrueHD"
        case "flac": return "FLAC"
        case "alac": return "ALAC"
        default: return raw.isEmpty ? "" : raw.uppercased()
        }
    }
}
