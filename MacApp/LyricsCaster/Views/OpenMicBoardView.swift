// OpenMicBoardView.swift
// Mac端 - 开放麦排麦看板（投影仪全屏显示，卡片式自适应布局）
//
// 数据来自 OpenMic App 推送的 AppState.openMicBoard。
// 卡片网格按歌曲数量自动适配行列（如 4首→2×2，10首→3×4，20首→4×5），铺满整屏。
// 与歌词投影互斥切换：ScreenManager.boardMode = true 时投影此视图。
// 不依赖、也不影响任何现有歌词投影逻辑。

import SwiftUI

struct OpenMicBoardView: View {
    @EnvironmentObject var appState: AppState

    // 下一位标签用色（自定义青色，兼容 macOS 11，避免 Color.cyan 的 12+ 限制）
    private let nextColor = Color(red: 0.30, green: 0.80, blue: 0.95)

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.05, green: 0.05, blue: 0.08),
                             Color(red: 0.10, green: 0.07, blue: 0.04)],
                    startPoint: .top, endPoint: .bottom
                )
                .ignoresSafeArea()

                if let board = appState.openMicBoard, !board.items.isEmpty {
                    content(board: board, geo: geo)

                    // 抽歌进行中：居中半透明呼吸大圆圈 + 倒计时（颜色由 App 设置端选择）
                    if let countdown = board.spinCountdown {
                        SpinCountdownOverlay(countdown: countdown,
                                             size: min(geo.size.width, geo.size.height) * 0.56,
                                             accent: Self.spinAccent(board.spinColor),
                                             opacityFactor: board.spinOpacity ?? 1.0)
                    }
                } else {
                    VStack(spacing: geo.size.height * 0.03) {
                        Image(systemName: "music.mic")
                            .font(.system(size: geo.size.height * 0.12))
                            .foregroundColor(.orange.opacity(0.7))
                        Text("等待排麦…")
                            .font(.system(size: geo.size.height * 0.05, weight: .semibold))
                            .foregroundColor(.white.opacity(0.55))
                    }
                }
            }
        }
    }

    // MARK: - 主体

    private func content(board: OpenMicQueuePayload, geo: GeometryProxy) -> some View {
        let pad = geo.size.width * 0.035
        let gap = geo.size.height * 0.018
        let headerH = geo.size.height * 0.15
        let footerH = geo.size.height * 0.07

        let gridW = geo.size.width - pad * 2
        let gridH = geo.size.height - headerH - footerH - pad * 2 - gap * 2

        let cols = bestColumns(count: board.items.count, width: gridW, height: gridH)
        let rows = Int(ceil(Double(board.items.count) / Double(cols)))
        let cellH = gridH / CGFloat(max(rows, 1))

        // 将卡片按列数分块成行
        let chunks: [[OpenMicBoardItem]] = stride(from: 0, to: board.items.count, by: cols).map {
            Array(board.items[$0..<min($0 + cols, board.items.count)])
        }

        return VStack(spacing: gap) {
            header(board: board, geo: geo, height: headerH)

            // 抽歌时仅高亮卡片状态在变；预先取出仅卡片需要的标量，
            // 配合 OpenMicCard 的 Equatable，让未变化的卡片整帧跳过重绘。
            let spinning = board.spinHighlightId != nil
            let highlightId = spinning ? board.spinHighlightId : board.onStageId
            let nextId = spinning ? nil : board.nextId

            VStack(spacing: gap) {
                ForEach(chunks.indices, id: \.self) { ri in
                    HStack(spacing: gap) {
                        ForEach(chunks[ri]) { item in
                            OpenMicCard(item: item,
                                        isOnStage: item.id == highlightId,
                                        isNext: item.id == nextId,
                                        cellH: cellH,
                                        nextColor: nextColor)
                                .equatable()
                        }
                        // 最后一行不足列数时用透明占位填充，保持卡片等宽
                        if chunks[ri].count < cols {
                            ForEach(0..<(cols - chunks[ri].count), id: \.self) { _ in
                                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            footer(board: board, geo: geo, height: footerH)
        }
        .padding(pad)
    }

    /// 按卡片数量与可用区域，选出让卡片宽高比最接近目标的列数
    private func bestColumns(count: Int, width: CGFloat, height: CGFloat) -> Int {
        guard count > 1, width > 0, height > 0 else { return max(count, 1) }
        let targetAspect: CGFloat = 2.4   // 卡片理想 宽:高
        var best = 1
        var bestScore = CGFloat.greatestFiniteMagnitude
        for c in 1...count {
            let r = ceil(Double(count) / Double(c))
            let cellW = width / CGFloat(c)
            let cellH = height / CGFloat(r)
            guard cellH > 0 else { continue }
            let score = abs(cellW / cellH - targetAspect)
            if score < bestScore {
                bestScore = score
                best = c
            }
        }
        return best
    }

    // MARK: - 头部

    private func header(board: OpenMicQueuePayload, geo: GeometryProxy, height: CGFloat) -> some View {
        HStack(alignment: .center, spacing: height * 0.4) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: height * 0.18) {
                    Text(board.title.isEmpty ? "今晚开放麦" : board.title)
                        .font(.system(size: height * 0.5, weight: .heavy))
                        .foregroundColor(.white)
                    let sub = (board.subtitle?.isEmpty == false) ? board.subtitle! : "随机抽歌上场，每桌一人"
                    Text(sub)
                        .font(.system(size: height * 0.22, weight: .semibold))
                        .foregroundColor(.orange.opacity(0.95))
                }
                Text("排麦顺序")
                    .font(.system(size: height * 0.2, weight: .medium))
                    .foregroundColor(.orange.opacity(0.85))
            }
            Spacer()
            if let dc = board.drawCount {
                headerStat(value: drawCountText(count: dc, max: board.maxDraws),
                           label: "已抽", color: Color(red: 0.72, green: 0.55, blue: 0.98), height: height)
            }
            headerStat(value: "\(board.sungCount)/\(board.totalCount)",
                       label: "已唱", color: .white, height: height)
        }
        .frame(height: height)
    }

    private func headerStat(value: String, label: String, color: Color, height: CGFloat) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: height * 0.34, weight: .bold).monospacedDigit())
                .foregroundColor(color)
            Text(label)
                .font(.system(size: height * 0.16))
                .foregroundColor(.white.opacity(0.6))
        }
    }

    /// 已抽次数文本：有上限显示 "已抽/上限"，否则只显示已抽
    private func drawCountText(count: Int, max: Int?) -> String {
        if let m = max, m > 0 { return "\(count)/\(m)" }
        return "\(count)"
    }

    // MARK: - 抽歌倒计时呼吸圆圈（覆盖在卡片网格之上，半透明可透出底下跳动的高亮）

    /// App 传来的颜色名 → 投影用色
    static func spinAccent(_ name: String?) -> Color {
        switch name {
        case "orange": return Color(red: 1.00, green: 0.62, blue: 0.20)
        case "blue":   return Color(red: 0.35, green: 0.65, blue: 1.00)
        case "green":  return Color(red: 0.30, green: 0.90, blue: 0.55)
        case "red":    return Color(red: 1.00, green: 0.35, blue: 0.35)
        case "gold":   return Color(red: 1.00, green: 0.80, blue: 0.15)
        default:       return Color(red: 0.72, green: 0.55, blue: 0.98)   // purple
        }
    }

    private struct SpinCountdownOverlay: View {
        let countdown: Int
        let size: CGFloat
        let accent: Color
        var opacityFactor: Double = 1.0   // App 设置端的透明度系数（0.2~1.0）

        @State private var breathe = false

        var body: some View {
            ZStack {
                // 外圈光晕
                Circle()
                    .fill(accent.opacity(0.10 * opacityFactor))
                    .frame(width: size * 1.18, height: size * 1.18)
                // 主圆：半透明填充 + 描边
                Circle()
                    .fill(accent.opacity(0.18 * opacityFactor))
                Circle()
                    .stroke(accent.opacity(0.75 * opacityFactor), lineWidth: max(3, size * 0.012))

                VStack(spacing: size * 0.015) {
                    Text("\(countdown)")
                        .font(.system(size: size * 0.42, weight: .heavy).monospacedDigit())
                        .foregroundColor(.white.opacity(0.55 + 0.45 * opacityFactor))
                        .shadow(color: accent.opacity(0.8 * opacityFactor), radius: size * 0.04)
                    Text("随机抽歌中…")
                        .font(.system(size: size * 0.085, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9 * max(opacityFactor, 0.6)))
                }
            }
            .frame(width: size, height: size)
            .scaleEffect(breathe ? 1.07 : 0.94)
            .onAppear {
                withAnimation(Animation.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                    breathe = true
                }
            }
            .allowsHitTesting(false)
        }
    }

    // MARK: - 底部进度

    private func footer(board: OpenMicQueuePayload, geo: GeometryProxy, height: CGFloat) -> some View {
        let progress = board.totalCount == 0 ? 0 : Double(board.sungCount) / Double(board.totalCount)
        return VStack(spacing: height * 0.18) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(Color.green)
                        .frame(width: g.size.width * CGFloat(progress))
                }
            }
            .frame(height: height * 0.32)

            Text("已唱 \(board.sungCount) · 待唱 \(board.totalCount - board.sungCount) · 共 \(board.totalCount)")
                .font(.system(size: height * 0.34, weight: .medium))
                .foregroundColor(.white.opacity(0.7))
        }
        .frame(height: height)
    }
}

