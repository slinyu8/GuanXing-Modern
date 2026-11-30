import Foundation

// MARK: - Emby / Jellyfin（极空间 NAS 媒体库）接入
//
// 设计目标：让「本地 NAS 媒体库」表现得像一个普通点播源，
// 首页 / 搜索 / 详情 / 播放器 / 收藏 / 历史全部复用现有链路，
// 不需要改动任何界面层的播放逻辑。
//
// 兼容：Emby Server（极空间内置 / Docker 安装，默认 8096）、Jellyfin（8096），
// 也兼容带路径前缀的反向代理地址，例如 https://nas.example.com/emby 。
//
// 认证支持两种方式：
//   1. API Key（Emby 控制台 → 高级 → API 密钥），最省事，推荐；
//   2. 用户名 + 密码（/Users/AuthenticateByName），拿到 AccessToken 后缓存在内存里。

public struct EmbyBinding: Codable, Hashable, Sendable {
    /// 服务器根地址，例如 http://192.168.31.83:8096
    public var baseURL: String
    /// Emby 控制台生成的 API 密钥；留空则用下面账号密码登录
    public var apiKey: String
    public var username: String
    public var password: String
    /// 用户 Id。空则自动查询（用 API Key 时从 /Users/Query 拿）
    public var userID: String
    /// 稳定的设备 Id，Emby 用它区分播放会话
    public var deviceID: String
    /// 只展示这些媒体库；为空表示全部
    public var libraryIDs: [String]
    /// 优先走 HLS 兼容转码（对 MKV / HEVC / 老片源更稳，但吃 NAS 性能）
    public var preferTranscode: Bool

    public init(
        baseURL: String,
        apiKey: String = "",
        username: String = "",
        password: String = "",
        userID: String = "",
        deviceID: String = UUID().uuidString,
        libraryIDs: [String] = [],
        preferTranscode: Bool = false
    ) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.username = username
        self.password = password
        self.userID = userID
        self.deviceID = deviceID
        self.libraryIDs = libraryIDs
        self.preferTranscode = preferTranscode
    }
}

/// 统一整理用户输入的服务器地址：补 scheme、去掉尾部斜杠、保留反代路径。
public enum EmbyBindingNormalizer {
    public static func baseURL(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.hasPrefix("http://") && !value.hasPrefix("https://") {
            value = "http://" + value
        }
        while value.hasSuffix("/") && value.count > 8 { value.removeLast() }
        return value
    }

    /// 只用做界面提示，不做严格校验。
    public static func looksValid(_ raw: String) -> Bool {
        let value = baseURL(raw)
        guard let components = URLComponents(string: value),
              let host = components.host, !host.isEmpty else { return false }
        return components.scheme == "http" || components.scheme == "https"
    }
}

public struct EmbyLibrary: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var type: String
    public var itemCount: Int

    public init(id: String, name: String, type: String = "", itemCount: Int = 0) {
        self.id = id
        self.name = name
        self.type = type
        self.itemCount = itemCount
    }
}

/// 一次登录的结果：token 既用于 JSON 接口，也拼进图片 / 视频 URL，
/// 这样 AVPlayer 直接 GET 就能播放，不依赖自定义请求头。
private struct EmbyCredential: Sendable {
    let token: String
    let userID: String
}

/// 进程内缓存：账号密码换来的 token 与自动查出来的 userID 都不落盘。
private actor EmbySessionCache {
    static let shared = EmbySessionCache()
    private var tokens: [String: String] = [:]
    private var userIDs: [String: String] = [:]
    private var transcoding: [String: Bool] = [:]

    func token(for key: String) -> String? { tokens[key] }
    func setToken(_ value: String, for key: String) { tokens[key] = value }
    func userID(for key: String) -> String? { userIDs[key] }
    func setUserID(_ value: String, for key: String) { userIDs[key] = value }
    func transcoding(for key: String) -> Bool? { transcoding[key] }
    func setTranscoding(_ value: Bool, for key: String) { transcoding[key] = value }
    func clear(prefix: String) {
        tokens = tokens.filter { !$0.key.hasPrefix(prefix) }
        userIDs = userIDs.filter { !$0.key.hasPrefix(prefix) }
        transcoding = transcoding.filter { !$0.key.hasPrefix(prefix) }
    }
}

