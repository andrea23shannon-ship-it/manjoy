// MainControlView.swift
// Mac端 - 主控制界面
// 左侧：连接状态+歌词预览  右侧：样式编辑器

import SwiftUI
import CoreAudio

// MARK: - macOS 11 兼容性扩展
struct CompatibleProminentButtonStyle: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 12.0, *) {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor))
                .foregroundColor(.white)
        }
    }
}

struct CompatibleBorderedButtonStyle: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 12.0, *) {
            content.buttonStyle(.bordered)
        } else {
            content.buttonStyle(.plain)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.5)))
        }
    }
}

extension View {
    func compatibleButtonStyle() -> some View {
        modifier(CompatibleProminentButtonStyle())
    }
    func compatibleBorderedStyle() -> some View {
        modifier(CompatibleBorderedButtonStyle())
    }
}

struct MainControlView: View {
    private enum PanelSelection: Hashable {
        case projection(ScreenManager.ScreenID)
        case lyrics
        case aiDebug
        case logs
    }

    @EnvironmentObject var appState: AppState
    @EnvironmentObject var server: MultipeerServer
    @EnvironmentObject var screenManager: ScreenManager
    @EnvironmentObject var apiConfigManager: APIConfigManager
    @State private var selectedPanel: PanelSelection = .projection(0)
    @State private var showStyleEditor = false
    @State private var showStandbyManager = false
    @State private var showSettings = false
    @State private var showScreenMappingEditor = false

