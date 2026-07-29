// LyricsModels.swift
// iOS端 - 数据模型（与Mac端共享的协议模型）

import Foundation

// MARK: - 歌词行
struct LyricLine: Codable, Identifiable, Equatable {
    let id: UUID
    let time: Double
    let text: String
    var translation: String?
    var roma: String?  // 罗马音/粤语拼音/音标

    init(id: UUID = UUID(), time: Double, text: String, translation: String? = nil, roma: String? = nil) {
        self.id = id
        self.time = time
        self.text = text
        self.translation = translation
        self.roma = roma
    }
}

// MARK: - 歌曲信息
struct SongInfo: Codable {
    let title: String
    let artist: String
    let album: String?
    let duration: Double?
    var language: Int?  // QQ音乐语言: 0=国语, 1=粤语, 2=英语, 3=日语, ...
}

// MARK: - 搜索结果
struct SearchResult: Identifiable {
    let id: String
    let title: String
    let artist: String
    let album: String?
    let source: LyricsSource
    let sourceId: String   // 用于获取歌词的ID
    var language: Int?      // QQ音乐语言: 0=国语, 1=粤语, 2=英语, 3=日语, ...
}

enum LyricsSource: String, Codable {
    case netease = "网易云"
    case qqMusic = "QQ音乐"
    case library = "民谣棠歌词"
}

// MARK: - 消息协议（与Mac端完全一致）
enum PeerMessageType: String, Codable {
    case songLoaded
    case playbackSync
    case lineChanged
    case playbackControl
    case apiConfigUpdate  // Mac→iOS: 推送API配置更新
    case aiCalibration    // Mac→iOS: AI语音校准（跳转到指定行）
    case aiModeSync       // 双向: AI模式开关同步
    case ping             // iOS→Mac: 心跳保活（无内容）
}

struct PeerMessage: Codable {
    let type: PeerMessageType
    let payload: Data

    static func songLoaded(song: SongInfo, lyrics: [LyricLine]) -> PeerMessage {
        let data = SongLoadedPayload(song: song, lyrics: lyrics)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .songLoaded, payload: payload)
    }

    static func playbackSync(currentTime: Double, isPlaying: Bool, lineProgress: Double = 0) -> PeerMessage {
        let data = PlaybackSyncPayload(currentTime: currentTime, isPlaying: isPlaying, lineProgress: lineProgress)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .playbackSync, payload: payload)
    }

    static func lineChanged(lineIndex: Int, currentTime: Double) -> PeerMessage {
        let data = LineChangedPayload(lineIndex: lineIndex, currentTime: currentTime)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .lineChanged, payload: payload)
    }

    static func playbackControl(action: PlaybackAction) -> PeerMessage {
        let data = PlaybackControlPayload(action: action)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .playbackControl, payload: payload)
    }
}

struct SongLoadedPayload: Codable {
    let song: SongInfo
    let lyrics: [LyricLine]
}

struct PlaybackSyncPayload: Codable {
    let currentTime: Double
    let isPlaying: Bool
    var lineProgress: Double = 0  // 行内进度 0~1（逐字动画同步用）
}

struct LineChangedPayload: Codable {
    let lineIndex: Int
    let currentTime: Double
}

enum PlaybackAction: String, Codable {
    case play, pause, stop
}

struct PlaybackControlPayload: Codable {
    let action: PlaybackAction
}

// MARK: - API配置更新载荷
struct APIConfigPayload: Codable {
    let configJSON: String  // 完整的 api_config.json 内容
    let version: Int
}

extension PeerMessage {
    static func apiConfigUpdate(configJSON: String, version: Int) -> PeerMessage {
        let data = APIConfigPayload(configJSON: configJSON, version: version)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .apiConfigUpdate, payload: payload)
    }
}

// MARK: - AI语音校准载荷
struct AICalibrationPayload: Codable {
    let targetLineIndex: Int
    let confidence: Double
    let recognizedText: String
    let currentTime: Double
}

struct AIModePayload: Codable {
    let enabled: Bool
}

extension PeerMessage {
    static func aiModeSync(enabled: Bool) -> PeerMessage {
        let data = AIModePayload(enabled: enabled)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .aiModeSync, payload: payload)
    }
}

// MARK: - LRC解析器
struct LRCParser {
    /// 解析LRC格式歌词文本
    static func parse(_ lrcText: String) -> [LyricLine] {
        var lines: [LyricLine] = []

        // 支持多种时间格式: [mm:ss.xx], [mm:ss.xxx], [mm:ss:xx], [mm:ss]
        let timePattern = #"\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\]"#
        guard let regex = try? NSRegularExpression(pattern: timePattern) else { return [] }

        for rawLine in lrcText.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let matches = regex.matches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed))
            guard !matches.isEmpty else { continue }

            // 提取歌词文本（去掉所有时间标签和其他方括号标签）
            var text = trimmed
            // 先去掉所有 [xxx] 形式的标签
            let allTagPattern = #"\[[^\]]*\]"#
            if let allTagRegex = try? NSRegularExpression(pattern: allTagPattern) {
                text = allTagRegex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            // 为每个时间标签创建一行
            for match in matches {
                guard let minRange = Range(match.range(at: 1), in: trimmed),
                      let secRange = Range(match.range(at: 2), in: trimmed) else { continue }

                let minutes = Double(trimmed[minRange]) ?? 0
                let seconds = Double(trimmed[secRange]) ?? 0
                var ms: Double = 0

                if match.range(at: 3).location != NSNotFound,
                   let msRange = Range(match.range(at: 3), in: trimmed) {
                    let msStr = String(trimmed[msRange])
                    let msVal = Double(msStr) ?? 0
                    let msDivisor = pow(10.0, Double(msStr.count))
                    ms = msVal / msDivisor
                }

                let time = minutes * 60 + seconds + ms
                lines.append(LyricLine(time: time, text: text))
            }
        }

        let sorted = lines.sorted { $0.time < $1.time }
        print("[LRCParser] 解析完成: \(sorted.count) 行")
        return sorted
    }
}