public struct EmbyClient: Sendable {
    public let binding: EmbyBinding
    public let sourceName: String
    public let sourceID: String
    private let timeout: TimeInterval

    public init(source: VodSource, timeout: TimeInterval = 12) throws {
        guard let binding = source.emby else {
            throw GuanXingError.decode("该源不是 Emby 媒体库源")
        }
        self.binding = binding
        self.sourceName = source.name
        self.sourceID = source.id
        self.timeout = timeout
    }

    /// 供「添加服务器」页面在保存前先测试连接。
    public init(binding: EmbyBinding, timeout: TimeInterval = 12) {
        self.binding = binding
        self.sourceName = "Emby"
        self.sourceID = "emby_preview"
        self.timeout = timeout
    }

    // MARK: - 公开能力

    /// 连接测试：返回一段可直接展示给用户的结果文案。
    public func testConnection() async throws -> String {
        let credential = try await resolveCredential()
        var serverName = "Emby / Jellyfin"
        if let raw = try? await getJSON(path: "/System/Info", query: [], credential: credential),
           let info = raw as? [String: Any],
           let name = info["ServerName"] as? String, !name.isEmpty {
            serverName = name
        }
        let libraries = try await libraries()
        return "已连接 \(serverName)\n用户 \(credential.userID.prefix(8))…\n发现 \(libraries.count) 个媒体库"
    }

    public func libraries() async throws -> [EmbyLibrary] {
        let credential = try await resolveCredential()
        let data = try await getJSON(
            path: "/Users/\(credential.userID)/Views",
            query: [],
            credential: credential
        )
        let items = EmbyValue.array(data, "Items") ?? EmbyValue.array(data, "") ?? []
        return items.compactMap { raw -> EmbyLibrary? in
            guard let dict = raw as? [String: Any],
                  let id = EmbyValue.string(dict["Id"]),
                  let name = EmbyValue.string(dict["Name"]) else { return nil }
            return EmbyLibrary(
                id: id,
                name: name,
                type: EmbyValue.string(dict["CollectionType"]) ?? "",
                itemCount: EmbyValue.int(dict["ChildCount"]) ?? 0
            )
        }
    }

    /// 把媒体库映射成 App 里的「分类」，点分类就是浏览这个库。
    public func categories() async throws -> [VodCategory] {
        let all = try await libraries()
        let visible = binding.libraryIDs.isEmpty ? all : all.filter { binding.libraryIDs.contains($0.id) }
        return visible.map { VodCategory(id: $0.id, name: $0.name) }
    }

    /// 最近添加（首页 / 下拉刷新）。
    public func latest(page: Int = 1) async throws -> VodPage {
        try await itemsPage(
            query: [
                ("SortBy", "DateCreated,SortName"),
                ("SortOrder", "Descending"),
                ("IncludeItemTypes", "Movie,Series"),
                ("Recursive", "true"),
                ("Limit", "40"),
                ("StartIndex", String(max(0, (page - 1) * 40)))
            ],
            page: page
        )
    }

    /// 浏览某个媒体库；typeID 就是 Emby 的 ParentId。
    public func list(typeID: String?, page: Int = 1) async throws -> VodPage {
        var query: [(String, String)] = [
            ("SortBy", "DateCreated,SortName"),
            ("SortOrder", "Descending"),
            ("IncludeItemTypes", "Movie,Series"),
            ("Recursive", "true"),
            ("Limit", "40"),
            ("StartIndex", String(max(0, (page - 1) * 40)))
        ]
        if let typeID, !typeID.isEmpty {
            // 不让用户选中的库之外的分类串进来
            query.append(("ParentId", typeID))
        } else if !binding.libraryIDs.isEmpty {
            // 多库时先取第一个，避免把没勾选的库也拉出来
            query.append(("ParentId", binding.libraryIDs[0]))
        }
        return try await itemsPage(query: query, page: page)
    }

