// LyricsMatcher.swift
// Mac端 - 歌词模糊匹配引擎
// 将实时识别的文字与歌词进行模糊匹配，确定歌手当前演唱的行
//
// 设计要点：
//  1. 方向感知 —— 唱歌通常顺序前进，搜索窗口向前宽、向后窄，并对回退跳转加惩罚，
//     有效缓解“重复副歌”被错配到更早一次出现的问题。
//  2. 自适应校准 —— 根据置信度与跳转方向决定需要几次连续确认：
//        · 顺唱小步推进（+1/+2 行）→ 立即跟随
//        · 大跨度但高置信      → 立即跟随
//        · 大跨度中置信        → 需连续确认
//        · 回退跳转            → 需更高置信 + 连续确认，否则拒绝（防止抖回副歌上一段）
//  3. 稳健评分 —— 以“有序匹配”（LCS / 公共子串）为主，无序字符重叠仅作弱辅助，
//     并对过短的匹配做可信度折扣，降低中文短句误匹配。

import Foundation

class LyricsMatcher {

    // MARK: - 配置

    /// 兼容旧接口：总窗口参考值（实际使用 backward/forward 两个方向窗口）
    var searchWindow: Int = 10

    /// 向后（已唱过）搜索行数 —— 窄
    var backwardWindow: Int = 3

    /// 向前（将要唱）搜索行数 —— 宽
    var forwardWindow: Int = 12

    /// 触发校准的最低置信度（0~1）
    var confidenceThreshold: Double = 0.50

    /// 高置信度阈值：达到即可立即校准（无需多次确认）
    var highConfidenceThreshold: Double = 0.72

    /// 回退跳转所需的更高置信度阈值
    var backwardJumpThreshold: Double = 0.78

    /// 中置信度跳转所需的连续确认次数
    var requiredConsecutiveMatches: Int = 2

    /// 最小识别文字长度（太短的片段不做匹配）
    var minTextLength: Int = 3

    // MARK: - 状态

    private(set) var lyrics: [LyricLine] = []
    private(set) var currentLineIndex: Int = -1

    /// 连续匹配计数（防抖）
    private var consecutiveMatchLine: Int = -1
    private var consecutiveMatchCount: Int = 0

    /// 校准统计
    private(set) var calibrationCount: Int = 0
    private(set) var matchHistory: [(time: Date, text: String, matchedLine: Int, confidence: Double)] = []

    // MARK: - 回调

    /// 当匹配引擎认为需要校准时调用 (目标行号, 置信度, 识别文本)
    var onCalibrationNeeded: ((Int, Double, String) -> Void)?

    /// 调试信息回调 (消息)
    var onDebugInfo: ((String) -> Void)?

    // MARK: - 公开方法

    /// 加载歌词
    func loadLyrics(_ lyrics: [LyricLine]) {
        self.lyrics = lyrics
        self.currentLineIndex = -1
        self.consecutiveMatchLine = -1
        self.consecutiveMatchCount = 0
        self.calibrationCount = 0
        self.matchHistory.removeAll()
        onDebugInfo?("歌词已加载: \(lyrics.count)行")
    }

    /// 更新当前行号（来自播放器同步）。外部同步是权威来源，变更时重置防抖计数。
    func updateCurrentLine(_ index: Int) {
        guard index != currentLineIndex else { return }
        currentLineIndex = index
        consecutiveMatchLine = -1
        consecutiveMatchCount = 0
    }