    var body: some View {
        // 主界面全宽布局
        leftPanel
            .frame(minWidth: 500)
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    // 连接状态
                    HStack(spacing: 6) {
                        Circle()
                            .fill(server.connectedPeers.isEmpty ? Color.red : Color.green)
                            .frame(width: 8, height: 8)
                        Text(server.connectedPeers.isEmpty ? "未连接" : "\(server.connectedPeers.count)台设备")
                            .font(.caption)
                    }

                    Divider()

                    // 投影控制按钮
                    projectionButton

                    Divider()

                    // 歌词显示设置入口
                    Button(action: { showStyleEditor = true }) {
                        Label("歌词显示设置", systemImage: "paintbrush")
                    }
                    .help("打开歌词样式设置")

                    Divider()

                    // 设置入口
                    Button(action: { showSettings = true }) {
                        Label("设置", systemImage: "gearshape")
                    }
                    .help("打开设置")
                }
            }
            .sheet(isPresented: $showStyleEditor) {
                StyleEditorSheet()
                    .environmentObject(appState)
            }
            .sheet(isPresented: $showStandbyManager) {
                StandbyImageSheet()
                    .environmentObject(appState)
            }
            .sheet(isPresented: $showSettings) {
                SettingsSheet()
                    .environmentObject(apiConfigManager)
                    .environmentObject(server)
                    .environmentObject(appState)
                    .environmentObject(screenManager)
            }
            .sheet(isPresented: $showScreenMappingEditor) {
                ScreenMappingEditorSheet()
                    .environmentObject(appState)
                    .environmentObject(screenManager)
            }
            .onAppear {
                synchronizePreviewSelection(with: screenManager.externalScreens)
            }
            .onReceive(screenManager.$externalScreens) { screens in
                synchronizePreviewSelection(with: screens)
            }
    }

    // MARK: - 投影按钮
    @ViewBuilder
    private var projectionButton: some View {
        if screenManager.hasExternalScreen {
            // 有外接屏幕
            if screenManager.isProjecting {
                Button(action: { screenManager.stopProjectionManually() }) {
                    Label("停止全部投影", systemImage: "rectangle.on.rectangle.slash")
                }
                .help("停止所有外接屏幕上的歌词画面")
                .accentColor(.red)
            } else {
                Button(action: { screenManager.startProjection(appState: appState) }) {
                    Label("开始全部投影", systemImage: "rectangle.on.rectangle")
                }
                .help("在所有外接屏幕上显示歌词画面")
                .accentColor(.blue)
            }
        } else {
            // 无外接屏幕
            Button(action: {}) {
                Label("无外接屏", systemImage: "display.trianglebadge.exclamationmark")
            }
            .disabled(true)
            .help("连接投影仪或 LED 屏幕后可开始投影")
        }
    }

    // MARK: - 左侧面板
    private var leftPanel: some View {
        VStack(spacing: 0) {
            // 顶部：连接状态卡片
            connectionCard
                .padding()

            // 外接屏幕状态卡片
            projectorCard
                .padding(.horizontal)
                .padding(.bottom, 8)

            // 歌词显示设置入口按钮
            Button(action: { showStyleEditor = true }) {
                HStack {
                    Image(systemName: "paintbrush")
                        .font(.title3)
                        .foregroundColor(.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("歌词显示设置")
                            .font(.subheadline.weight(.medium))
                        Text("字体、颜色、动画、主题")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            .padding(.bottom, 8)

            // 待机图片管理入口按钮
            Button(action: { showStandbyManager = true }) {
                HStack {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.title3)
                        .foregroundColor(.purple)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("待机图片管理")
                            .font(.subheadline.weight(.medium))
                        Text("\(appState.standbyGroups.count)个分组 · 延迟\(Int(appState.standbyDelay))秒")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if let group = appState.activeStandbyGroup {
                        Text(group.name)
                            .font(.caption2)
                            .foregroundColor(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.green.opacity(0.1)))
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            .padding(.bottom, 8)

            // AI语音校准面板
            aiCalibrationCard
                .padding(.horizontal)
                .padding(.bottom, 8)

            Divider()

            // Tab切换
            Picker("", selection: $selectedPanel) {
                if screenManager.externalScreens.isEmpty {
                    Text("投影预览")
                        .tag(PanelSelection.projection(0))
                } else {
                    ForEach(screenManager.externalScreens, id: \.self) { screen in
                        let identifier = screenManager.screenID(for: screen)
                        Text("\(screen.localizedName)预览")
                            .tag(PanelSelection.projection(identifier))
                    }
                }
                Text("歌词列表").tag(PanelSelection.lyrics)
                Text("AI调试").tag(PanelSelection.aiDebug)
                Text("日志").tag(PanelSelection.logs)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)

            // 内容
            switch selectedPanel {
            case .projection(let screenID):
                projectionPreviewPanel(for: screenID)
            case .lyrics:
                lyricsListPanel
            case .aiDebug:
                aiDebugPanel
            case .logs:
                logPanel
            }
        }
    }

    // MARK: - 连接状态卡片
    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: server.connectedPeers.isEmpty
                    ? "wifi.slash" : "wifi")
                    .foregroundColor(server.connectedPeers.isEmpty ? .red : .green)
                    .font(.title2)

                VStack(alignment: .leading, spacing: 2) {
                    Text(server.statusMessage)
                        .font(.headline)
                    if let song = appState.currentSong {
                        Text("\(song.title) - \(song.artist)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                // 广播控制
                Button(server.isAdvertising ? "停止广播" : "开始广播") {
                    if server.isAdvertising {
                        server.stopAdvertising()
                    } else {
                        server.startAdvertising()
                    }
                }
                .compatibleButtonStyle()
                .accentColor(server.isAdvertising ? .red : .blue)
            }

            // 播放状态
            if appState.currentSong != nil {
                HStack {
                    Image(systemName: appState.isPlaying ? "play.fill" : "pause.fill")
                        .foregroundColor(appState.isPlaying ? .green : .yellow)
                    Text(formatTime(appState.currentTime))
                        .font(.system(.caption, design: .monospaced))
                    if let duration = appState.currentSong?.duration {
                        Text("/ \(formatTime(duration))")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Text("第 \(max(0, appState.currentLineIndex + 1)) / \(appState.lyrics.count) 行")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.05)))
    }

    // MARK: - 外接屏幕状态卡片
    private var projectorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: screenManager.hasExternalScreen ? "display.2" : "display.trianglebadge.exclamationmark")
                    .foregroundColor(screenManager.hasExternalScreen ? .green : .orange)
                    .font(.title3)

                VStack(alignment: .leading, spacing: 2) {
                    if screenManager.hasExternalScreen {
                        Text("检测到 \(screenManager.externalScreens.count) 块外接屏")
                            .font(.subheadline.weight(.medium))
                        Text("投影仪与 LED 屏将分别输出，并各自保存画面映射")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        Text("未检测到外接屏幕")
                            .font(.subheadline.weight(.medium))
                        Text("连接投影仪或 LED 屏后会自动识别")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                if screenManager.hasExternalScreen {
                    Button(action: { showScreenMappingEditor = true }) {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .compatibleBorderedStyle()
                    .help("设置每块外接屏的输出范围与 LED 分组")

                    Button(action: {
                        screenManager.toggleProjection(appState: appState)
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: screenManager.isProjecting ? "stop.fill" : "play.fill")
                            Text(screenManager.isProjecting ? "停止全部" : "开始全部")
                        }
                    }
                    .compatibleButtonStyle()
                    .accentColor(screenManager.isProjecting ? .red : .green)
                }
            }

            if screenManager.hasExternalScreen {
                VStack(spacing: 5) {
                    ForEach(screenManager.externalScreens, id: \.self) { screen in
                        let identifier = screenManager.screenID(for: screen)
                        let profile = screenManager.profile(for: identifier)
                        let pixelSize = screenManager.pixelSize(for: screen)

                        HStack(spacing: 8) {
                            Circle()
                                .fill(
                                    screenManager.isProjecting(on: identifier)
                                        ? Color.green
                                        : Color.secondary.opacity(0.45)
                                )
                                .frame(width: 7, height: 7)
                            Text(screen.localizedName)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Text("\(Int(pixelSize.width))×\(Int(pixelSize.height))")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(profile.name)
                                .font(.caption2)
                                .foregroundColor(profile.isMappingEnabled ? .blue : .secondary)
                                .lineLimit(1)
                            Text(
                                screenManager.isProjecting(on: identifier)
                                    ? "投影中"
                                    : "未投影"
                            )
                            .font(.caption2)
                            .foregroundColor(
                                screenManager.isProjecting(on: identifier)
                                    ? .green
                                    : .secondary
                            )
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color.black.opacity(0.035))
                        )
                    }
                }
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.05)))
    }

    // MARK: - 多屏实时预览
    private func projectionPreviewPanel(
        for screenID: ScreenManager.ScreenID
    ) -> some View {
        GeometryReader { geometry in
            if let screen = screenManager.screen(for: screenID) {
                let profile = screenManager.profile(for: screenID)
                let aspectRatio = max(0.1, screen.frame.width / max(1, screen.frame.height))
                let fittedWidth = min(
                    geometry.size.width,
                    geometry.size.height * aspectRatio
                )
                let fittedHeight = fittedWidth / aspectRatio

                ZStack {
                    Color.black

                    if let physicalCanvasSize = profile.previewPhysicalCanvasSize {
                        MappedProjectionPhysicalPreviewView(
                            screenID: screenID,
                            physicalCanvasSize: physicalCanvasSize
                        )
                        .environmentObject(appState)
                        .environmentObject(screenManager)
                    } else {
                        MappedProjectionOutputView(
                            screenID: screenID,
                            showsMappingGuides: profile.isMappingEnabled,
                            honorsCalibrationMode: false,
                            compactBackgroundEffects: true
                        )
                        .environmentObject(appState)
                        .environmentObject(screenManager)
                        .frame(width: fittedWidth, height: fittedHeight)
                    }
                }
                .frame(
                    width: geometry.size.width,
                    height: geometry.size.height
                )
                .clipped()
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "display.trianglebadge.exclamationmark")
                        .font(.system(size: 38))
                        .foregroundColor(.secondary.opacity(0.7))
                    Text("暂无外接屏幕")
                        .font(.headline)
                    Text("连接投影仪或 LED 屏后，这里会自动增加对应预览")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.black)
    }

    private func synchronizePreviewSelection(with screens: [NSScreen]) {
        guard case .projection(let selectedScreenID) = selectedPanel else {
            return
        }

        let availableScreenIDs = screens.map(screenManager.screenID(for:))
        guard !availableScreenIDs.contains(selectedScreenID) else { return }
        selectedPanel = .projection(availableScreenIDs.first ?? 0)
    }

    // MARK: - 歌词列表
    private var lyricsListPanel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: appState.style.alignment.horizontal, spacing: 8) {
                    if appState.lyrics.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "music.note.list")
                                .font(.system(size: 40))
                                .foregroundColor(.secondary.opacity(0.5))
                            Text("等待手机发送歌词...")
                                .foregroundColor(.secondary)
                        }
                        .padding(.top, 60)
                    } else {
                        ForEach(Array(appState.lyrics.enumerated()), id: \.element.id) { index, line in
                            HStack(spacing: 8) {
                                Text(formatTime(line.time))
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .frame(width: 45)

                                Text(line.text)
                                    .font(.body)
                                    .foregroundColor(
                                        index == appState.currentLineIndex ? appState.style.currentLineColor.color :
                                        index < appState.currentLineIndex ? .secondary :
                                        .primary
                                    )
                                    .fontWeight(index == appState.currentLineIndex ? .bold : .regular)

                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(
                                index == appState.currentLineIndex
                                    ? RoundedRectangle(cornerRadius: 6).fill(appState.style.currentLineColor.color.opacity(0.1))
                                    : nil
                            )
                            .id(line.id)
                        }
                    }
                }
                .padding()
            }
            .onChange(of: appState.currentLineIndex, perform: { newIdx in
                guard newIdx >= 0 && newIdx < appState.lyrics.count else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(appState.lyrics[newIdx].id, anchor: .center)
                }
            })
        }
    }

    // MARK: - 日志面板
    private var logPanel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(appState.logs) { log in
                        HStack(alignment: .top, spacing: 8) {
                            Text(log.timeString)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(.secondary)
                            Text(log.message)
                                .font(.caption)
                        }
                        .id(log.id)
                    }
                }
                .padding()
            }
            .onChange(of: appState.logs.count, perform: { _ in
                if let last = appState.logs.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            })
        }
    }

    // MARK: - API 配置管理卡片
    private var apiConfigCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .foregroundColor(Color(red: 0.0, green: 0.5, blue: 0.5))
                    .font(.title3)

                VStack(alignment: .leading, spacing: 2) {
                    Text("API 接口管理")
                        .font(.subheadline.weight(.medium))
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

                Spacer()

                // 检测按钮
                Button(action: {
                    Task { await apiConfigManager.checkAllAPIs() }
                }) {
                    if apiConfigManager.isChecking {
                        ProgressView()
                            .scaleEffect(0.7)
                    } else {
                        Label("检测", systemImage: "stethoscope")
                    }
                }
                .disabled(apiConfigManager.isChecking)
                .compatibleBorderedStyle()
                .controlSize(.small)

                // 推送按钮
                Button(action: {
                    apiConfigManager.pushConfigToPhone()
                }) {
                    if apiConfigManager.isPushing {
                        ProgressView()
                            .scaleEffect(0.7)
                    } else {
                        Label("推送到手机", systemImage: "iphone.and.arrow.forward")
                    }
                }
                .disabled(server.connectedPeers.isEmpty || apiConfigManager.isPushing || apiConfigManager.configJSON.isEmpty)
                .compatibleButtonStyle()
                .accentColor(Color(red: 0.0, green: 0.5, blue: 0.5))
                .controlSize(.small)
            }

            // 健康检测结果（仅在检测过后显示）
            if apiConfigManager.lastCheckTime != nil {
                VStack(spacing: 4) {
                    HStack(spacing: 12) {
                        apiStatusDot("QQ搜索", status: apiConfigManager.qqMusicSearchOK)
                        apiStatusDot("QQ歌词", status: apiConfigManager.qqMusicLyricsOK)
                        apiStatusDot("网易搜索", status: apiConfigManager.neteaseSearchOK)
                        apiStatusDot("网易歌词", status: apiConfigManager.neteaseLyricsOK)
                        apiStatusDot("歌词库搜索", status: apiConfigManager.kugouSearchOK)
                        apiStatusDot("歌词库歌词", status: apiConfigManager.kugouLyricsOK)
                    }

                    if let time = apiConfigManager.lastCheckTime {
                        Text("最近检测: \(formatCheckTime(time))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.05)))
    }

    @ViewBuilder
    private func apiStatusDot(_ name: String, status: Bool?) -> some View {
        HStack(spacing: 3) {
            Circle()
                .fill(status == nil ? Color.gray : (status! ? Color.green : Color.red))
                .frame(width: 6, height: 6)
            Text(name)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    // MARK: - AI语音校准卡片
    private var aiCalibrationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: appState.aiModeEnabled ? "waveform.circle.fill" : "waveform.circle")
                    .foregroundColor(appState.aiModeEnabled ? .green : .secondary)
                    .font(.title3)

                VStack(alignment: .leading, spacing: 2) {
                    Text("AI语音校准")
                        .font(.subheadline.weight(.medium))
                    if appState.aiModeEnabled {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(appState.voiceCalibration.isConnected ? Color.green : Color.orange)
                                .frame(width: 6, height: 6)
                            Text(appState.voiceCalibration.statusMessage)
                                .font(.caption)
                                .foregroundColor(.secondary)
                            if appState.lyricsMatcher.calibrationCount > 0 {
                                Text("· 已校准\(appState.lyricsMatcher.calibrationCount)次")
                                    .font(.caption)
                                    .foregroundColor(.green)
                            }
                        }
                    } else {
                        Text("调音台人声 → AI自动跟踪歌词位置")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                // AI模式开关
                Button(action: { appState.toggleAIMode() }) {
                    Text(appState.aiModeEnabled ? "关闭" : "开启")
                }
                .compatibleButtonStyle()
                .accentColor(appState.aiModeEnabled ? .red : .green)
                .controlSize(.small)
            }

            // 启用时显示：音频设备选择 + 识别文本
            if appState.aiModeEnabled {
                // 音频输入设备选择
                HStack(spacing: 8) {
                    Text("输入设备:")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if #available(macOS 12.0, *) {
                        Picker("", selection: $appState.voiceCalibration.selectedInputDeviceID) {
                            Text("选择设备").tag(nil as AudioDeviceID?)
                            ForEach(appState.voiceCalibration.availableInputDevices) { device in
                                Text(device.name).tag(device.id as AudioDeviceID?)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 200)
                    }

                    Button(action: { appState.voiceCalibration.refreshInputDevices() }) {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                }

                // 实时识别文本
                if !appState.voiceCalibration.recognizedText.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "text.bubble")
                            .font(.caption)
                            .foregroundColor(.blue)
                        Text(appState.voiceCalibration.recognizedText)
                            .font(.caption)
                            .foregroundColor(.primary)
                            .lineLimit(2)
                    }
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.blue.opacity(0.08)))
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(appState.aiModeEnabled ? Color.green.opacity(0.05) : Color.black.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(appState.aiModeEnabled ? Color.green.opacity(0.3) : Color.clear, lineWidth: 1)
        )
    }

    // MARK: - AI调试面板
    private var aiDebugPanel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 状态总览
                    GroupBox(label: Text("状态")) {
                        VStack(alignment: .leading, spacing: 6) {
                            statusRow("AI模式", value: appState.aiModeEnabled ? "开启" : "关闭",
                                     color: appState.aiModeEnabled ? .green : .secondary)
                            statusRow("监听状态", value: appState.voiceCalibration.isListening ? "监听中" : "未监听",
                                     color: appState.voiceCalibration.isListening ? .green : .secondary)
                            statusRow("DashScope", value: appState.voiceCalibration.isConnected ? "已连接" : "未连接",
                                     color: appState.voiceCalibration.isConnected ? .green : .red)
                            statusRow("校准次数", value: "\(appState.lyricsMatcher.calibrationCount)", color: .blue)
                            statusRow("当前行", value: appState.currentLineIndex >= 0 ? "第\(appState.currentLineIndex + 1)行" : "-", color: .primary)
                        }
                    }

                    // 最近识别
                    GroupBox(label: Text("实时识别")) {
                        if appState.voiceCalibration.recognizedText.isEmpty {
                            Text("等待语音输入...")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            Text(appState.voiceCalibration.recognizedText)
                                .font(.body)
                                .foregroundColor(.primary)
                        }
                    }

                    // 最近校准记录
                    GroupBox(label: Text("校准记录")) {
                        if appState.lyricsMatcher.matchHistory.isEmpty {
                            Text("暂无校准记录")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(appState.lyricsMatcher.matchHistory.suffix(10).reversed(), id: \.time) { record in
                                    HStack(spacing: 8) {
                                        Text("→ 第\(record.matchedLine + 1)行")
                                            .font(.caption.weight(.medium))
                                            .foregroundColor(.green)
                                        Text("\(String(format: "%.0f%%", record.confidence * 100))")
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(.blue)
                                        Text(record.text.prefix(20) + (record.text.count > 20 ? "..." : ""))
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                    }

                    // 调试日志
                    GroupBox(label: Text("调试日志")) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(appState.voiceCalibration.debugMessages.suffix(30).enumerated()), id: \.offset) { _, msg in
                                Text(msg)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .id(msg)
                            }
                        }
                    }
                }
                .padding()
            }
        }
    }

    @ViewBuilder
    private func statusRow(_ label: String, value: String, color: Color) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
                .frame(width: 80, alignment: .leading)
            Text(value)
                .font(.caption.weight(.medium))
                .foregroundColor(color)
        }
    }

    // MARK: - 辅助
    private func formatTime(_ seconds: Double) -> String {
        let mins = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", mins, secs)
    }

    private func formatCheckTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
}
