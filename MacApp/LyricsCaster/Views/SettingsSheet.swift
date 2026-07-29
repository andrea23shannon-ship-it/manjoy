// SettingsSheet.swift
// Mac端 - 设置页面
// 包含API接口管理等设置项

import SwiftUI

struct SettingsSheet: View {
    @Environment(\.presentationMode) var presentationMode
    @EnvironmentObject var apiConfigManager: APIConfigManager
    @EnvironmentObject var server: MultipeerServer
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var screenManager: ScreenManager
    @State private var showLyricsLibrary = false
    @State private var macPairCode = ""
    @ObservedObject private var libraryManager = LyricsLibraryManager.shared

    var body: some View {
        VStack(spacing: 0) {
            // 标题栏
            HStack {
                Text("设置")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button("完成") { presentationMode.wrappedValue.dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()

            Divider()

            ScrollView {
                VStack(spacing: 16) {
                    // 投影设置
                    projectionSection

                    // 店铺配对码
                    pairCodeSection

                    // 歌词库管理
                    lyricsLibrarySection

                    // API 接口管理
                    apiConfigSection

                    // 关于
                    aboutSection
                }
                .padding()
            }
        }
        .frame(width: 560, height: 520)
        .sheet(isPresented: $showLyricsLibrary) {
            LyricsLibrarySheet()
                .environmentObject(appState)
        }
    }

    // MARK: - 店铺配对码
    private var pairCodeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "key.fill")
                    .foregroundColor(.green)
                    .font(.title3)
                Text("店铺配对码")
                    .font(.headline)
                Spacer()
            }
            HStack(spacing: 10) {
                TextField("配对码", text: $macPairCode)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                    .font(.title3.monospacedDigit())
                Button("保存") {
                    let c = macPairCode.trimmingCharacters(in: .whitespaces)
                    if !c.isEmpty { UserDefaults.standard.set(c, forKey: MultipeerServer.pairCodeKey) }
                }
                Spacer()
            }
            Text("手机第一次连接投影时，需在 App 里输入这个配对码（输一次即可，本机记住，之后自动重连无需再输）。没有配对码的设备无法连接，防止客人乱连你的投影。")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(NSColor.controlBackgroundColor)))
        .onAppear { macPairCode = server.storePairCode }
    }

    // MARK: - 投影设置
    private var projectionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "rectangle.on.rectangle")
                    .foregroundColor(.green)
                    .font(.title3)
                Text("投影设置")
                    .font(.headline)
                Spacer()
            }

            Divider()

            Toggle(isOn: $screenManager.autoProjection) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动投影")
                        .font(.callout)
                    Text("检测到投影仪或 LED 屏接入时，自动向全部外接屏投影")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .toggleStyle(.switch)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.05)))
    }

    // MARK: - 歌词库管理
    private var lyricsLibrarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "music.note.list")
                    .foregroundColor(.purple)
                    .font(.title3)
                Text("歌词库管理")
                    .font(.headline)

                Spacer()

                Text("\(libraryManager.items.count) 首歌词")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Divider()

            // 最近添加的歌词（最多3首）
            if libraryManager.items.isEmpty {
                HStack {
                    Spacer()
                    VStack(spacing: 6) {
                        Text("暂无歌词")
                            .font(.callout)
                            .foregroundColor(.secondary)
                        Text("使用歌词制作器生成歌词后会自动同步到这里")
                            .font(.caption)
                            .foregroundColor(.secondary.opacity(0.6))
                    }
                    .padding(.vertical, 8)
                    Spacer()
                }
            } else {
                VStack(spacing: 4) {
                    ForEach(Array(libraryManager.items.prefix(3))) { item in
                        HStack(spacing: 8) {
                            Image(systemName: "music.note")
                                .font(.caption)
                                .foregroundColor(.purple.opacity(0.6))
                            Text(item.title)
                                .font(.callout)
                                .lineLimit(1)
                            Text("- \(item.artist)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Text("\(item.lyricsCount)行")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 3)
                    }
                    if libraryManager.items.count > 3 {
                        Text("还有 \(libraryManager.items.count - 3) 首...")
                            .font(.caption)
                            .foregroundColor(.secondary.opacity(0.6))
                    }
                }
            }

            Divider()

            HStack(spacing: 12) {
                Button(action: { showLyricsLibrary = true }) {
                    Label("打开歌词库", systemImage: "list.bullet.rectangle")
                }
                .compatibleButtonStyle()

                Button(action: { libraryManager.importFiles() }) {
                    Label("导入歌词", systemImage: "square.and.arrow.down")
                }
                .compatibleBorderedStyle()

                Spacer()

                Button(action: { libraryManager.openInFinder() }) {
                    Label("文件夹", systemImage: "folder")
                }
                .compatibleBorderedStyle()
            }

            Divider()

            // 云端同步
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "cloud.fill")
                        .foregroundColor(.blue)
                        .font(.caption)
                    Text("云端同步")
                        .font(.callout.weight(.medium))
                    Spacer()
                    Text(libraryManager.cloudServerURL)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 10) {
                    Button(action: { libraryManager.syncFromCloud() }) {
                        Label("从云端同步", systemImage: "icloud.and.arrow.down")
                    }
                    .compatibleBorderedStyle()
                    .disabled(libraryManager.isLoading)

                    Spacer()
                }

                if !libraryManager.cloudSyncStatus.isEmpty {
                    Text(libraryManager.cloudSyncStatus)
                        .font(.caption)
                        .foregroundColor(libraryManager.cloudSyncStatus.contains("失败") || libraryManager.cloudSyncStatus.contains("无效")
                            ? .red : .green)
                }
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.05)))
    }

    // MARK: - API 接口管理
    private var apiConfigSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 标题行
            HStack {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .foregroundColor(Color(red: 0.0, green: 0.5, blue: 0.5))
                    .font(.title3)
                Text("API 接口管理")
                    .font(.headline)

                Spacer()

                if apiConfigManager.configVersion > 0 {
                    Text("v\(apiConfigManager.configVersion) · \(apiConfigManager.lastUpdated)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    Text("未加载配置")
                        .font(.caption)
                        .foregroundColor(.orange)
                }
            }

            Divider()

            // 健康检测结果
            VStack(spacing: 8) {
                HStack(spacing: 0) {
                    apiStatusRow("QQ音乐 搜索", status: apiConfigManager.qqMusicSearchOK)
                    apiStatusRow("QQ音乐 歌词", status: apiConfigManager.qqMusicLyricsOK)
                }
                HStack(spacing: 0) {
                    apiStatusRow("网易云 搜索", status: apiConfigManager.neteaseSearchOK)
                    apiStatusRow("网易云 歌词", status: apiConfigManager.neteaseLyricsOK)
                }
                HStack(spacing: 0) {
                    apiStatusRow("歌词库 搜索", status: apiConfigManager.kugouSearchOK)
                    apiStatusRow("歌词库 歌词", status: apiConfigManager.kugouLyricsOK)
                }
            }

            if let time = apiConfigManager.lastCheckTime {
                Text("最近检测: \(formatCheckTime(time))")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Divider()

            // 操作按钮
            HStack(spacing: 12) {
                Button(action: {
                    Task { await apiConfigManager.fetchRemoteConfig() }
                }) {
                    Label("刷新配置", systemImage: "arrow.clockwise")
                }
                .compatibleBorderedStyle()
                .disabled(apiConfigManager.isLoading)

                Button(action: {
                    Task { await apiConfigManager.checkAllAPIs() }
                }) {
                    if apiConfigManager.isChecking {
                        ProgressView()
                            .scaleEffect(0.7)
                            .frame(width: 60)
                    } else {
                        Label("检测接口", systemImage: "stethoscope")
                    }
                }
                .compatibleBorderedStyle()
                .disabled(apiConfigManager.isChecking)

                Spacer()

                Button(action: {
                    apiConfigManager.pushConfigToPhone()
                }) {
                    if apiConfigManager.isPushing {
                        ProgressView()
                            .scaleEffect(0.7)
                            .frame(width: 80)
                    } else {
                        Label("推送到手机", systemImage: "iphone.and.arrow.forward")
                    }
                }
                .compatibleButtonStyle()
                .accentColor(Color(red: 0.0, green: 0.5, blue: 0.5))
                .disabled(server.connectedPeers.isEmpty || apiConfigManager.isPushing || apiConfigManager.configJSON.isEmpty)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.05)))
    }

    // MARK: - 关于
    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "info.circle")
                    .foregroundColor(.blue)
                    .font(.title3)
                Text("关于")
                    .font(.headline)
                Spacer()
            }

            Divider()

            HStack {
                Text("民谣棠投屏助手")
                    .font(.subheadline)
                Spacer()
                Text("v1.0")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }

            Text("iOS搜索歌词 → Mac投影显示，支持QQ音乐、网易云、民谣棠歌词库")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.05)))
    }

    // MARK: - 辅助
    @ViewBuilder
    private func apiStatusRow(_ name: String, status: Bool?) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(status == nil ? Color.gray : (status! ? Color.green : Color.red))
                .frame(width: 8, height: 8)
            Text(name)
                .font(.callout)
            Spacer()
            Text(status == nil ? "未检测" : (status! ? "正常" : "异常"))
                .font(.caption)
                .foregroundColor(status == nil ? .secondary : (status! ? .green : .red))
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
    }

    private func formatCheckTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
}
