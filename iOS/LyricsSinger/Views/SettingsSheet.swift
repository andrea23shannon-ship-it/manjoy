// SettingsSheet.swift
// iOS端 - 设置页面
// 包含API配置信息和关于

import SwiftUI

struct SettingsSheet: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var apiConfigManager: APIConfigManager

    @State private var lyricsMakerURL: String = UserDefaults.standard.string(forKey: "LyricsMakerServerURL") ?? "https://lyrics-review.taihaowang.cn"
    @State private var lyricsMakerToken: String = LibraryCredentialStore.readToken()
    @State private var serverTestStatus: String = ""

    var body: some View {
        NavigationStack {
            List {
                // 民谣棠歌词库设置
                lyricsMakerSection

                // API 配置信息
                apiConfigSection

                // 关于
                aboutSection
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    // MARK: - 民谣棠歌词库
    private var lyricsMakerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("LyricsMaker 服务器地址")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField("https://lyrics.taihaowang.cn", text: $lyricsMakerURL)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)

                SecureField("歌词库访问 Token（可选）", text: $lyricsMakerToken)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }

            HStack {
                Button(action: saveLyricsMakerSettings) {
                    Label("保存", systemImage: "checkmark.circle")
                }

                Spacer()

                Button(action: testLyricsMakerConnection) {
                    Label("测试连接", systemImage: "wifi")
                }
            }

            if !serverTestStatus.isEmpty {
                Text(serverTestStatus)
                    .font(.caption)
                    .foregroundColor(serverTestStatus.contains("成功") ? .green : .red)
            }

            Text("确保 iPhone 和 Mac 在同一 WiFi 下，LyricsMaker 正在运行")
                .font(.caption2)
                .foregroundColor(.secondary)
        } header: {
            Label("民谣棠歌词库", systemImage: "music.note.list")
        }
    }

    private func saveLyricsMakerSettings() {
        let url = normalizedServerURL(lyricsMakerURL)
        guard let parsed = URL(string: url), parsed.host != nil else {
            serverTestStatus = "URL 格式错误"
            return
        }
        lyricsMakerURL = url
        UserDefaults.standard.set(url, forKey: "LyricsMakerServerURL")
        LibraryCredentialStore.saveToken(lyricsMakerToken)
        serverTestStatus = "已保存"
    }

    private func normalizedServerURL(_ rawURL: String) -> String {
        let value = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch value {
        case "http://120.25.174.142:9090", "https://120.25.174.142:9090":
            return "https://lyrics.taihaowang.cn"
        case "http://120.25.174.142:9091", "https://120.25.174.142:9091":
            return "https://lyrics-review.taihaowang.cn"
        default:
            return value
        }
    }

    private func testLyricsMakerConnection() {
        serverTestStatus = "测试中..."
        let urlStr = normalizedServerURL(lyricsMakerURL)
        guard let url = URL(string: "\(urlStr)/api/library?strict_auth=1") else {
            serverTestStatus = "URL 格式错误"
            return
        }
        var request = URLRequest(url: url)
        let token = lyricsMakerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: "X-Library-Token")
        }
        Task {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                if httpCode == 200,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let items = json["items"] as? [[String: Any]] {
                    await MainActor.run {
                        serverTestStatus = "连接成功，歌词库共 \(items.count) 首"
                    }
                } else if httpCode == 401 || httpCode == 403 {
                    await MainActor.run {
                        serverTestStatus = "Token 无效或未填写"
                    }
                } else {
                    await MainActor.run {
                        serverTestStatus = "服务器响应异常 (HTTP \(httpCode))"
                    }
                }
            } catch {
                await MainActor.run {
                    serverTestStatus = "连接失败: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - API 配置信息
    private var apiConfigSection: some View {
        Section {
            if apiConfigManager.configVersion > 0 {
                HStack {
                    Text("配置版本")
                    Spacer()
                    Text("v\(apiConfigManager.configVersion)")
                        .foregroundColor(.secondary)
                }
                HStack {
                    Text("更新日期")
                    Spacer()
                    Text(apiConfigManager.lastUpdated)
                        .foregroundColor(.secondary)
                }
            } else {
                Text("未加载远程配置")
                    .foregroundColor(.orange)
            }

            Button(action: {
                Task { await apiConfigManager.fetchRemoteConfig() }
            }) {
                HStack {
                    Label("刷新配置", systemImage: "arrow.clockwise")
                    Spacer()
                    if apiConfigManager.isLoading {
                        ProgressView()
                    }
                }
            }
            .disabled(apiConfigManager.isLoading)
        } header: {
            Label("API 接口配置", systemImage: "antenna.radiowaves.left.and.right")
        }
    }

    // MARK: - 关于
    private var aboutSection: some View {
        Section {
            HStack {
                Text("应用名称")
                Spacer()
                Text("民谣棠歌词助手")
                    .foregroundColor(.secondary)
            }
            HStack {
                Text("版本号")
                Spacer()
                Text("v1.0")
                    .foregroundColor(.secondary)
            }
            Text("iOS搜索歌词 → Mac/Windows投影显示，支持QQ音乐、网易云、民谣棠歌词库")
                .font(.caption)
                .foregroundColor(.secondary)
        } header: {
            Label("关于", systemImage: "info.circle")
        }
    }
}
