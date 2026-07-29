// PlaybackManager.swift
// 全局播放管理器 - 独立于视图生命周期
// iOS 返回歌曲列表后 Timer 继续运行，持续推送歌词进度给 Mac

import Foundation
import Combine

class PlaybackManager: ObservableObject {
    static let shared = PlaybackManager()

    @Published var currentTime: Double = 0
    @Published var currentLineIndex: Int = -1
    @Published var isPlaying: Bool = false
    @Published var lineProgress: Double = 0

    var lyrics: [LyricLine] = []
    var currentSong: SongInfo?   // 记录当前歌曲信息，用于重连后重发
    var speedOffset: Double = 0
    @Published var aiModeEnabled: Bool = false  // AI语音校准模式（由Mac端控制）

    private var playbackTimer: Timer?
    private var backgroundEnteredTime: Date?

    // MultipeerClient 引用（外部注入）
    weak var client: MultipeerClient?

    private init() {}

    // MARK: - 播放控制

    func startPlayback() {
        isPlaying = true
        client?.sendPlaybackControl(action: .play)
        startTimer()
    }

    func pausePlayback() {
        isPlaying = false
        stopTimer()
        backgroundEnteredTime = nil
        client?.sendPlaybackControl(action: .pause)
        client?.sendPlaybackSync(currentTime: currentTime, isPlaying: false, lineProgress: lineProgress)
    }

    func stopPlayback() {
        isPlaying = false
        stopTimer()
        backgroundEnteredTime = nil
        client?.sendPlaybackControl(action: .stop)
    }

    func togglePlayback() {
        if isPlaying { pausePlayback() } else { startPlayback() }
    }

    func restart() {
        pausePlayback()
        currentTime = 0
        currentLineIndex = -1
        lineProgress = 0
        client?.sendPlaybackSync(currentTime: 0, isPlaying: false, lineProgress: 0)
    }

    // MARK: - 加载新歌曲

