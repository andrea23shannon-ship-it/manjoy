// AppState.swift
// Mac端全局状态

import SwiftUI
import Combine

class AppState: ObservableObject {
    // 连接状态
    @Published var isPhoneConnected = false
    @Published var connectedDeviceName: String = ""

    // 当前歌曲
    @Published var currentSong: SongInfo? {
        didSet {
            guard currentSong != nil, style.backgroundAnimation == .random else { return }
            selectRandomBackgroundAnimation()
        }
    }
    @Published var lyrics: [LyricLine] = []
    @Published var currentLineIndex: Int = -1

    // ═══ 高频更新属性：不用 @Published，避免每秒数十次触发全局视图重绘 ═══
    // 这两个值由 iOS 端高频同步（每秒5-10次），如果用 @Published 会导致
    // 所有订阅 AppState 的视图（投影、控制台、日志面板等）全部重算body，
    // 4小时后产生数十万次不必要的视图diff，是长时间卡顿的首要元凶。
    // 需要监听这些值的视图应使用专门的 lineProgressPublisher。
    var currentTime: Double = 0
    var lineProgress: Double = 0  // 行内进度 0~1（手机端实时同步，用于逐字动画）

    /// 专用发布者：仅在 lineProgress 变化时通知订阅者（仅 randomSize 模式需要）
    let lineProgressPublisher = PassthroughSubject<Double, Never>()

    @Published var isPlaying: Bool = false {
        didSet {
            if isPlaying != oldValue {
                handlePlayingStateChanged(isPlaying)
            }
        }
    }

    // 歌词样式
    @Published var style: LyricsStyle = LyricsStyle() {
        didSet {
            saveStyle()
            if style.backgroundAnimation == .random,
               oldValue.backgroundAnimation != .random {
                selectRandomBackgroundAnimation()
            }
        }
    }
    @Published private(set) var activeRandomBackgroundAnimation:
        LyricsStyle.BackgroundAnimationType = .starrySky

    // 投影状态
    @Published var isProjecting: Bool = false

    // 待机图片分组
    @Published var standbyGroups: [StandbyImageGroup] = []
    @Published var selectedGroupId: UUID? = nil       // UI上当前选中编辑的组
    @Published var standbyDelay: Double = 10          // 暂停/播完后延迟显示（秒）
    @Published var currentStandbyIndex: Int = 0
    @Published var standbyReady: Bool = false          // 延迟结束，可以显示待机图片
    private var standbyTimer: Timer?
    private var standbyDelayTimer: Timer?
    private var songEndCheckTimer: Timer?              // 歌曲结束检测定时器
    private var timeScheduleTimer: Timer?              // 定时检测当前时间匹配的分组
    private var lastActiveGroupId: UUID?               // 上次活跃的分组ID，用于检测切换
    private var lastPlaybackUpdateTime: Date = Date()  // 上次收到播放同步的时间

    // Mac端独立计时器（当iOS同步消息中断时自动接管歌词推进）
    private var independentTimer: Timer?
    private var isIndependentMode: Bool = false  // 是否正在独立推进模式

    // MARK: - AI语音校准
    @Published var aiModeEnabled: Bool = false
    var voiceCalibration = VoiceCalibrationService()
    var lyricsMatcher = LyricsMatcher()

    /// MultipeerServer 引用（用于向 iPhone 发送校准指令）
    weak var multipeerServer: MultipeerServer?

    /// ScreenManager 引用（用于开放麦看板投影切换）
    weak var screenManager: ScreenManager?

    /// 开放麦排麦看板数据（来自 OpenMic App）
    @Published var openMicBoard: OpenMicQueuePayload?

    // 日志（限制最大条数，避免长时间运行后内存增长）
    @Published var logs: [LogEntry] = []
    private var logCounter: Int = 0  // 用自增ID代替UUID，减少内存分配

    /// 当前时间匹配的活跃分组（根据时间范围筛选）
    /// 优先级：时间范围匹配 > 全天分组 > 空闲时段分组
    var activeStandbyGroup: StandbyImageGroup? {
        let now = Date()
        let calendar = Calendar.current
        let nowMinutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)