    /// 处理实时识别结果
    /// - Parameters:
    ///   - text: 识别到的文本片段（部分结果会随时间增长）
    ///   - isSentenceEnd: 是否为完整句子结束
    func processRecognizedText(_ text: String, isSentenceEnd: Bool) {
        let cleanText = cleanupText(text)
        guard cleanText.count >= minTextLength else { return }

        guard let result = findBestMatch(recognizedText: cleanText) else {
            onDebugInfo?("识别: \"\(cleanText)\" → 无匹配")
            // 无匹配时缓慢衰减防抖，避免噪声残留
            consecutiveMatchCount = 0
            consecutiveMatchLine = -1
            return
        }

        let confidencePct = String(format: "%.0f%%", result.confidence * 100)
        onDebugInfo?("识别: \"\(cleanText)\" → 第\(result.lineIndex + 1)行 (\(confidencePct))")

        // 已经在该行：重置防抖，无需校准
        if result.lineIndex == currentLineIndex {
            consecutiveMatchLine = -1
            consecutiveMatchCount = 0
            return
        }

        // 低于基础阈值：不予考虑
        guard result.confidence >= confidenceThreshold else {
            return
        }

        let isBackward = currentLineIndex >= 0 && result.lineIndex < currentLineIndex
        let required = requiredConfirmations(targetLine: result.lineIndex, confidence: result.confidence, isBackward: isBackward)

        // 回退低置信度 → 直接拒绝
        guard required != Int.max else {
            onDebugInfo?("忽略回退跳转: 第\(result.lineIndex + 1)行 置信度不足(\(confidencePct))")
            return
        }

        // 防抖累计
        if result.lineIndex == consecutiveMatchLine {
            consecutiveMatchCount += 1
        } else {
            consecutiveMatchLine = result.lineIndex
            consecutiveMatchCount = 1
        }

        guard consecutiveMatchCount >= required else {
            onDebugInfo?("待确认: 第\(result.lineIndex + 1)行 (\(consecutiveMatchCount)/\(required))")
            return
        }

        // 触发校准
        triggerCalibration(targetLine: result.lineIndex, confidence: result.confidence, text: cleanText)
    }

    /// 重置状态
    func reset() {
        consecutiveMatchLine = -1
        consecutiveMatchCount = 0
        calibrationCount = 0
        matchHistory.removeAll()
    }

    // MARK: - 校准触发

    private func triggerCalibration(targetLine: Int, confidence: Double, text: String) {
        calibrationCount += 1

        matchHistory.append((Date(), text, targetLine, confidence))
        if matchHistory.count > 50 {
            matchHistory.removeFirst(matchHistory.count - 30)
        }

        let pct = String(format: "%.0f%%", confidence * 100)
        onDebugInfo?("⚡ 校准: 第\(currentLineIndex + 1)行 → 第\(targetLine + 1)行 (置信度\(pct))")
        onCalibrationNeeded?(targetLine, confidence, text)

        currentLineIndex = targetLine
        consecutiveMatchLine = -1
        consecutiveMatchCount = 0
    }

    /// 根据置信度与方向决定所需连续确认次数；返回 Int.max 表示拒绝该跳转
    private func requiredConfirmations(targetLine: Int, confidence: Double, isBackward: Bool) -> Int {
        if isBackward {
            // 回退跳转更保守：必须高置信，且仍需连续确认
            return confidence >= backwardJumpThreshold ? max(2, requiredConsecutiveMatches) : Int.max
        }

        // 前进方向：顺唱小步推进（+1/+2 行）立即跟随
        let delta = currentLineIndex >= 0 ? targetLine - currentLineIndex : targetLine
        if delta >= 1 && delta <= 2 {
            return 1
        }
        if confidence >= highConfidenceThreshold {
            return 1                                  // 大跨度但高置信
        }
        return max(2, requiredConsecutiveMatches)     // 大跨度中置信，需确认
    }

    // MARK: - 匹配算法

    struct MatchResult {
        let lineIndex: Int
        let confidence: Double
        let matchedText: String
    }

    /// 在歌词搜索窗口中找到最佳匹配行
    private func findBestMatch(recognizedText: String) -> MatchResult? {
        guard !lyrics.isEmpty && !recognizedText.isEmpty else { return nil }

        let searchText = recognizedText.lowercased()
        let centerLine = max(0, currentLineIndex)

        // 冷启动（尚无当前行）时全局搜索以获取初始位置；否则使用方向窗口
        let coldStart = currentLineIndex < 0
        let startLine = coldStart ? 0 : max(0, centerLine - backwardWindow)
        let endLine = coldStart ? lyrics.count - 1 : min(lyrics.count - 1, centerLine + forwardWindow)
        guard startLine <= endLine else { return nil }

        var bestMatch: MatchResult?
        var bestScore: Double = 0

        for i in startLine...endLine {
            let lyricText = cleanupText(lyrics[i].text).lowercased()
            guard !lyricText.isEmpty else { continue }

            let score = similarity(searchText, lyricText)
            guard score > 0 else { continue }

            // 方向加权：近处优先，回退额外惩罚（鼓励顺唱前进）。冷启动位置未知，不加权。
            var weight = 1.0
            if !coldStart {
                let delta = i - centerLine
                let dist = abs(delta)
                weight = 1.0 - Double(dist) * 0.015          // 基础距离惩罚 1.5%/行
                if delta < 0 { weight -= Double(dist) * 0.03 }   // 回退再罚 3%/行
                weight = max(0.55, weight)
            }

            let finalScore = score * weight
            if finalScore > bestScore {
                bestScore = finalScore
                bestMatch = MatchResult(lineIndex: i, confidence: min(1.0, finalScore), matchedText: lyricText)
            }
        }

        return bestMatch
    }