    func loadSong(song: SongInfo? = nil, lyrics: [LyricLine], autoPlay: Bool = true) {
        stopTimer()
        self.currentSong = song
        self.lyrics = lyrics
        currentTime = 0
        currentLineIndex = -1
        lineProgress = 0
        isPlaying = false

        if autoPlay && !lyrics.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.startPlayback()
            }
        }
    }

    /// 恢复到指定进度（从歌词页返回再进入时）
    func resumeAt(time: Double, playing: Bool) {
        currentTime = time
        updateCurrentLineByTime()
        if playing {
            startPlayback()
        }
    }

    // MARK: - Timer

    private func startTimer() {
        stopTimer()
        // 确保在主线程创建 Timer（RunLoop.main），否则视图消失后 Timer 可能不触发
        let createTimer = {
            self.playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                self.currentTime += 0.1
                self.updateCurrentLineByTime()
                self.client?.sendPlaybackSync(
                    currentTime: self.currentTime,
                    isPlaying: true,
                    lineProgress: self.lineProgress
                )
            }
            // 添加到 common mode，防止 UI 滚动时 Timer 暂停
            if let timer = self.playbackTimer {
                RunLoop.main.add(timer, forMode: .common)
            }
            print("[PlaybackManager] Timer 已启动，client=\(self.client != nil ? "有" : "无")")
        }
        if Thread.isMainThread {
            createTimer()
        } else {
            DispatchQueue.main.async { createTimer() }
        }
    }

    private func stopTimer() {
        playbackTimer?.invalidate()
        playbackTimer = nil
    }

    // MARK: - 行跳转

    func jumpToLine(_ index: Int) {
        currentLineIndex = index
        if index >= 0 && index < lyrics.count {
            currentTime = lyrics[index].time - speedOffset
        }
        lineProgress = 0
        client?.sendLineChanged(lineIndex: index, currentTime: currentTime)
        client?.sendPlaybackSync(currentTime: currentTime, isPlaying: isPlaying, lineProgress: 0)
        if !isPlaying {
            startPlayback()
        }
    }

    func nextLine() {
        let newIdx = min(currentLineIndex + 1, lyrics.count - 1)
        jumpToLine(newIdx)
    }

    func previousLine() {
        let newIdx = max(currentLineIndex - 1, 0)
        jumpToLine(newIdx)
    }

    // MARK: - 行进度计算

    func updateCurrentLineByTime() {
        guard !lyrics.isEmpty else { return }
        let adjustedTime = currentTime + speedOffset
        var newIdx = currentLineIndex
        for (i, line) in lyrics.enumerated() {
            if adjustedTime >= line.time {
                newIdx = i
            } else {
                break
            }
        }
        if newIdx != currentLineIndex {
            currentLineIndex = newIdx
            // 不再单独发 lineChanged，Mac 端通过 playbackSync + updateCurrentLine() 自行计算行号
            // 避免两种消息冲突导致歌词跳跃
        }
        updateLineProgress(adjustedTime: adjustedTime)
    }

    private func updateLineProgress(adjustedTime: Double) {
        guard currentLineIndex >= 0 && currentLineIndex < lyrics.count else {
            lineProgress = 0
            return
        }
        let lineStart = lyrics[currentLineIndex].time
        let lineEnd: Double
        if currentLineIndex + 1 < lyrics.count {
            lineEnd = lyrics[currentLineIndex + 1].time
        } else {
            lineEnd = lineStart + 10.0
        }
        let duration = lineEnd - lineStart
        if duration > 0 {
            lineProgress = min(1.0, max(0, (adjustedTime - lineStart) / duration))
        } else {
            lineProgress = 0
        }
    }

    // MARK: - 后台/前台处理

    func handleEnterBackground() {
        if isPlaying {
            backgroundEnteredTime = Date()
            stopTimer()
            print("[PlaybackManager] 进入后台，交由 Mac 端独立计时，回到前台后补偿时间")
        }
    }

    func handleEnterForeground() {
        guard isPlaying else { return }
        if let bgTime = backgroundEnteredTime {
            let elapsed = Date().timeIntervalSince(bgTime)
            backgroundEnteredTime = nil
            currentTime += elapsed
            updateCurrentLineByTime()
            startTimer()
            print("[PlaybackManager] 回到前台，补偿 \(String(format: "%.1f", elapsed)) 秒并重启 Timer")
            // 无论如何，立即发送一次完整同步确保Mac端状态一致
            client?.sendPlaybackSync(currentTime: currentTime, isPlaying: true, lineProgress: lineProgress)
        }
    }

    // MARK: - 连接恢复后重新同步完整状态到Mac

    /// 当与Mac的连接恢复后调用，将当前歌曲、歌词、播放进度完整重发给Mac
    /// 这样Mac端无需用户手动操作即可恢复投影
    func resyncToMac() {
        guard let client = client else {
            print("[PlaybackManager] resyncToMac: client 为 nil，跳过")
            return
        }
        guard !lyrics.isEmpty else {
            print("[PlaybackManager] resyncToMac: 无歌词，跳过")
            return
        }

        // 1. 重发歌曲+歌词
        let song = currentSong ?? SongInfo(title: "未知歌曲", artist: "未知", album: nil, duration: nil, language: nil)
        client.sendSongLoaded(song: song, lyrics: lyrics)

        // 2. 延迟一点发送播放进度（确保Mac先处理完songLoaded）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self else { return }
            // 发送当前行
            if self.currentLineIndex >= 0 {
                client.sendLineChanged(lineIndex: self.currentLineIndex, currentTime: self.currentTime)
            }
            // 发送播放状态
            client.sendPlaybackSync(
                currentTime: self.currentTime,
                isPlaying: self.isPlaying,
                lineProgress: self.lineProgress
            )
            print("[PlaybackManager] resyncToMac 完成：\(song.title) 行\(self.currentLineIndex) 时间\(String(format: "%.1f", self.currentTime))s playing=\(self.isPlaying)")
        }
    }
}