// MARK: - 单张卡片（Equatable：抽歌时只重绘高亮变化的卡片，整屏其余卡片跳过重绘）

private struct OpenMicCard: View, Equatable {
    let item: OpenMicBoardItem
    let isOnStage: Bool
    let isNext: Bool
    let cellH: CGFloat
    let nextColor: Color

    // 仅比较影响外观的标量；相等则 SwiftUI 跳过本卡片整帧重绘。
    static func == (lhs: OpenMicCard, rhs: OpenMicCard) -> Bool {
        lhs.item == rhs.item &&
        lhs.isOnStage == rhs.isOnStage &&
        lhs.isNext == rhs.isNext &&
        lhs.cellH == rhs.cellH
    }

    var body: some View {
        let songFont = max(22, cellH * 0.42)        // 歌名为主角，放大
        let metaFont = max(10, cellH * 0.135)       // 次要信息缩小
        let corner = cellH * 0.14

        return VStack(spacing: cellH * 0.05) {
            // 顶部次要信息：序号 · 桌号 · 状态
            HStack(spacing: cellH * 0.1) {
                ZStack {
                    Circle()
                        .fill(item.isSung ? Color.green.opacity(0.28)
                              : (isOnStage ? Color.orange : Color.white.opacity(0.12)))
                        .frame(width: cellH * 0.3, height: cellH * 0.3)
                    if item.isSung {
                        Image(systemName: "checkmark")
                            .font(.system(size: metaFont * 0.95, weight: .bold))
                            .foregroundColor(.green)
                    } else {
                        Text("\(item.order)")
                            .font(.system(size: metaFont * 0.95, weight: .bold).monospacedDigit())
                            .foregroundColor(isOnStage ? .black : .white.opacity(0.85))
                    }
                }

                Text("桌\(item.table.isEmpty ? "—" : item.table)")
                    .font(.system(size: metaFont, weight: .semibold))
                    .foregroundColor(.orange.opacity(0.9))

                Spacer(minLength: 0)

                statusBadge(font: metaFont)
            }

            // 主角：歌名，居中放大、铺满卡片主体
            Text(item.song)
                .font(.system(size: songFont, weight: .heavy))
                .foregroundColor(item.isSung ? .white.opacity(0.45) : .white)
                .strikethrough(item.isSung, color: .white.opacity(0.45))
                .lineLimit(3)
                .minimumScaleFactor(0.35)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(cellH * 0.14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: corner)
                .fill(isOnStage ? Color.orange.opacity(0.22)
                      : (item.isSung ? Color.white.opacity(0.04) : Color.white.opacity(0.07)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: corner)
                .stroke(isOnStage ? Color.orange : Color.clear, lineWidth: max(2, cellH * 0.02))
        )
    }

    @ViewBuilder
    private func statusBadge(font: CGFloat) -> some View {
        if item.isSung {
            Text("已唱")
                .font(.system(size: font * 0.92, weight: .bold))
                .foregroundColor(.green.opacity(0.95))
        } else if isOnStage {
            Label("上场", systemImage: "mic.fill")
                .font(.system(size: font * 0.96, weight: .heavy))
                .foregroundColor(.orange)
        } else if isNext {
            Text("下一位")
                .font(.system(size: font * 0.92, weight: .bold))
                .foregroundColor(nextColor)
        }
    }
}
