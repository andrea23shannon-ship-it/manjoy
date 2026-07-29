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
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var server: MultipeerServer
    @EnvironmentObject var screenManager: ScreenManager
    @EnvironmentObject var apiConfigManager: APIConfigManager
    @State private var selectedTab = 0
    @State private var showStyleEditor = false
    @State private var showStandbyManager = false
    @State private var showSettings = false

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
    }

    // MARK: - 投影按钮
    @ViewBuilder
    private var projectionButton: some View {
        if screenManager.hasExternalScreen {
            // 有外接屏幕
            if screenManager.isProjecting {
                Button(action: { screenManager.stopProjectionManually() }) {
                    Label("停止投影", systemImage: "rectangle.on.rectangle.slash")
                }
                .help("停止在投影仪上显示歌词")
                .accentColor(.red)
            } else {
                Button(action: { screenManager.startProjection(appState: appState) }) {
                    Label("开始投影", systemImage: "rectangle.on.rectangle")
                }
                .help("在投影仪上全屏显示歌词")
                .accentColor(.blue)
            }
        } else {
            // 无外接屏幕
            Button(action: {}) {
                Label("无投影仪", systemImage: "display.trianglebadge.exclamationmark")
            }
            .disabled(true)
            .help("请连接投影仪（外接屏幕）后再投影")
        }
    }

    // MARK: - 左侧面板
    private var leftPanel: some View {
        VStack(spacing: 0) {
            // 顶部：连接状态卡片
            connectionCard
                .padding()

            // 投影仪状态卡片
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
            Picker("", selection: $selectedTab) {
                Text("投影预览").tag(0)
                Text("歌词列表").tag(1)
                Text("AI调试").tag(3)
                Text("日志").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)

            // 内容
            if selectedTab == 0 {
                projectionPreviewPanel
            } else if selectedTab == 1 {
                lyricsListPanel
            } else if selectedTab == 3 {
                aiDebugPanel
            } else {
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

    // MARK: - 投影仪状态卡片
    private var projectorCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: screenManager.hasExternalScreen ? "display.2" : "display.trianglebadge.exclamationmark")
                    .foregroundColor(screenManager.hasExternalScreen ? .green : .orange)
                    .font(.title3)

                VStack(alignment: .leading, spacing: 2) {
                    if screenManager.hasExternalScreen {
                        Text("检测到投影仪")
                            .font(.subheadline.weight(.medium))
                        // 如果有多个外接屏幕，显示选择器
                        if screenManager.externalScreens.count > 1 {
                            Picker("目标屏幕", selection: $screenManager.selectedScreenIndex) {
                                ForEach(0..<screenManager.externalScreens.count, id: \.self) { i in
                                    Text(screenManager.screenDescription(screenManager.externalScreens[i]))
                                        .tag(i)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                        } else if let screen = screenManager.targetScreen {
                            Text(screenManager.screenDescription(screen))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    } else {
                        Text("未检测到投影仪")
                            .font(.subheadline.weight(.medium))
                        Text("请通过HDMI连接投影仪")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                // 投影开关按钮
                if screenManager.hasExternalScreen {
                    Button(action: {
                        screenManager.toggleProjection(appState: appState)
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: screenManager.isProjecting ? "stop.fill" : "play.fill")
                            Text(screenManager.isProjecting ? "停止投影" : "开始投影")
                        }
                    }
                    .compatibleButtonStyle()
                    .accentColor(screenManager.isProjecting ? .red : .green)
                }
            }

            // 投影状态指示
            if screenManager.isProjecting {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                    Text("正在投影中...")
                        .font(.caption)
                        .foregroundColor(.green)
                }
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.05)))
    }

    // MARK: - 投影预览（与投影仪画面完全同步）
    private var projectionPreviewPanel: some View {
        VStack(spacing: 0) {
            // 预览标签 + 缩放选择
            HStack(spacing: 8) {
                Circle()
                    .fill(screenManager.isProjecting ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)
                Text(screenManager.isProjecting ? "投影中 - 实时预览" : "预览 - 未投影")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Spacer()

                if let screen = screenManager.targetScreen {
                    Text("\(Int(screen.frame.width))x\(Int(screen.frame.height))")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                // 缩放比例按钮组
                HStack(spacing: 2) {
                    ForEach([1.0, 0.7, 0.5, 0.3], id: \.self) { scale in
                        Button("\(Int(scale * 100))%") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                screenManager.previewScale = scale
                            }
                        }
                        .font(.caption2.weight(screenManager.previewScale == scale ? .bold : .regular))
                        .foregroundColor(screenManager.previewScale == scale ? .white : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(screenManager.previewScale == scale ? Color.accentColor : Color.clear)
                        )
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            // 投影画面预览
            // 核心原理：按投影仪的实际分辨率渲染内容，再等比缩小到预览区域
            // 这样文字换行、布局和投影仪完全一致
            GeometryReader { geo in
                let viewportScale = screenManager.previewScale

                // 投影仪实际分辨率（渲染基准）
                let projW: CGFloat = screenManager.targetScreen?.frame.width ?? 1280
                let projH: CGFloat = screenManager.targetScreen?.frame.height ?? 720

                // 微调后的渲染尺寸
                let renderW = max(200, projW + screenManager.previewWidthAdjust)
                let renderH = max(120, projH + screenManager.previewHeightAdjust)

                // 可用的预览视口 = 区域 × 缩放
                let viewportW = geo.size.width * viewportScale
                let viewportH = geo.size.height * viewportScale

                // 把渲染内容等比缩到视口内
                let downScale = min(viewportW / renderW, viewportH / renderH)

                LyricsProjectionView()
                    .environmentObject(appState)
                    .frame(width: renderW, height: renderH)
                    .scaleEffect(downScale, anchor: .center)
                    .frame(width: renderW * downScale, height: renderH * downScale)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            .clipped()

            Divider()
                .padding(.top, 2)

            // 渲染尺寸微调（基于投影仪分辨率微调）
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Text("宽")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .frame(width: 16, alignment: .trailing)
                    Slider(value: $screenManager.previewWidthAdjust, in: -400...400, step: 5)
                    Text("\(Int(screenManager.targetScreen?.frame.width ?? 1280) + Int(screenManager.previewWidthAdjust))")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }

                HStack(spacing: 6) {
                    Text("高")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .frame(width: 16, alignment: .trailing)
                    Slider(value: $screenManager.previewHeightAdjust, in: -400...400, step: 5)
                    Text("\(Int(screenManager.targetScreen?.frame.height ?? 720) + Int(screenManager.previewHeightAdjust))")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }

                HStack(spacing: 12) {
                    Spacer()
                    Button("重置") {
                        screenManager.previewWidthAdjust = 0
                        screenManager.previewHeightAdjust = 0
                    }
                    .font(.caption2)
                    .buttonStyle(.borderless)
                    .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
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
