// LyricsPlayer.swift
// 民谣棠开放麦 - 歌词播放器（移植自 LyricsSinger 的 PlaybackManager，去掉投屏同步）
// 按 LRC 时间轴推进当前行，供歌词页自动滚动与卡拉OK进度使用。

import Foundation
import Combine

final class LyricsPlayer: ObservableObject {

    @Published var currentTime: Double = 0
    @Published var currentLineIndex: Int = -1
    @Published var isPlaying: Bool = false
    @Published var lineProgress: Double = 0   // 行内进度 0~1（逐字变色用）

    var lyrics: [LyricLine] = []
    var speedOffset: Double = 0               // 进度偏移（秒），正=提前，负=延后

    // 投屏同步（与 LyricsSinger 的 PlaybackManager 同协议）
    weak var peer: OpenMicMultipeer?          // 外部注入（projector.peer）
    var currentSong: SongInfo?

    private var timer: Timer?

    /// 把当前歌曲+歌词发给 Mac（Mac 收到后自动切到歌词投影）
    func sendSongToMac() {
        guard let song = currentSong, !lyrics.isEmpty else { return }
        peer?.send(.songLoaded(song: song, lyrics: lyrics))
    }

    /// 重连后把歌曲、当前行、播放进度完整重发给 Mac
    func resyncToMac() {
        guard !lyrics.isEmpty else { return }
        sendSongToMac()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self else { return }
            if self.currentLineIndex >= 0 {
                self.peer?.send(.lineChanged(lineIndex: self.currentLineIndex, currentTime: self.currentTime))
            }
            self.peer?.send(.playbackSync(currentTime: self.currentTime,
                                          isPlaying: self.isPlaying,
                                          lineProgress: self.lineProgress))
        }
    }

    // MARK: - 加载

    func load(lyrics: [LyricLine], autoPlay: Bool = true) {
        stopTimer()
        self.lyrics = lyrics
        currentTime = 0
        currentLineIndex = -1
        lineProgress = 0
        isPlaying = false
        sendSongToMac()
        if autoPlay && !lyrics.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.start()
            }
        }
    }

    // MARK: - 播放控制

    func start() {
        isPlaying = true
        peer?.send(.playbackControl(action: .play))
        startTimer()
    }

    func pause() {
        isPlaying = false
        stopTimer()
        peer?.send(.playbackControl(action: .pause))
        peer?.send(.playbackSync(currentTime: currentTime, isPlaying: false, lineProgress: lineProgress))
    }

    func toggle() {
        isPlaying ? pause() : start()
    }

    func restart() {
        pause()
        currentTime = 0
        currentLineIndex = -1
        lineProgress = 0
        peer?.send(.playbackSync(currentTime: 0, isPlaying: false, lineProgress: 0))
    }

    func stop() {
        isPlaying = false
        stopTimer()
        peer?.send(.playbackControl(action: .stop))
    }

    // MARK: - 行跳转

    func jumpToLine(_ index: Int) {
        guard index >= 0 && index < lyrics.count else { return }
        currentLineIndex = index
        currentTime = lyrics[index].time - speedOffset
        lineProgress = 0
        peer?.send(.lineChanged(lineIndex: index, currentTime: currentTime))
        peer?.send(.playbackSync(currentTime: currentTime, isPlaying: isPlaying, lineProgress: 0))
        if !isPlaying { start() }
    }

    func nextLine() {
        jumpToLine(min(currentLineIndex + 1, lyrics.count - 1))
    }

    func previousLine() {
        jumpToLine(max(currentLineIndex - 1, 0))
    }

    // MARK: - Timer

    private func startTimer() {
        stopTimer()
        let create = { [weak self] in
            guard let self = self else { return }
            self.timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                self.currentTime += 0.1
                self.updateCurrentLineByTime()
                // 实时同步进度到 Mac（Mac 据此自动滚动歌词）
                self.peer?.send(.playbackSync(currentTime: self.currentTime,
                                              isPlaying: true,
                                              lineProgress: self.lineProgress))
            }
            if let t = self.timer {
                RunLoop.main.add(t, forMode: .common)   // 滚动时不暂停
            }
        }
        if Thread.isMainThread { create() } else { DispatchQueue.main.async(execute: create) }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - 行定位与行内进度

    private func updateCurrentLineByTime() {
        guard !lyrics.isEmpty else { return }
        let adjustedTime = currentTime + speedOffset
        var newIdx = currentLineIndex
        for (i, line) in lyrics.enumerated() {
            if adjustedTime >= line.time { newIdx = i } else { break }
        }
        if newIdx != currentLineIndex {
            currentLineIndex = newIdx
        }
        updateLineProgress(adjustedTime: adjustedTime)
    }

    private func updateLineProgress(adjustedTime: Double) {
        guard currentLineIndex >= 0 && currentLineIndex < lyrics.count else {
            lineProgress = 0
            return
        }
        let lineStart = lyrics[currentLineIndex].time
        let lineEnd = currentLineIndex + 1 < lyrics.count
            ? lyrics[currentLineIndex + 1].time
            : lineStart + 10.0
        let duration = lineEnd - lineStart
        lineProgress = duration > 0 ? min(1.0, max(0, (adjustedTime - lineStart) / duration)) : 0
    }

    deinit {
        timer?.invalidate()
    }
}