    public func search(keyword: String, page: Int = 1) async throws -> [VodItem] {
        let result = try await itemsPage(
            query: [
                ("SearchTerm", keyword),
                ("IncludeItemTypes", "Movie,Series"),
                ("Recursive", "true"),
                ("Limit", "60"),
                ("StartIndex", String(max(0, (page - 1) * 60)))
            ],
            page: page
        )
        return result.items
    }

    /// 构造详情：电影 = 单集；剧集 = 按季/集展开成播放列表。
    public func detail(vodID: String) async throws -> VodDetail {
        let credential = try await resolveCredential()
        let raw = try await getJSON(
            path: "/Users/\(credential.userID)/Items/\(vodID)",
            query: [("Fields", "Overview,Genres,MediaSources,People,ProductionYear,CommunityRating")],
            credential: credential
        )
        guard let dict = raw as? [String: Any] else {
            throw GuanXingError.decode("Emby 未返回影片详情")
        }
        let item = makeItem(dict, credential: credential)
        let type = EmbyValue.string(dict["Type"]) ?? "Movie"
        let content = EmbyValue.string(dict["Overview"])
        let director = EmbyValue.firstPerson(dict, role: "Director")
        let actor = EmbyValue.peopleNames(dict, role: "Actor", limit: 6)

        var lines: [PlayLine] = []
        if type == "Series" {
            let episodes = try? await fetchEpisodes(seriesID: vodID, credential: credential)
            if let episodes, !episodes.isEmpty {
                let info = episodes.first?.media
                lines.append(PlayLine(
                    name: "剧集",
                    episodes: episodes,
                    badge: info?.badge,
                    note: info?.isNativePlayable == true
                        ? "App 内可直接播放"
                        : "部分剧集可能需要在其他播放器中打开"
                ))
            }
        }
        // 每个 MediaSource 是一条独立线路（同一部片的 4K / 1080P / 不同压制版本）。
        // 极影视不会返回转码地址，只给原始文件，所以线路里附上真实编码信息，
        // 让界面能明确告诉用户「这个格式 App 内播不了，请用 Infuse / VLC 打开」。
        let sources = (EmbyValue.array(dict, "MediaSources") ?? []).compactMap { $0 as? [String: Any] }
        lines.append(contentsOf: await playbackLines(for: vodID, sources: sources, credential: credential))
        guard !lines.isEmpty else {
            throw GuanXingError.empty("Emby 没有返回可播放的媒体文件")
        }
        return VodDetail(item: item, content: content, director: director, actor: actor, lines: lines)
    }

    // MARK: - 内部实现

    private func itemsPage(query: [(String, String)], page: Int) async throws -> VodPage {
        let credential = try await resolveCredential()
        var built = query
        built.append(contentsOf: imageFields())
        if !binding.libraryIDs.isEmpty,
           !query.contains(where: { $0.0 == "ParentId" }),
           !query.contains(where: { $0.0 == "SearchTerm" }),
           binding.libraryIDs.count == 1 {
            built.append(("ParentId", binding.libraryIDs[0]))
        }
        let raw = try await getJSON(
            path: "/Users/\(credential.userID)/Items",
            query: built,
            credential: credential
        )
        guard let dict = raw as? [String: Any] else {
            throw GuanXingError.decode("Emby 返回的片单格式无法识别")
        }
        let rawItems = EmbyValue.array(dict, "Items") ?? []
        let items = rawItems.compactMap { value -> VodItem? in
            guard let entry = value as? [String: Any] else { return nil }
            return makeItem(entry, credential: credential)
        }
        let total = EmbyValue.int(dict["TotalRecordCount"]) ?? items.count
        let pageSize = query.first(where: { $0.0 == "Limit" }).flatMap { Int($0.1) } ?? 40
        return VodPage(
            items: items,
            page: page,
            pageCount: max(1, Int(ceil(Double(total) / Double(max(1, pageSize))))),
            total: total
        )
    }