        // 1. 找到当前时间范围内且启用的组（排除空闲分组）
        for group in standbyGroups where group.enabled && !group.imagePaths.isEmpty && !group.isIdle {
            let startMin = group.startHour * 60 + group.startMinute
            let endMin = group.endHour * 60 + group.endMinute

            // 跳过全天组，后面单独处理
            if startMin == endMin { continue }

            if startMin <= endMin {
                // 正常范围，如 09:00 - 18:00
                if nowMinutes >= startMin && nowMinutes < endMin { return group }
            } else {
                // 跨午夜，如 22:00 - 06:00
                if nowMinutes >= startMin || nowMinutes < endMin { return group }
            }
        }

        // 2. 如果没有匹配时间范围的，检查是否有"全天"组（start == end 且非空闲）
        for group in standbyGroups where group.enabled && !group.imagePaths.isEmpty && !group.isIdle {
            let startMin = group.startHour * 60 + group.startMinute
            let endMin = group.endHour * 60 + group.endMinute
            if startMin == endMin { return group }
        }

        // 3. 最后 fallback 到空闲时段分组
        for group in standbyGroups where group.enabled && !group.imagePaths.isEmpty && group.isIdle {
            return group
        }

        return nil
    }

    /// 当前活跃组的图片路径
    var activeStandbyImagePaths: [String] {
        activeStandbyGroup?.imagePaths ?? []
    }

    /// 是否应该显示待机图片
    var shouldShowStandby: Bool {
        !isPlaying && !activeStandbyImagePaths.isEmpty && standbyReady
    }

    init() {
        loadStyle()
        loadStandbyGroups()
        startTimeScheduleCheck()
        setupVoiceCalibration()
    }

    deinit {
        standbyTimer?.invalidate()
        standbyDelayTimer?.invalidate()
        songEndCheckTimer?.invalidate()
        timeScheduleTimer?.invalidate()
        independentTimer?.invalidate()
    }

    // MARK: - 样式持久化
    private func saveStyle() {
        if let data = try? JSONEncoder().encode(style) {
            UserDefaults.standard.set(data, forKey: "lyricsStyle")
        }
    }

    private func loadStyle() {
        if let data = UserDefaults.standard.data(forKey: "lyricsStyle"),
           let saved = try? JSONDecoder().decode(LyricsStyle.self, from: data) {
            style = saved
        }
    }

    var effectiveBackgroundAnimation: LyricsStyle.BackgroundAnimationType {
        style.backgroundAnimation == .random
            ? activeRandomBackgroundAnimation
            : style.backgroundAnimation
    }

    private func selectRandomBackgroundAnimation() {
        activeRandomBackgroundAnimation = .randomConcrete(
            excluding: activeRandomBackgroundAnimation
        )
    }

    // MARK: - 待机图片分组管理

    func addStandbyGroup(name: String = "新分组") {
        let group = StandbyImageGroup(name: name)
        standbyGroups.append(group)
        selectedGroupId = group.id
        saveStandbyGroups()
    }

    func addIdleGroup() {
        // 只允许存在一个空闲时段分组
        guard !standbyGroups.contains(where: { $0.isIdle }) else { return }
        var group = StandbyImageGroup(name: "空闲时段")
        group.isIdle = true
        standbyGroups.append(group)
        selectedGroupId = group.id
        saveStandbyGroups()
    }

    /// 是否已存在空闲时段分组
    var hasIdleGroup: Bool {
        standbyGroups.contains(where: { $0.isIdle })
    }

    func removeStandbyGroup(id: UUID) {
        standbyGroups.removeAll { $0.id == id }
        if selectedGroupId == id {
            selectedGroupId = standbyGroups.first?.id
        }
        saveStandbyGroups()
    }

    func addImageToGroup(groupId: UUID, path: String) {
        guard let idx = standbyGroups.firstIndex(where: { $0.id == groupId }) else { return }
        standbyGroups[idx].imagePaths.append(path)
        saveStandbyGroups()
    }

    func removeImageFromGroup(groupId: UUID, imageIndex: Int) {
        guard let idx = standbyGroups.firstIndex(where: { $0.id == groupId }) else { return }
        guard imageIndex >= 0 && imageIndex < standbyGroups[idx].imagePaths.count else { return }
        standbyGroups[idx].imagePaths.remove(at: imageIndex)
        if currentStandbyIndex >= standbyGroups[idx].imagePaths.count {
            currentStandbyIndex = 0
        }
        saveStandbyGroups()
    }

    func updateGroupTimeRange(groupId: UUID, startHour: Int, startMinute: Int, endHour: Int, endMinute: Int) {
        guard let idx = standbyGroups.firstIndex(where: { $0.id == groupId }) else { return }
        standbyGroups[idx].startHour = startHour
        standbyGroups[idx].startMinute = startMinute
        standbyGroups[idx].endHour = endHour
        standbyGroups[idx].endMinute = endMinute
        saveStandbyGroups()
        // 时间范围变更后，立即重新检测分组切换
        lastActiveGroupId = activeStandbyGroup?.id
    }

    func updateGroupInterval(groupId: UUID, interval: Double) {
        guard let idx = standbyGroups.firstIndex(where: { $0.id == groupId }) else { return }
        standbyGroups[idx].slideInterval = interval
        saveStandbyGroups()
    }

    func toggleGroupEnabled(groupId: UUID) {
        guard let idx = standbyGroups.firstIndex(where: { $0.id == groupId }) else { return }
        standbyGroups[idx].enabled.toggle()
        saveStandbyGroups()
        // 启用/禁用后立即重新检测分组切换
        lastActiveGroupId = activeStandbyGroup?.id
    }

    func renameGroup(groupId: UUID, name: String) {
        guard let idx = standbyGroups.firstIndex(where: { $0.id == groupId }) else { return }
        standbyGroups[idx].name = name
        saveStandbyGroups()
    }

    private func saveStandbyGroups() {
        if let data = try? JSONEncoder().encode(standbyGroups) {
            UserDefaults.standard.set(data, forKey: "standbyGroups")
        }
        UserDefaults.standard.set(standbyDelay, forKey: "standbyDelay")
    }

    private func loadStandbyGroups() {
        if let data = UserDefaults.standard.data(forKey: "standbyGroups"),
           var groups = try? JSONDecoder().decode([StandbyImageGroup].self, from: data) {
            // 过滤掉不存在的图片
            for i in groups.indices {
                groups[i].imagePaths = groups[i].imagePaths.filter { FileManager.default.fileExists(atPath: $0) }
            }
            standbyGroups = groups
            selectedGroupId = groups.first?.id
        }
        // 只在有保存过值时才覆盖默认值（避免首次启动把10覆盖成0）
        if UserDefaults.standard.object(forKey: "standbyDelay") != nil {
            standbyDelay = UserDefaults.standard.double(forKey: "standbyDelay")
        }
    }

    // MARK: - 播放状态变化处理（由 isPlaying didSet 自动调用）

    private func handlePlayingStateChanged(_ playing: Bool) {
        if playing {
            // 开始播放 → 取消待机，启动歌曲结束检测，启动独立计时器
            cancelStandbyDelay()
            stopStandbySlideshow()
            startSongEndCheck()
            startIndependentTimer()
        } else {
            // 停止/暂停 → 停止独立计时器，触发待机延迟，启动轮播
            stopSongEndCheck()
            stopIndependentTimer()
            triggerStandbyDelay()
            startStandbySlideshow()
        }
    }

    // MARK: - Mac端独立计时器（iOS后台/断连兜底）

    /// 启动独立计时器：每0.1秒检查一次，当iOS同步消息中断1.5秒以上时自动推进歌词
    private func startIndependentTimer() {
        stopIndependentTimer()
        isIndependentMode = false
        independentTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.tickIndependent()
            }
        }
    }

    private func stopIndependentTimer() {
        independentTimer?.invalidate()
        independentTimer = nil
        if isIndependentMode {
            isIndependentMode = false
            addLog("独立推进模式已关闭")
        }
    }

    /// 独立计时器tick：当iOS同步消息停止超过1.5秒时，Mac自主推进歌词时间和行进度
    private func tickIndependent() {
        guard isPlaying && !lyrics.isEmpty else { return }

        let timeSinceLastSync = Date().timeIntervalSince(lastPlaybackUpdateTime)

        // iOS仍在发送同步消息（<1.5秒），不需要独立推进
        if timeSinceLastSync < 1.5 {
            if isIndependentMode {
                isIndependentMode = false
                addLog("iOS同步恢复，退出独立推进模式")
            }
            return
        }

        // iOS同步消息中断，进入独立推进模式
        if !isIndependentMode {
            isIndependentMode = true
            addLog("iOS同步中断，Mac独立推进歌词...")
        }

        // 推进时间（每tick 0.1秒）
        currentTime += 0.1
        updateCurrentLine()

        // 计算行内进度
        if currentLineIndex >= 0 && currentLineIndex < lyrics.count {
            let lineStart = lyrics[currentLineIndex].time
            let lineEnd: Double
            if currentLineIndex + 1 < lyrics.count {
                lineEnd = lyrics[currentLineIndex + 1].time
            } else {
                lineEnd = lineStart + 10.0
            }
            let duration = lineEnd - lineStart
            if duration > 0 {
                let newProgress = min(1.0, max(0, (currentTime - lineStart) / duration))
                if abs(newProgress - lineProgress) > 0.01 {
                    lineProgress = newProgress
                    lineProgressPublisher.send(newProgress)
                }
            }
        }
    }

    /// 暂停/播完后触发待机延迟计时
    func triggerStandbyDelay() {
        standbyDelayTimer?.invalidate()
        standbyDelayTimer = nil
        if standbyDelay <= 0 {
            standbyReady = true
            addLog("待机图片：立即显示")
            return
        }
        standbyReady = false
        addLog("待机图片：\(Int(standbyDelay))秒后显示")
        standbyDelayTimer = Timer.scheduledTimer(withTimeInterval: standbyDelay, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                self?.standbyReady = true
                self?.addLog("待机图片：延迟结束，开始显示")
            }
        }
    }

    /// 播放恢复时取消延迟
    func cancelStandbyDelay() {
        standbyDelayTimer?.invalidate()
        standbyDelayTimer = nil
        standbyReady = false
    }

    func startStandbySlideshow() {
        stopStandbySlideshow()
        guard let group = activeStandbyGroup, group.imagePaths.count > 1 else { return }
        currentStandbyIndex = 0
        standbyTimer = Timer.scheduledTimer(withTimeInterval: group.slideInterval, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            DispatchQueue.main.async {
                let paths = self.activeStandbyImagePaths
                guard paths.count > 1 else { return }
                self.currentStandbyIndex = (self.currentStandbyIndex + 1) % paths.count
            }
        }
    }

    func stopStandbySlideshow() {
        standbyTimer?.invalidate()
        standbyTimer = nil
    }

    // MARK: - 定时分组切换检测
    // 每30秒检查一次当前时间是否匹配到不同的分组，到时间自动切换

    private func startTimeScheduleCheck() {
        // 记录当前活跃分组
        lastActiveGroupId = activeStandbyGroup?.id

        timeScheduleTimer?.invalidate()
        timeScheduleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.checkTimeScheduleSwitch()
            }
        }
    }

    private func checkTimeScheduleSwitch() {
        let currentGroup = activeStandbyGroup
        let currentId = currentGroup?.id

        // 分组没有变化，不需要切换
        if currentId == lastActiveGroupId { return }

        let previousName = lastActiveGroupId.flatMap { id in standbyGroups.first(where: { $0.id == id })?.name }
        lastActiveGroupId = currentId

        if let group = currentGroup {
            addLog("时段切换：\(previousName.map { "「\($0)」→ " } ?? "")「\(group.name)」(\(group.timeRangeString))")

            // 重置轮播索引并重启轮播
            currentStandbyIndex = 0
            if !isPlaying {
                stopStandbySlideshow()
                startStandbySlideshow()

                // 如果待机已就绪，无需重新等待延迟
                if standbyReady {
                    addLog("待机图片：已切换到「\(group.name)」分组")
                }
            }
        } else {
            addLog("时段切换：当前无匹配分组\(previousName.map { "（「\($0)」已过期）" } ?? "")")
            stopStandbySlideshow()
        }
    }

    // MARK: - 歌曲结束检测
    // 每2秒检查一次：如果已经在最后一行歌词且超过一定时间，或currentTime >= 歌曲时长，
    // 或者长时间没收到手机同步消息，则判定歌曲已结束，自动切换待机

    private func startSongEndCheck() {
        stopSongEndCheck()
        lastPlaybackUpdateTime = Date()
        songEndCheckTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.checkSongEnd()
            }
        }
    }

    private func stopSongEndCheck() {
        songEndCheckTimer?.invalidate()
        songEndCheckTimer = nil
    }

    private func checkSongEnd() {
        guard isPlaying else { return }

        // 如果最近 3 秒内收到过手机同步消息，不要自行判定歌曲结束（以手机端为准）
        let timeSinceLastUpdate = Date().timeIntervalSince(lastPlaybackUpdateTime)
        if timeSinceLastUpdate < 3 { return }

        // 如果正在独立推进模式（iOS在后台），不要因为"无同步消息"就停止播放
        // 独立推进模式下，只通过时长判定歌曲结束
        if isIndependentMode {
            // 独立模式下：只在确定超过歌曲总时长时才结束
            if let duration = currentSong?.duration, duration > 0, currentTime >= duration + 2.0 {
                addLog("独立推进模式：歌曲播放完毕（时间 \(String(format: "%.0f", currentTime))s >= 时长 \(String(format: "%.0f", duration))s）")
                isPlaying = false
            }
            // 独立模式下如果没有时长信息，检查是否已过最后一行10秒以上
            if currentSong?.duration == nil || currentSong!.duration == 0 {
                if let lastLine = lyrics.last, currentTime > lastLine.time + 15 {
                    addLog("独立推进模式：已超过最后一行歌词15秒，停止播放")
                    isPlaying = false
                }
            }
            return
        }

        var songEnded = false

        // 方式1：长时间（30秒）没收到手机同步消息且不在独立模式
        // 延长到30秒，给iOS后台Timer更多时间恢复
        if timeSinceLastUpdate > 30 {
            songEnded = true
            addLog("检测到歌曲可能已结束（\(Int(timeSinceLastUpdate))秒无同步消息）")
        }

        // 方式2：currentTime >= 歌曲时长 且 长时间无同步
        if !songEnded, let duration = currentSong?.duration, duration > 0,
           currentTime >= duration - 0.5, timeSinceLastUpdate > 5 {
            songEnded = true
            addLog("检测到歌曲播放完毕（时间到达且无同步）")
        }

        if songEnded {
            isPlaying = false
        }
    }

    // MARK: - AI语音校准集成

    private func setupVoiceCalibration() {
        // 识别文本回调 → 送入匹配引擎
        voiceCalibration.onTextRecognized = { [weak self] text, isSentenceEnd in
            guard let self = self, self.aiModeEnabled else { return }
            self.lyricsMatcher.processRecognizedText(text, isSentenceEnd: isSentenceEnd)
        }

        // 匹配引擎调试信息 → 日志
        lyricsMatcher.onDebugInfo = { [weak self] message in
            self?.addLog("[AI] \(message)")
        }

        // 匹配引擎触发校准 → 更新本地 + 通知 iPhone
        lyricsMatcher.onCalibrationNeeded = { [weak self] targetLine, confidence, text in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.performAICalibration(targetLine: targetLine, confidence: confidence, recognizedText: text)
            }
        }
    }

    /// 执行 AI 校准：更新 Mac 本地歌词位置 + 通知 iPhone
    private func performAICalibration(targetLine: Int, confidence: Double, recognizedText: String) {
        guard targetLine >= 0 && targetLine < lyrics.count else { return }
        guard targetLine != currentLineIndex else { return }

        let oldLine = currentLineIndex
        let targetTime = lyrics[targetLine].time

        // 更新 Mac 本地状态
        currentLineIndex = targetLine
        currentTime = targetTime
        lineProgress = 0
        lineProgressPublisher.send(0)

        addLog("[AI] ⚡ 校准: 第\(oldLine + 1)行 → 第\(targetLine + 1)行 (置信度\(String(format: "%.0f%%", confidence * 100)))")

        // 通过 MultipeerServer 发送校准指令给 iPhone
        let message = PeerMessage.aiCalibration(
            targetLine: targetLine,
            confidence: confidence,
            text: recognizedText,
            time: targetTime
        )
        multipeerServer?.sendToAll(message)
    }

    /// 开关 AI 模式
    func toggleAIMode() {
        aiModeEnabled.toggle()
        if aiModeEnabled {
            startAIMode()
        } else {
            stopAIMode()
        }
        // 通知 iPhone 端
        let message = PeerMessage.aiModeSync(enabled: aiModeEnabled)
        multipeerServer?.sendToAll(message)
    }

    /// 启动 AI 模式
    func startAIMode() {
        aiModeEnabled = true

        // 加载歌词到匹配引擎
        lyricsMatcher.loadLyrics(lyrics)
        lyricsMatcher.updateCurrentLine(currentLineIndex)

        // 加载 API Key（从 LyricsMaker config 读取）
        if voiceCalibration.apiKey.isEmpty {
            if let configPath = findConfigFile(),
               let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let key = json["dashscope_api_key"] as? String, !key.isEmpty {
                voiceCalibration.apiKey = key
                addLog("[AI] 已从配置文件加载 DashScope API Key")
            }
        }

        voiceCalibration.start()
        addLog("[AI] AI语音校准已启动")
    }

    /// 停止 AI 模式
    func stopAIMode() {
        aiModeEnabled = false
        voiceCalibration.stop()
        lyricsMatcher.reset()
        addLog("[AI] AI语音校准已停止")
    }

    /// 查找 LyricsMaker 配置文件路径
    private func findConfigFile() -> String? {
        let possiblePaths = [
            NSHomeDirectory() + "/Desktop/歌词系统/LyricsMaker/config.json",
            NSHomeDirectory() + "/Desktop/歌词系统/LyricsMaker/server/config.json"
        ]
        return possiblePaths.first { FileManager.default.fileExists(atPath: $0) }
    }

    // MARK: - 日志
    func addLog(_ message: String) {
        logCounter += 1
        let entry = LogEntry(id: logCounter, time: Date(), message: message)
        if Thread.isMainThread {
            appendLog(entry)
        } else {
            DispatchQueue.main.async { self.appendLog(entry) }
        }
    }

    private func appendLog(_ entry: LogEntry) {
        logs.append(entry)
        // 日志超过100条时批量清理到60条
        if logs.count > 100 {
            logs.removeFirst(logs.count - 60)
        }
    }

    // MARK: - 处理来自手机的消息
    func handleMessage(_ message: PeerMessage) {
        DispatchQueue.main.async {
            switch message.type {
            case .songLoaded:
                do {
                    let payload = try JSONDecoder().decode(SongLoadedPayload.self, from: message.payload)
                    self.currentSong = payload.song
                    self.lyrics = payload.lyrics
                    self.currentLineIndex = -1
                    self.currentTime = 0
                    self.isPlaying = false
                    self.addLog("收到歌曲: \(payload.song.title) - \(payload.song.artist), 共\(payload.lyrics.count)行歌词")
                    // 歌手端开始唱 → 若正在显示排麦看板，自动切回歌词投影
                    self.screenManager?.exitBoardMode(appState: self)
                    // AI模式: 同步歌词到匹配引擎
                    if self.aiModeEnabled {
                        self.lyricsMatcher.loadLyrics(payload.lyrics)
                    }
                } catch {
                    self.addLog("[错误] songLoaded 解码失败: \(error.localizedDescription)")
                    print("[AppState] songLoaded 解码失败: \(error)")
                }

            case .playbackSync:
                do {
                    let payload = try JSONDecoder().decode(PlaybackSyncPayload.self, from: message.payload)
                    // 只在变化超过阈值时才更新 @Published 属性，避免高频触发 SwiftUI 视图重绘
                    let newTime = payload.currentTime
                    if abs(newTime - self.currentTime) > 0.05 {
                        self.currentTime = newTime
                    }
                    // 只在状态真正变化时才设置 isPlaying（避免频繁触发 didSet 导致定时器竞争和崩溃）
                    if self.isPlaying != payload.isPlaying {
                        self.isPlaying = payload.isPlaying
                    }
                    let newProgress = min(1.0, max(0.0, payload.lineProgress))
                    if abs(newProgress - self.lineProgress) > 0.01 {
                        self.lineProgress = newProgress
                        self.lineProgressPublisher.send(newProgress)
                    }
                    self.lastPlaybackUpdateTime = Date()
                    // 根据 currentTime 自动推算当前行
                    self.updateCurrentLine()
                    // AI模式: 同步行号到匹配引擎
                    if self.aiModeEnabled {
                        self.lyricsMatcher.updateCurrentLine(self.currentLineIndex)
                    }
                } catch {
                    print("[AppState] playbackSync 解码失败: \(error)")
                }

            case .lineChanged:
                do {
                    let payload = try JSONDecoder().decode(LineChangedPayload.self, from: message.payload)
                    self.currentLineIndex = payload.lineIndex
                    self.currentTime = payload.currentTime
                    self.lineProgress = 0  // 换行时重置进度
                    self.lineProgressPublisher.send(0)
                    self.lastPlaybackUpdateTime = Date()
                } catch {
                    self.addLog("[错误] lineChanged 解码失败: \(error.localizedDescription)")
                    print("[AppState] lineChanged 解码失败: \(error)")
                }

            case .playbackControl:
                do {
                    let payload = try JSONDecoder().decode(PlaybackControlPayload.self, from: message.payload)
                    switch payload.action {
                    case .play:
                        self.isPlaying = true
                        self.addLog("播放")
                    case .pause:
                        self.isPlaying = false
                        self.addLog("暂停")
                    case .stop:
                        self.isPlaying = false
                        self.currentTime = 0
                        self.currentLineIndex = -1
                        self.addLog("停止")
                    }
                } catch {
                    self.addLog("[错误] playbackControl 解码失败: \(error.localizedDescription)")
                    print("[AppState] playbackControl 解码失败: \(error)")
                }

            case .apiConfigUpdate:
                // API配置更新由 APIConfigManager 处理，AppState 不需要处理
                break

            case .ping:
                // 心跳保活，无需处理
                break

            case .aiCalibration:
                // Mac端不处理自己发出的校准指令
                break

            case .aiModeSync:
                // 来自 iPhone 端的 AI 模式开关同步
                do {
                    let payload = try JSONDecoder().decode(AIModePayload.self, from: message.payload)
                    if payload.enabled != self.aiModeEnabled {
                        if payload.enabled {
                            self.startAIMode()
                        } else {
                            self.stopAIMode()
                        }
                        self.addLog("[AI] iPhone端\(payload.enabled ? "开启" : "关闭")了AI模式")
                    }
                } catch {
                    self.addLog("[错误] aiModeSync 解码失败")
                }

            case .openMicQueue:
                // 来自 OpenMic App 的排麦看板（显示/更新/隐藏）。
                // 高频抽卡帧只更新数据，不重复挂载投影窗口/刷屏日志。
                do {
                    let payload = try JSONDecoder().decode(OpenMicQueuePayload.self, from: message.payload)
                    // 内容完全相同的帧（心跳/重复推送）直接跳过，避免无谓触发整屏重绘
                    if self.openMicBoard != payload {
                        self.openMicBoard = payload
                    }
                    let inBoard = self.screenManager?.boardMode ?? false
                    if payload.show {
                        if !inBoard {
                            self.screenManager?.showOpenMicBoard(appState: self)
                            self.addLog("[开放麦] 投影排麦看板：\(payload.items.count)首")
                        }
                    } else {
                        if inBoard {
                            self.screenManager?.exitBoardMode(appState: self)
                            self.addLog("[开放麦] 关闭排麦看板")
                        }
                    }
                } catch {
                    self.addLog("[错误] openMicQueue 解码失败: \(error.localizedDescription)")
                }
            }
        }
    }

    private func updateCurrentLine() {
        guard !lyrics.isEmpty else { return }
        guard currentTime >= 0 else { return }
        var newIndex = -1
        for (i, line) in lyrics.enumerated() {
            if currentTime >= line.time {
                newIndex = i
            } else {
                break
            }
        }
        // 安全边界检查
        newIndex = min(newIndex, lyrics.count - 1)
        if newIndex != currentLineIndex {
            currentLineIndex = newIndex
        }
    }
}

private let _logDateFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f
}()

struct LogEntry: Identifiable {
    let id: Int
    let time: Date
    let message: String

    var timeString: String {
        _logDateFormatter.string(from: time)
    }
}

// MARK: - 待机图片分组模型
struct StandbyImageGroup: Identifiable, Codable {
    var id = UUID()
    var name: String = "新分组"
    var imagePaths: [String] = []
    var enabled: Bool = true
    var startHour: Int = 0          // 显示开始时间 - 小时
    var startMinute: Int = 0        // 显示开始时间 - 分钟
    var endHour: Int = 0            // 显示结束时间 - 小时（start==end 表示全天）
    var endMinute: Int = 0          // 显示结束时间 - 分钟
    var slideInterval: Double = 5.0 // 本组轮播间隔（秒）
    var isIdle: Bool = false        // 空闲时段分组：当没有时间匹配的分组时播放

    /// 时间范围的可读字符串
    var timeRangeString: String {
        if isIdle { return "空闲时段" }
        let startMin = startHour * 60 + startMinute
        let endMin = endHour * 60 + endMinute
        if startMin == endMin { return "全天" }
        return String(format: "%02d:%02d - %02d:%02d", startHour, startMinute, endHour, endMinute)
    }
}