    // MARK: - 相似度评分

    /// 综合相似度：以有序匹配为主，无序字符重叠仅作弱辅助
    private func similarity(_ a: String, _ b: String) -> Double {
        let lcs = lcsRatio(a, b)
        let contains = containsRatio(a, b)
        let overlap = characterOverlapRatio(a, b)

        // 有序匹配为主，无序重叠（容易虚高）只作弱保底
        let ordered = max(lcs, contains * 0.95)
        return max(ordered, overlap * 0.6)
    }

    /// 最长公共子序列比率（带短匹配可信度折扣）
    private func lcsRatio(_ a: String, _ b: String) -> Double {
        let charsA = Array(a)
        let charsB = Array(b)
        let m = charsA.count
        let n = charsB.count
        guard m > 0 && n > 0 else { return 0 }

        // 空间优化的 LCS（只用两行）
        var prev = [Int](repeating: 0, count: n + 1)
        var curr = [Int](repeating: 0, count: n + 1)

        for i in 1...m {
            for j in 1...n {
                if charsA[i - 1] == charsB[j - 1] {
                    curr[j] = prev[j - 1] + 1
                } else {
                    curr[j] = max(prev[j], curr[j - 1])
                }
            }
            swap(&prev, &curr)
            for k in 0...n { curr[k] = 0 }
        }

        let lcsLen = prev[n]
        guard lcsLen > 0 else { return 0 }

        // 以较短串长度为分母（衡量“听到的内容有多少出现在该行”）
        let base = Double(lcsLen) / Double(min(m, n))
        // 短匹配折扣：匹配字符 < 4 时降低可信度，避免巧合命中
        let lengthConfidence = min(1.0, Double(lcsLen) / 4.0)
        return base * (0.7 + 0.3 * lengthConfidence)
    }

    /// 包含关系比率
    private func containsRatio(_ recognized: String, _ lyric: String) -> Double {
        if lyric.contains(recognized) || recognized.contains(lyric) {
            let shorter = min(recognized.count, lyric.count)
            let longer = max(recognized.count, lyric.count)
            guard longer > 0 else { return 0 }
            return Double(shorter) / Double(longer)
        }

        // 检查最长连续子串
        let maxSubLen = longestCommonSubstring(recognized, lyric)
        let shorter = min(recognized.count, lyric.count)
        guard shorter > 0 else { return 0 }
        return Double(maxSubLen) / Double(shorter)
    }

    /// 字符重叠率（不考虑顺序，看有多少共同字符）
    private func characterOverlapRatio(_ a: String, _ b: String) -> Double {
        let setA = Set(a)
        let setB = Set(b)
        let intersection = setA.intersection(setB)
        let smaller = min(setA.count, setB.count)
        guard smaller > 0 else { return 0 }
        return Double(intersection.count) / Double(smaller)
    }

    /// 最长公共子串长度
    private func longestCommonSubstring(_ a: String, _ b: String) -> Int {
        let charsA = Array(a)
        let charsB = Array(b)
        let m = charsA.count
        let n = charsB.count
        guard m > 0 && n > 0 else { return 0 }

        var prev = [Int](repeating: 0, count: n + 1)
        var curr = [Int](repeating: 0, count: n + 1)
        var maxLen = 0

        for i in 1...m {
            for j in 1...n {
                if charsA[i - 1] == charsB[j - 1] {
                    curr[j] = prev[j - 1] + 1
                    maxLen = max(maxLen, curr[j])
                } else {
                    curr[j] = 0
                }
            }
            swap(&prev, &curr)
            for k in 0...n { curr[k] = 0 }
        }

        return maxLen
    }

    // MARK: - 文本清理

    /// 清理文本：去除标点、空格、特殊字符，只保留有意义的文字
    private func cleanupText(_ text: String) -> String {
        let cleaned = text
            .replacingOccurrences(of: "[\\p{P}\\p{S}]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned
    }
}