    private func imageFields() -> [(String, String)] {
        [
            ("Fields", "PrimaryImageAspectRatio,Overview,Genres,CommunityRating,ProductionYear,MediaSources,UserData,ChildCount"),
            ("ImageTypeLimit", "1"),
            ("EnableImageTypes", "Primary,Backdrop")
        ]
    }

    private func makeItem(_ dict: [String: Any], credential: EmbyCredential) -> VodItem {
        let id = EmbyValue.string(dict["Id"]) ?? UUID().uuidString
        let name = EmbyValue.string(dict["Name"]) ?? "未命名"
        let genres = EmbyValue.strings(dict["Genres"]).prefix(2).joined(separator: " ")
        let type = EmbyValue.string(dict["Type"]) ?? ""
        let mediaSource = (EmbyValue.array(dict, "MediaSources") ?? [])
            .compactMap { $0 as? [String: Any] }.first
        let format = mediaSource.map { MediaFormatDetector.detect($0) }
        let remarks: String?
        switch type {
        case "Series":
            remarks = "剧集"
        case "Movie":
            // 海报角标直接标出清晰度与容器，一眼就知道哪些是 4K MKV
            let parts = [format?.quality, format?.container.uppercased()]
                .compactMap { value -> String? in
                    guard let value, !value.isEmpty else { return nil }
                    return value
                }
            remarks = parts.isEmpty ? nil : parts.joined(separator: " ")
        default:
            remarks = nil
        }
        let score = EmbyValue.double(dict["CommunityRating"]).flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
        return VodItem(
            sourceID: sourceID,
            sourceName: sourceName,
            vodID: id,
            name: name,
            pic: imageURL(dict: dict, credential: credential),
            remarks: remarks,
            year: EmbyValue.string(dict["ProductionYear"]),
            area: nil,
            typeName: genres.isEmpty ? nil : genres,
            score: score,
            tag: nil
        )
    }

    /// Emby 图片地址把 token 直接放进 query，AVPlayer / 图片加载器都能裸 GET。
    private func imageURL(dict: [String: Any], credential: EmbyCredential) -> String? {
        let id = EmbyValue.string(dict["Id"]) ?? ""
        guard !id.isEmpty else { return nil }
        var query: [(String, String)] = [("MaxWidth", "500"), ("Quality", "88")]
        var path = ""
        if let tag = EmbyValue.string(dict["PrimaryImageTag"]), !tag.isEmpty {
            path = "/Items/\(id)/Images/Primary"
            query.append(("Tag", tag))
        } else if let backdrops = dict["BackdropImageTags"] as? [String], let first = backdrops.first, !first.isEmpty {
            path = "/Items/\(id)/Images/Backdrop/0"
            query.append(("Tag", first))
        } else if let imageTags = dict["ImageTags"] as? [String: Any],
                  let tag = EmbyValue.string(imageTags["Primary"]), !tag.isEmpty {
            path = "/Items/\(id)/Images/Primary"
            query.append(("Tag", tag))
        }
        guard !path.isEmpty else { return nil }
        query.append(("api_key", credential.token))
        return urlString(path: path, query: query)
    }

