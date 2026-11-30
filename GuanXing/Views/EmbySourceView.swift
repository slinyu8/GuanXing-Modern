import SwiftUI
import UIKit
import GuanXingCore

/// 添加 / 编辑「本地媒体库」源：极空间 NAS 上的 Emby，或任意 Emby / Jellyfin 服务器。
///
/// 保存后它会变成一个普通的点播源出现在源管理里，
/// 首页、搜索、收藏、历史、播放器都无需改动即可使用。
struct EmbySourceView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app

    /// 传入已有源表示编辑；nil 表示新增。
    let existing: VodSource?

    enum AuthMode: Int {
        case apiKey = 0
        case account = 1
    }

    @State private var name = ""
    @State private var address = ""
    @State private var authMode: AuthMode = .apiKey
    @State private var apiKey = ""
    @State private var username = ""
    @State private var password = ""
    @State private var preferTranscode = false
    @State private var libraries: [EmbyLibrary] = []
    @State private var selectedLibraries: Set<String> = []
    @State private var isTesting = false
    @State private var statusMessage = ""
    @State private var statusIsError = false
    @State private var didTest = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    introCard
                    serverSection
                    authSection
                    testSection
                    if !libraries.isEmpty { librarySection }
                    playbackSection
                    if existing != nil { deleteSection }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .gxScreenBackground()
            .navigationTitle(existing == nil ? "添加本地媒体库" : "编辑媒体库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(GXTheme.secondaryText)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .foregroundStyle(GXTheme.gold)
                        .disabled(!canSave)
                }
            }
        }
        .onAppear(perform: prefill)
    }

    // MARK: - 界面块

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "externaldrive.connected.to.line.below")
                    .font(.title3)
                    .foregroundStyle(GXTheme.gold)
                Text("极空间 NAS / Emby 媒体库")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            Text("把家里的媒体库直接接进 App：片单、封面、剧集、播放进度都和在线源一样使用。手机和 NAS 需在同一局域网；外网访问请填反向代理地址。")
                .font(.caption)
                .foregroundStyle(GXTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text("常用地址：http://NAS的IP:8096\n首次使用请允许「本地网络」权限；凭据只保存在本机。")
                .font(.caption2)
                .foregroundStyle(GXTheme.secondaryText.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .gxCard(padding: 16)
    }

    private var serverSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("服务器", icon: "server.rack")
            fieldRow(title: "名称", placeholder: "客厅 NAS / 家庭影音库", text: $name)
            fieldRow(title: "地址", placeholder: "http://192.168.31.83:8096", text: $address, keyboard: .URL)
                .onChange(of: address) { _, _ in resetTest() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .gxCard(padding: 16)
    }

    private var authSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("登录方式", icon: "key")
            Picker("认证方式", selection: $authMode) {
                Text("API 密钥（推荐）").tag(AuthMode.apiKey)
                Text("用户名 + 密码").tag(AuthMode.account)
            }
            .pickerStyle(.segmented)
            .onChange(of: authMode) { _, _ in resetTest() }

            if authMode == .apiKey {
                fieldRow(title: "API 密钥", placeholder: "Emby 控制台 → 高级 → API 密钥", text: $apiKey, keyboard: .asciiCapable)
                    .onChange(of: apiKey) { _, _ in resetTest() }
                Text("密钥方式最稳定；在 Emby 网页端用管理员登录后创建，新建后点「保存」生效。")
                    .font(.caption2)
                    .foregroundStyle(GXTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                fieldRow(title: "用户名", placeholder: "Emby 用户名", text: $username)
                    .onChange(of: username) { _, _ in resetTest() }
                secureRow(title: "密码", placeholder: "Emby 登录密码", text: $password)
                    .onChange(of: password) { _, _ in resetTest() }
                Text("用账号密码登录时，App 会换取临时访问令牌并缓存在内存中；不会写入磁盘。")
                    .font(.caption2)
                    .foregroundStyle(GXTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .gxCard(padding: 16)
    }

    private var testSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    Task { await testConnection() }
                } label: {
                    Label(isTesting ? "连接中…" : "测试连接并读取媒体库", systemImage: "waveform.path.ecg")
                }
                .buttonStyle(GXPrimaryButtonStyle())
                .disabled(isTesting || !hasCredential)
                if didTest && !statusIsError {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(GXTheme.success)
                }
            }
            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(statusIsError ? GXTheme.danger : GXTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if statusIsError {
                Text("排查：① 手机与 NAS 是否在同一 Wi-Fi；② 端口是否正确（Emby 常用 8096 / 8920）；③ 是否允许了「本地网络」；④ 密钥或账号密码是否正确。")
                    .font(.caption2)
                    .foregroundStyle(GXTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .gxCard(padding: 16)
    }

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("要显示的媒体库", icon: "square.stack.3d.up")
            Text("不勾选任何一项 = 显示全部。勾选后首页与分类只会出现这些库。")
                .font(.caption2)
                .foregroundStyle(GXTheme.secondaryText)
            ForEach(libraries) { library in
                Button {
                    toggle(library.id)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: selectedLibraries.contains(library.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selectedLibraries.contains(library.id) ? GXTheme.gold : GXTheme.secondaryText)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(library.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white)
                            Text(library.type.isEmpty ? "媒体库" : library.type)
                                .font(.caption2)
                                .foregroundStyle(GXTheme.secondaryText)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .gxCard(padding: 16)
    }

    private var playbackSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            sectionTitle("播放方式", icon: "play.rectangle")
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "info.circle.fill")
                    .font(.caption)
                    .foregroundStyle(GXTheme.comet)
                Text("极空间极影视只输出原始文件，不提供服务端转码。App 会自动识别编码：MP4 / H.264 / AAC 直接在 App 内播放；4K MKV / H.265 / DTS 会标出格式，并支持一键交给 Infuse、VLC、nPlayer 播放。")
                    .font(.caption2)
                    .foregroundStyle(GXTheme.secondaryText)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("若接入的是标准 Emby / Jellyfin，App 会额外提供服务器转码的 HLS 线路。")
                .font(.caption2)
                .foregroundStyle(GXTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .gxCard(padding: 16)
    }

    private var deleteSection: some View {
        Button(role: .destructive) {
            if let existing { app.deleteEmbySource(existing) }
            dismiss()
        } label: {
            Label("删除这个媒体库源", systemImage: "trash")
        }
        .buttonStyle(GXSecondaryButtonStyle())
    }

    // MARK: - 小组件

    private func sectionTitle(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
    }

    private func fieldRow(
        title: String,
        placeholder: String,
        text: Binding<String>,
        keyboard: UIKeyboardType = .default
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(GXTheme.secondaryText)
            TextField(placeholder, text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.subheadline)
                .foregroundStyle(.white)
                .tint(GXTheme.gold)
                .padding(10)
                .background(GXTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }

    private func secureRow(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(GXTheme.secondaryText)
            SecureField(placeholder, text: text)
                .font(.subheadline)
                .foregroundStyle(.white)
                .tint(GXTheme.gold)
                .padding(10)
                .background(GXTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }

    // MARK: - 行为

    private var hasCredential: Bool {
        guard EmbyBindingNormalizer.looksValid(address) else { return false }
        if authMode == .apiKey { return !apiKey.trimmingCharacters(in: .whitespaces).isEmpty }
        return !username.isEmpty && !password.isEmpty
    }

    private var canSave: Bool { hasCredential }

    private func prefill() {
        guard let binding = existing?.emby else { return }
        name = existing?.name ?? ""
        address = binding.baseURL
        apiKey = binding.apiKey
        username = binding.username
        password = binding.password
        authMode = binding.apiKey.isEmpty ? .account : .apiKey
        preferTranscode = binding.preferTranscode
        selectedLibraries = Set(binding.libraryIDs)
        if name.isEmpty { name = "家庭媒体库" }
    }

    private func makeBinding() -> EmbyBinding {
        // 没点「测试连接」时保留原来勾选的库，避免一保存就把选择清空。
        let savedIDs = existing?.emby?.libraryIDs ?? []
        let chosen = libraries.isEmpty
            ? savedIDs
            : libraries.filter { selectedLibraries.contains($0.id) }.map(\.id)
        return EmbyBinding(
            baseURL: EmbyBindingNormalizer.baseURL(address),
            apiKey: authMode == .apiKey ? apiKey.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            username: authMode == .account ? username.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            password: authMode == .account ? password : "",
            userID: existing?.emby?.userID ?? "",
            deviceID: existing?.emby?.deviceID ?? UUID().uuidString,
            libraryIDs: chosen,
            preferTranscode: preferTranscode
        )
    }

    private func resetTest() {
        didTest = false
        statusMessage = ""
        statusIsError = false
    }

    private func toggle(_ id: String) {
        if selectedLibraries.contains(id) { selectedLibraries.remove(id) }
        else { selectedLibraries.insert(id) }
    }

    @MainActor
    private func testConnection() async {
        isTesting = true
        statusIsError = false
        statusMessage = "正在连接…"
        defer { isTesting = false }
        let client = EmbyClient(binding: makeBinding())
        do {
            let summary = try await client.testConnection()
            let found = try await client.libraries()
            libraries = found
            if selectedLibraries.isEmpty, let saved = existing?.emby?.libraryIDs, !saved.isEmpty {
                selectedLibraries = Set(saved)
            }
            statusMessage = summary + "\n" + found.map { "· \($0.name)" }.joined(separator: "\n")
            statusIsError = false
            didTest = true
        } catch {
            statusMessage = "连接失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            statusIsError = true
            didTest = false
        }
    }

    private func save() {
        let source = app.upsertEmbySource(name: name, binding: makeBinding())
        app.setImportAlert(
            title: "媒体库已接入",
            message: "「\(source.name)」已加入点播源，并设为首页默认片源。",
            detail: "在首页「我的片源」里可随时切回在线采集源；播放器内可随时切换线路，4K MKV / H.265 建议用其他播放器打开。"
        )
        dismiss()
    }
}
