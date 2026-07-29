// LyricsModels.swift
// 民谣棠开放麦 - 歌词数据模型（移植自 LyricsSinger）

import Foundation

// MARK: - 歌词行
struct LyricLine: Codable, Identifiable, Equatable {
    let id: UUID
    let time: Double
    let text: String
    var translation: String?
    var roma: String?

    init(id: UUID = UUID(), time: Double, text: String, translation: String? = nil, roma: String? = nil) {
        self.id = id
        self.time = time
        self.text = text
        self.translation = translation
        self.roma = roma
    }
}

// MARK: - 搜索结果
struct SearchResult: Identifiable {
    let id: String
    let title: String
    let artist: String
    let album: String?
    let source: LyricsSource
    let sourceId: String
    var language: Int?
}

enum LyricsSource: String, Codable, CaseIterable {
    case qqMusic = "QQ音乐"
    case netease = "网易云"
    case library = "民谣棠歌词"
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
            let allTagPattern = #"\[[^\]]*\]"#
            if let allTagRegex = try? NSRegularExpression(pattern: allTagPattern) {
                text = allTagRegex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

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

        return lines.sorted { $0.time < $1.time }
    }
}