    /// 每个 MediaSource 生成一条独立线路（同片的 4K / 1080P / 不同压制版本都能切换）。
    /// 极影视没有服务端转码，只给原始文件，所以线路里附带真实编码信息，
    /// 界面据此提示「App 内播不了，请用 Infuse / VLC 打开」。
    private func playbackLines(
        for itemID: String,
        sources: [[String: Any]],
        credential: EmbyCredential
    ) async -> [PlayLine] {
        let resolved: [[String: Any]] = sources.isEmpty ? [["Id": ""]] : sources
        var lines: [PlayLine] = []

        // 标准 Emby / Jellyfin 才有 HLS 服务端转码；极影视对 master.m3u8 返回 404。
        // 探测一次并按服务器缓存，避免把一条注定失败的线路摆在第一位。
        let canTranscode = await supportsTranscoding(itemID: itemID, credential: credential)
        if canTranscode {
            let hlsURL = urlString(path: "/Videos/\(itemID)/master.m3u8", query: [
                ("api_key", credential.token),
                ("DeviceId", binding.deviceID),
                ("VideoCodec", "h264"),
                ("AudioCodec", "aac,mp3"),
                ("MaxWidth", "1920"),
                ("PlaySessionId", UUID().uuidString)
            ])
            lines.append(PlayLine(
                name: "兼容转码 · HLS",
                episodes: [Episode(name: "H.264 / AAC", url: hlsURL)],
                badge: "H.264 · AAC",
                note: "服务器实时转码，兼容性最好，App 内可直接播放"
            ))
        }

        for (index, source) in resolved.enumerated() {
            let info = MediaFormatDetector.detect(source)
            let sourceID = source["Id"] as? String ?? ""
            var query: [(String, String)] = [
                ("Static", "true"),
                ("api_key", credential.token),
                ("DeviceId", binding.deviceID),
                ("PlaySessionId", UUID().uuidString)
            ]
            if !sourceID.isEmpty { query.append(("MediaSourceId", sourceID)) }
            let directURL = urlString(path: "/Videos/\(itemID)/stream", query: query)

            let prefix = resolved.count > 1 ? "版本 \(index + 1)" : "原画"
            let name = [prefix, info.quality].filter { !$0.isEmpty }.joined(separator: " · ")
            var episodes: [Episode] = [
                Episode(name: "原画直连", url: directURL, media: info)
            ]
            if canTranscode {
                // /original 在极影视上是 404，只在标准 Emby 上作为备用地址提供
                episodes.append(Episode(
                    name: "备用直连",
                    url: urlString(path: "/Videos/\(itemID)/original", query: query),
                    media: info
                ))
            }
            lines.append(PlayLine(
                name: name,
                episodes: episodes,
                badge: info.badge,
                note: info.isNativePlayable
                    ? "iOS 原生播放器可直接播放"
                    : "iOS 无法直解，建议用其他播放器打开"
            ))
        }

        guard !canTranscode else { return lines }
        // 没有转码线路时，把能直解的版本排前面，减少一进播放器就失败的概率
        return lines.sorted { lhs, rhs in
            let l = lhs.episodes.first?.media?.isNativePlayable ?? false
            let r = rhs.episodes.first?.media?.isNativePlayable ?? false
            return (l ? 0 : 1) < (r ? 0 : 1)
        }
    }

