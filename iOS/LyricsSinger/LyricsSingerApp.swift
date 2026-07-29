// LyricsSingerApp.swift
// 歌词投屏 - 歌手端 (iOS)
//
// 功能：
// 1. 搜索歌曲（网易云/QQ音乐/民谣棠歌词库）
// 2. 显示歌词给歌手看（台上用）
// 3. 通过 MultipeerConnectivity 实时发送歌词到Mac
// 4. 支持自动滚动和手动点击切换行
//
// Mac端接收后自定义样式，通过HDMI投影给观众

import SwiftUI

@main
struct LyricsSingerApp: App {
    @StateObject private var client = MultipeerClient()
    @StateObject private var wsClient = WebSocketClient()
    @StateObject private var searchService = LyricsSearchService()
    @StateObject private var apiConfigManager = APIConfigManager.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(client)
                .environmentObject(wsClient)
                .environmentObject(searchService)
                .environmentObject(apiConfigManager)
                .onAppear {
                    // 调试：验证 ATS 设置
                    if let ats = Bundle.main.infoDictionary?["NSAppTransportSecurity"] as? [String: Any] {
                        print("[ATS-DEBUG] NSAppTransportSecurity = \(ats)")
                    } else {
                        print("[ATS-DEBUG] ⚠️ NSAppTransportSecurity NOT FOUND in Info.plist!")
                    }
                    // 注入API配置管理器到搜索服务
                    searchService.configManager = apiConfigManager

                    // 注册Mac→iOS消息回调（接收API配置推送 + AI校准指令）
                    client.onMessageReceived = { message in
                        switch message.type {
                        case .apiConfigUpdate:
                            if let payload = try? JSONDecoder().decode(APIConfigPayload.self, from: message.payload) {
                                print("[LyricsSinger] 收到Mac推送的API配置 v\(payload.version)")
                                apiConfigManager.applyPushedConfig(payload: payload)
                            }
                        case .aiCalibration:
                            // Mac端AI语音校准 → 自动跳转到指定行
                            if let payload = try? JSONDecoder().decode(AICalibrationPayload.self, from: message.payload) {
                                DispatchQueue.main.async {
                                    let pm = PlaybackManager.shared
                                    guard pm.aiModeEnabled else { return }
                                    print("[AI] 收到校准指令: 跳转到第\(payload.targetLineIndex + 1)行 (置信度\(String(format: "%.0f%%", payload.confidence * 100)))")
                                    pm.jumpToLine(payload.targetLineIndex)
                                }
                            }
                        case .aiModeSync:
                            // Mac端同步AI模式开关状态
                            if let payload = try? JSONDecoder().decode(AIModePayload.self, from: message.payload) {
                                DispatchQueue.main.async {
                                    PlaybackManager.shared.aiModeEnabled = payload.enabled
                                    print("[AI] Mac端\(payload.enabled ? "开启" : "关闭")了AI模式")
                                }
                            }
                        default:
                            break
                        }
                    }

                    // 注入 client 到 PlaybackManager
                    PlaybackManager.shared.client = client

                    // 注册重连回调：连接恢复后自动重发歌词状态给Mac
                    client.onReconnected = {
                        print("[LyricsSingerApp] Mac连接恢复，重新同步状态...")
                        PlaybackManager.shared.resyncToMac()
                    }

                    // 自动开始搜索Mac（MultipeerConnectivity）
                    client.startSearching()
                    // 自动开始搜索Windows（WebSocket/Bonjour）
                    wsClient.startSearching()
                    // 保持屏幕常亮（歌手在台上需要一直看）
                    UIApplication.shared.isIdleTimerDisabled = true

                    // 启动时拉取远程配置
                    Task {
                        await apiConfigManager.fetchRemoteConfig()
                    }
                }
                .onDisappear {
                    UIApplication.shared.isIdleTimerDisabled = false
                }
        }
        .onChange(of: scenePhase) { newPhase in
            switch newPhase {
            case .active:
                // 从后台回到前台
                if !client.isConnected {
                    print("[LyricsSingerApp] 回到前台，重新搜索Mac...")
                    client.reconnect()
                }
                if !wsClient.isConnected {
                    wsClient.startSearching()
                }
                PlaybackManager.shared.handleEnterForeground()
            case .background:
                PlaybackManager.shared.handleEnterBackground()
            default:
                break
            }
        }
    }
}

// MARK: - 主界面
struct ContentView: View {
    @EnvironmentObject var client: MultipeerClient
    @EnvironmentObject var wsClient: WebSocketClient
    @EnvironmentObject var searchService: LyricsSearchService
    @State private var selectedSong: SongInfo?
    @State private var loadedLyrics: [LyricLine] = []
    @State private var showLyricsView = false
    @State private var playlistIndex: Int = -1  // 当前歌曲在播放列表中的索引
    @State private var isSwitchingSong = false   // 防止重复切换

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 顶部：连接状态（Mac + Windows）
                ConnectionView()
                    .environmentObject(client)
                    .environmentObject(wsClient)
                    .padding(.horizontal)
                    .padding(.top, 8)

                // 搜索页面
                SongSearchView(
                    selectedSong: $selectedSong,
                    loadedLyrics: $loadedLyrics,
                    showLyricsView: $showLyricsView,
                    playlistIndex: $playlistIndex
                )
                .environmentObject(searchService)
                .environmentObject(client)
                .environmentObject(wsClient)
            }
            .navigationDestination(isPresented: $showLyricsView) {
                if let song = selectedSong {
                    SingerLyricsView(
                        song: song,
                        lyrics: $loadedLyrics,
                        hasPrevSong: isLibraryPlaylist && playlistIndex > 0,
                        hasNextSong: isLibraryPlaylist && playlistIndex < searchService.searchResults.count - 1,
                        onPrevSong: { switchSong(offset: -1) },
                        onNextSong: { switchSong(offset: 1) }
                    )
                        .environmentObject(client)
                        .environmentObject(wsClient)
                        .navigationBarBackButtonHidden(false)
                        .toolbar {
                            ToolbarItem(placement: .principal) {
                                VStack(spacing: 1) {
                                    Text(song.title)
                                        .font(.caption.weight(.semibold))
                                    Text(song.artist)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                }
            }
        }
        .preferredColorScheme(.dark) // 舞台上用深色模式
    }

    /// 当前是否从民谣棠歌词库播放（有播放列表）
    private var isLibraryPlaylist: Bool {
        playlistIndex >= 0 && searchService.selectedSource == .library
    }

    /// 切换到上一首或下一首
    private func switchSong(offset: Int) {
        let newIndex = playlistIndex + offset
        let results = searchService.searchResults
        guard newIndex >= 0 && newIndex < results.count else { return }
        guard !isSwitchingSong else { return }

        isSwitchingSong = true
        let result = results[newIndex]

        Task {
            if let lyrics = await searchService.fetchLyrics(result: result) {
                await MainActor.run {
                    let song = SongInfo(title: result.title, artist: result.artist, album: result.album, duration: nil, language: result.language)
                    self.selectedSong = song
                    self.loadedLyrics = lyrics
                    self.playlistIndex = newIndex
                    // 通过 PlaybackManager 加载新歌曲（会重置进度并自动播放）
                    PlaybackManager.shared.loadSong(song: song, lyrics: lyrics, autoPlay: true)
                    // 发送到Mac
                    self.client.sendSongLoaded(song: song, lyrics: lyrics)
                    self.isSwitchingSong = false
                }
            } else {
                await MainActor.run {
                    self.isSwitchingSong = false
                }
            }
        }
    }
}