    /// 探测服务器是否真的支持 HLS 转码。极影视返回 404，标准 Emby 返回 #EXTM3U。
    /// 结果按服务器地址缓存，同一会话只探测一次。
    private func supportsTranscoding(itemID: String, credential: EmbyCredential) async -> Bool {
        let key = normalizedBase()
        if let cached = await EmbySessionCache.shared.transcoding(for: key) { return cached }
        let urlString = urlString(path: "/Videos/\(itemID)/master.m3u8", query: [
            ("api_key", credential.token),
            ("DeviceId", binding.deviceID),
            ("VideoCodec", "h264"),
            ("AudioCodec", "aac"),
            ("MaxWidth", "1920"),
            ("PlaySessionId", UUID().uuidString)
        ])
        var supported = false
        if let url = URL(string: urlString) {
            var request = URLRequest(url: url)
            request.timeoutInterval = 3
            request.setValue(GuanXingHTTP.userAgent, forHTTPHeaderField: "User-Agent")
            if let (data, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let head = String(data: data.prefix(512), encoding: .utf8),
               head.contains("#EXTM3U") {
                supported = true
            }
        }
        await EmbySessionCache.shared.setTranscoding(supported, for: key)
        return supported
    }

    private func fetchEpisodes(seriesID: String, credential: EmbyCredential) async throws -> [Episode] {
        let raw = try await getJSON(
            path: "/Users/\(credential.userID)/Items",
            query: [
                ("ParentId", seriesID),
                ("IncludeItemTypes", "Episode"),
                ("Recursive", "true"),
                ("SortBy", "ParentIndexNumber,IndexNumber"),
                ("SortOrder", "Ascending"),
                ("Limit", "600"),
                ("Fields", "MediaSources,Overview")
            ],
            credential: credential
        )
        let entries = (raw as? [String: Any]).flatMap { EmbyValue.array($0, "Items") } ?? []
        var output: [Episode] = []
        for case let dict as [String: Any] in entries {
            guard let id = EmbyValue.string(dict["Id"]) else { continue }
            let season = EmbyValue.int(dict["ParentIndexNumber"]) ?? 1
            let index = EmbyValue.int(dict["IndexNumber"]) ?? (output.count + 1)
            let title = EmbyValue.string(dict["Name"]) ?? "第 \(index) 集"
            let label = "S\(String(format: "%02d", season))E\(String(format: "%02d", index)) · \(title)"
            let mediaDict = (EmbyValue.array(dict, "MediaSources") ?? [])
                .compactMap { $0 as? [String: Any] }.first
            let info = mediaDict.map { MediaFormatDetector.detect($0) }
            let sourceID = mediaDict?["Id"] as? String
            var query: [(String, String)] = [
                ("Static", "true"),
                ("api_key", credential.token),
                ("DeviceId", binding.deviceID)
            ]
            if let sourceID { query.append(("MediaSourceId", sourceID)) }
            output.append(Episode(
                name: label,
                url: urlString(path: "/Videos/\(id)/stream", query: query),
                media: info
            ))
        }
        return output
    }

    // MARK: - 认证

    private func resolveCredential() async throws -> EmbyCredential {
        let key = "\(normalizedBase())|\(binding.username)|\(binding.apiKey)"
        let token: String
        var userID = binding.userID

        if !binding.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            token = binding.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let cached = await EmbySessionCache.shared.token(for: key) {
            token = cached
        } else {
            guard !binding.username.isEmpty, !binding.password.isEmpty else {
                throw GuanXingError.empty("请填写 API 密钥，或填写 Emby 用户名和密码")
            }
            let authenticated = try await authenticate()
            await EmbySessionCache.shared.setToken(authenticated.token, for: key)
            token = authenticated.token
            if userID.isEmpty { userID = authenticated.userID }
        }

        if userID.isEmpty {
            if let cached = await EmbySessionCache.shared.userID(for: key) {
                userID = cached
            } else {
                let resolved = try await queryUserID(token: token)
                await EmbySessionCache.shared.setUserID(resolved, for: key)
                userID = resolved
            }
        }
        guard !userID.isEmpty else {
            throw GuanXingError.empty("无法取得 Emby 用户 Id，请检查密钥权限")
        }
        return EmbyCredential(token: token, userID: userID)
    }

    private func authenticate() async throws -> (token: String, userID: String) {
        let body: [String: Any] = ["Username": binding.username, "Pw": binding.password]
        let payload = try JSONSerialization.data(withJSONObject: body)
        guard let url = URL(string: urlString(path: "/Users/AuthenticateByName", query: [])) else {
            throw GuanXingError.invalidURL(binding.baseURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.timeoutInterval = timeout
        applyCommonHeaders(&request)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            "MediaBrowser Client=\"GuanXing\", Device=\"iPhone\", DeviceId=\"\(binding.deviceID)\", Version=\"1.2.0\"",
            forHTTPHeaderField: "X-Emby-Authorization"
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["AccessToken"] as? String, !accessToken.isEmpty else {
            throw GuanXingError.decode("登录失败：用户名或密码不正确")
        }
        let user = json["User"] as? [String: Any]
        let userID = user?["Id"] as? String ?? ""
        return (accessToken, userID)
    }

    private func queryUserID(token: String) async throws -> String {
        let credential = EmbyCredential(token: token, userID: "")
        if let raw = try? await getJSON(path: "/Users/Query", query: [], credential: credential),
           let dict = raw as? [String: Any],
           let items = EmbyValue.array(dict, "Items"),
           let first = items.first as? [String: Any],
           let id = EmbyValue.string(first["Id"]) { return id }
        if let raw = try? await getJSON(path: "/Users", query: [], credential: credential),
           let array = raw as? [Any],
           let first = array.first as? [String: Any],
           let id = EmbyValue.string(first["Id"]) { return id }
        throw GuanXingError.decode("读取用户列表失败，请确认 API 密钥有效")
    }

    // MARK: - HTTP

    private func getJSON(
        path: String,
        query: [(String, String)],
        credential: EmbyCredential
    ) async throws -> Any {
        var built = query
        built.append(("api_key", credential.token))
        guard let url = URL(string: urlString(path: path, query: built)) else {
            throw GuanXingError.invalidURL(binding.baseURL)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        applyCommonHeaders(&request)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(credential.token, forHTTPHeaderField: "X-Emby-Token")
        request.setValue(
            "MediaBrowser Client=\"GuanXing\", Device=\"iPhone\", DeviceId=\"\(binding.deviceID)\", Version=\"1.2.0\", Token=\"\(credential.token)\"",
            forHTTPHeaderField: "Authorization"
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data)
        do {
            return try JSONSerialization.jsonObject(with: data)
        } catch {
            throw GuanXingError.decode("Emby 返回内容不是 JSON")
        }
    }

    private func applyCommonHeaders(_ request: inout URLRequest) {
        request.setValue(GuanXingHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
    }

    private func validate(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw GuanXingError.network("非 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw GuanXingError.empty("Emby 拒绝了访问（401/403）：请检查 API 密钥或账号密码")
            }
            throw GuanXingError.http(http.statusCode)
        }
        _ = data
    }

    private func normalizedBase() -> String {
        EmbyBindingNormalizer.baseURL(binding.baseURL)
    }

    private func urlString(path: String, query: [(String, String)]) -> String {
        var components = URLComponents()
        let full = normalizedBase() + path
        guard let base = URLComponents(string: full) else { return full }
        components = base
        var items = components.queryItems ?? []
        for (key, value) in query where !value.isEmpty {
            items.append(URLQueryItem(name: key, value: value))
        }
        components.queryItems = items.isEmpty ? nil : items
        return components.string ?? full
    }
}

// MARK: - 宽松取值（Emby 的字段类型在不同版本里会变）

private enum EmbyValue {
    static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }

    static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: return number.intValue
        case let text as String: return Int(text)
        default: return nil
        }
    }

    static func double(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber: return number.doubleValue
        case let text as String: return Double(text)
        default: return nil
        }
    }

    static func array(_ value: Any?, _ key: String) -> [Any]? {
        if key.isEmpty { return value as? [Any] }
        guard let dict = value as? [String: Any] else { return nil }
        return dict[key] as? [Any]
    }

    static func strings(_ value: Any?) -> [String] {
        (value as? [Any])?.compactMap { string($0) } ?? []
    }

    static func firstPerson(_ dict: [String: Any], role: String) -> String? {
        let people = dict["People"] as? [Any] ?? []
        for case let person as [String: Any] in people where (person["Type"] as? String) == role {
            return string(person["Name"])
        }
        return nil
    }

    static func peopleNames(_ dict: [String: Any], role: String, limit: Int) -> String? {
        let people = dict["People"] as? [Any] ?? []
        let names = people.compactMap { raw -> String? in
            guard let person = raw as? [String: Any],
                  (person["Type"] as? String) == role else { return nil }
            return string(person["Name"])
        }
        guard !names.isEmpty else { return nil }
        return Array(names.prefix(limit)).joined(separator: ", ")
    }
}
