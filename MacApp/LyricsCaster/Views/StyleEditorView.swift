// StyleEditorView.swift
// Mac端 - 歌词样式编辑器
// 控制字体、颜色、背景、动画等所有视觉参数

import SwiftUI

struct StyleEditorView: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject private var fontManager = FontManager.shared
    @State private var showingBGPicker = false
    @State private var pendingTheme: ThemeInfo? = nil  // 待确认的主题
    @State private var fontImportMessage: String? = nil
    @State private var showThemeConfirm = false

    // 动画预览状态
    @State private var previewCurrentLine: Int = 1       // 当前高亮行索引 (0-3)
    @State private var previewTimer: Timer? = nil
    @State private var karaokeProgress: CGFloat = 0      // 卡拉OK逐字进度 0~1
    @State private var karaokeTimer: Timer? = nil
    // 新动画预览状态
    @State private var previewPulseScale: CGFloat = 1.0
    @State private var previewWavePhase: Double = 0
    @State private var previewWaveTimer: Timer? = nil
    // 随机大小预览状态
    @State private var previewRandomSizeScale: CGFloat = 1.0
    @State private var previewRandomSizeOpacity: Double = 1.0
    @State private var previewRandomSizeBlur: CGFloat = 0
    @State private var previewRandomSizeEntryDone: Bool = true
    @State private var previewRandomSizeExitOpacity: Double = 0   // 上一行退场透明度
    @State private var previewRandomSizeExitOffset: CGFloat = 0   // 上一行退场偏移
    @State private var previewRandomSizeExitActive: Bool = false
    @State private var previewRandomSizePrevLine: Int = -1
    @State private var previewRandomSizeBreathe: Bool = false     // 放大字呼吸动画
    @State private var previewRandomSizeVersion: Int = 0          // 版本号防止闭包冲突
    // 动力学排版预览状态
    @State private var previewKTScale: CGFloat = 1.0              // 当前行弹入缩放
    @State private var previewKTOpacity: Double = 1.0             // 当前行弹入透明度
    @State private var previewKTVersion: Int = 0
    @State private var previewKTOffsetX: CGFloat = 0              // 水平滑入偏移
    @State private var previewKTOffsetY: CGFloat = 0              // 垂直滑入偏移
    @State private var previewKTBlur: CGFloat = 0                 // 运动模糊
    @State private var previewKTRotation: Double = 0              // Z轴旋转角度

    // 动感金句 预览状态
    @State private var previewKGReveal: CGFloat = 1
    @State private var previewKGScale: CGFloat = 1
    @State private var previewKGOpacity: Double = 1
    @State private var previewKGVersion: Int = 0

    // 霓虹脉冲 预览状态
    @State private var previewNPScale: CGFloat = 1
    @State private var previewNPOpacity: Double = 1
    @State private var previewNPRing: CGFloat = 1
    @State private var previewNPVersion: Int = 0
    private static let previewNeonPalette: [Color] = [
        Color(red: 0.22, green: 1.0, blue: 0.34), Color(red: 1.0, green: 0.18, blue: 0.62),
        Color(red: 0.20, green: 0.85, blue: 1.0), Color(red: 1.0, green: 0.55, blue: 0.10),
        Color(red: 1.0, green: 0.92, blue: 0.22), Color(red: 0.72, green: 0.42, blue: 1.0), Color.white
    ]
    // 民谣棠灼哥力作预览状态
    @State private var previewTZCharScales: [CGFloat] = []
    @State private var previewTZCharOpacities: [Double] = []
    @State private var previewTZCharOffsetYs: [CGFloat] = []
    @State private var previewTZVersion: Int = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // MARK: - 字体设置
                GroupBox(label: Text("字体设置")) {
                    VStack(alignment: .leading, spacing: 12) {
                        // 字体选择
                        HStack {
                            Text("字体:")
                                .frame(width: 60, alignment: .trailing)
                            Picker("", selection: $appState.style.fontName) {
                                // 系统内置字体
                                Section(header: Text("系统字体")) {
                                    Text("苹方").tag("PingFang SC")
                                    Text("华文黑体").tag("STHeiti")
                                    Text("华文宋体").tag("STSong")
                                    Text("华文楷体").tag("STKaiti")
                                    Text("Helvetica Neue").tag("Helvetica Neue")
                                    Text("Avenir Next").tag("Avenir Next")
                                    Text("SF Pro").tag(".AppleSystemUIFont")
                                }
                                // 用户导入的字体
                                if !fontManager.customFonts.isEmpty {
                                    Section(header: Text("导入字体")) {
                                        ForEach(fontManager.customFonts) { font in
                                            Text(font.displayName).tag(font.fontName)
                                        }
                                    }
                                }
                            }
                            .frame(width: 160)
                        }

                        // 导入字体按钮
                        HStack {
                            Text("")
                                .frame(width: 60)
                            Button(action: {
                                fontManager.importFont { success, message in
                                    fontImportMessage = message
                                    // 3秒后清除提示
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                                        if fontImportMessage == message { fontImportMessage = nil }
                                    }
                                }
                            }) {
                                Label("导入字体...", systemImage: "plus.circle")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)

                            if let msg = fontImportMessage {
                                Text(msg)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .transition(.opacity)
                            }

                            Spacer()

                            // 已导入字体管理
                            if !fontManager.customFonts.isEmpty {
                                Menu {
                                    ForEach(fontManager.customFonts) { font in
                                        Button(action: {
                                            // 如果当前正在使用该字体，切回默认
                                            if appState.style.fontName == font.fontName {
                                                appState.style.fontName = "PingFang SC"
                                            }
                                            fontManager.removeFont(font)
                                        }) {
                                            Label("删除 \(font.displayName)", systemImage: "trash")
                                                .foregroundColor(.red)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "gear")
                                        .font(.caption)
                                }
                                .menuStyle(.borderlessButton)
                                .frame(width: 24)
                            }
                        }

                        // 字号
                        HStack {
                            Text("字号:")
                                .frame(width: 60, alignment: .trailing)
                            Slider(value: $appState.style.fontSize, in: 20...200, step: 2)
                            Text("\(Int(appState.style.fontSize))pt")
                                .frame(width: 50)
                                .font(.system(.body, design: .monospaced))
                        }

                        // 字重
                        HStack {
                            Text("粗细:")
                                .frame(width: 60, alignment: .trailing)
                            Picker("", selection: $appState.style.fontWeight) {
                                ForEach(LyricsStyle.FontWeight.allCases, id: \.self) { w in
                                    Text(w.rawValue).tag(w)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                    .padding(.vertical, 4)
                }

                // MARK: - 颜色设置
                GroupBox(label: Text("颜色设置")) {
                    VStack(alignment: .leading, spacing: 12) {
                        // 当前行颜色
                        HStack {
                            Text("当前行:")
                                .frame(width: 80, alignment: .trailing)
                            ColorPicker("", selection: currentLineColorBinding)
                                .labelsHidden()
                            Toggle("发光效果", isOn: $appState.style.currentLineGlow)
                        }

                        // 其他行颜色
                        HStack {
                            Text("待唱行:")
                                .frame(width: 80, alignment: .trailing)
                            ColorPicker("", selection: otherLineColorBinding)
                                .labelsHidden()
                        }

                        // 已唱行颜色
                        HStack {
                            Text("已唱行:")
                                .frame(width: 80, alignment: .trailing)
                            ColorPicker("", selection: pastLineColorBinding)
                                .labelsHidden()
                        }
                    }
                    .padding(.vertical, 4)
                }

                // MARK: - 背景设置
                GroupBox(label: Text("背景设置")) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("类型:")
                                .frame(width: 80, alignment: .trailing)
                            Picker("", selection: $appState.style.backgroundMode) {
                                ForEach(LyricsStyle.BackgroundMode.allCases, id: \.self) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 180)
                        }

                        if appState.style.backgroundMode == .solidColor {
                            HStack {
                                Text("背景色:")
                                    .frame(width: 80, alignment: .trailing)
                                ColorPicker("", selection: bgColorBinding)
                                    .labelsHidden()
                            }

                            HStack {
                                Text("透明度:")
                                    .frame(width: 80, alignment: .trailing)
                                Slider(value: $appState.style.backgroundOpacity, in: 0...1)
                                Text("\(Int(appState.style.backgroundOpacity * 100))%")
                                    .frame(width: 40)
                                    .font(.system(.body, design: .monospaced))
                            }

                            HStack {
                                Text("预设:")
                                    .frame(width: 80, alignment: .trailing)
                                Button("纯黑") { applyPresetBG(r: 0, g: 0, b: 0) }
                                Button("深蓝") { applyPresetBG(r: 0.05, g: 0.05, b: 0.2) }
                                Button("深紫") { applyPresetBG(r: 0.15, g: 0.05, b: 0.2) }
                                Button("深红") { applyPresetBG(r: 0.2, g: 0.02, b: 0.02) }
                            }
                        } else {
                            HStack {
                                Text("背景动画:")
                                    .frame(width: 80, alignment: .trailing)
                                Picker("", selection: $appState.style.backgroundAnimation) {
                                    ForEach(LyricsStyle.BackgroundAnimationType.allCases, id: \.self) { animation in
                                        Text(animation.rawValue).tag(animation)
                                    }
                                }
                                .frame(width: 160)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                // MARK: - 歌词动画设置
                GroupBox(label: Text("歌词动画设置")) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("普通投影:")
                                .frame(width: 80, alignment: .trailing)
                            Picker("", selection: $appState.style.animationStyle) {
                                ForEach(LyricsStyle.AnimationStyleType.selectable, id: \.self) { s in
                                    Text(s.rawValue).tag(s)
                                }
                            }
                            .frame(width: 160)
                        }

                        HStack {
                            Text("速度:")
                                .frame(width: 80, alignment: .trailing)
                            Slider(value: $appState.style.animationSpeed, in: 0.1...1.0)
                            Text(appState.style.animationSpeed < 0.4 ? "慢" : appState.style.animationSpeed < 0.7 ? "中" : "快")
                                .frame(width: 30)
                        }

                        Divider()

                        HStack {
                            Text("A60冰屏:")
                                .frame(width: 80, alignment: .trailing)
                            Picker("", selection: $appState.style.a60AnimationStyle) {
                                ForEach(LyricsStyle.A60AnimationStyleType.allCases, id: \.self) { style in
                                    Text(style.rawValue).tag(style)
                                }
                            }
                            .frame(width: 160)
                        }

                        HStack {
                            Text("A60速度:")
                                .frame(width: 80, alignment: .trailing)
                            Slider(value: $appState.style.a60AnimationSpeed, in: 0.1...1.0)
                            Text(appState.style.a60AnimationSpeed < 0.4 ? "慢" : appState.style.a60AnimationSpeed < 0.7 ? "中" : "快")
                                .frame(width: 30)
                        }

                        // MARK: 动画效果预览
                        animationPreviewBox
                    }
                    .padding(.vertical, 4)
                }

                // MARK: - 布局设置
                GroupBox(label: Text("布局设置")) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("对齐:")
                                .frame(width: 80, alignment: .trailing)
                            Picker("", selection: $appState.style.alignment) {
                                ForEach(LyricsStyle.TextAlignmentType.allCases, id: \.self) { a in
                                    Text(a.rawValue).tag(a)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        HStack {
                            Text("行间距:")
                                .frame(width: 80, alignment: .trailing)
                            Slider(value: $appState.style.lineSpacing, in: 5...50, step: 1)
                            Text("\(Int(appState.style.lineSpacing))")
                                .frame(width: 30)
                                .font(.system(.body, design: .monospaced))
                        }

                        HStack {
                            Text("可见行:")
                                .frame(width: 80, alignment: .trailing)
                            Stepper("\(appState.style.visibleLineCount) 行", value: $appState.style.visibleLineCount, in: 1...10)
                        }

                        HStack {
                            Text("边距:")
                                .frame(width: 80, alignment: .trailing)
                            Slider(value: $appState.style.padding, in: 10...100, step: 5)
                            Text("\(Int(appState.style.padding))")
                                .frame(width: 30)
                                .font(.system(.body, design: .monospaced))
                        }

                        Toggle("显示翻译", isOn: $appState.style.showTranslation)
                            .padding(.leading, 84)
                    }
                    .padding(.vertical, 4)
                }

                // MARK: - 一键主题（带预览）
                GroupBox(label: Text("一键主题")) {
                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 10),
                        GridItem(.flexible(), spacing: 10),
                        GridItem(.flexible(), spacing: 10)
                    ], spacing: 10) {
                        ForEach(Self.allThemes, id: \.name) { theme in
                            themePreviewCard(theme: theme)
                        }
                    }
                    .padding(.vertical, 4)
                }

            }
            .padding()
        }
        .alert(isPresented: $showThemeConfirm) {
            Alert(
                title: Text("切换主题"),
                message: Text(pendingTheme.map { "是否切换为「\($0.name)」主题？颜色、背景和动画将被更新，字体设置保持不变。" } ?? ""),
                primaryButton: .default(Text("使用该主题")) {
                    if let theme = pendingTheme {
                        applyTheme(theme.style)
                    }
                    pendingTheme = nil
                },
                secondaryButton: .cancel(Text("取消")) {
                    pendingTheme = nil
                }
            )
        }
    }

    // MARK: - 动画效果预览
    private let previewLines = ["窗外的麻雀在电线杆上多嘴", "你说这一句很有夏天的感觉", "手中的铅笔在纸上来来回回", "我用几行字形容你是我的谁"]

    private var animationPreviewBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("普通投影组合预览")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
            }

            // 预览区域
            ZStack {
                if appState.style.backgroundMode == .animation {
                    switch appState.effectiveBackgroundAnimation {
                    case .starrySky:
                        StarfieldBackground(compact: true)
                            .equatable()
                    case .snowfall:
                        SnowfallBackground(compact: true)
                            .equatable()
                    case .fallingLeaves:
                        FallingLeavesBackground(compact: true)
                            .equatable()
                    case .random:
                        StarfieldBackground(compact: true)
                            .equatable()
                    }
                } else {
                    appState.style.backgroundColor.color
                        .opacity(appState.style.backgroundOpacity)
                }

                let lyricAnimation = appState.style.effectiveLyricsAnimationStyle
                // randomSize / kineticTypo 模式使用独立布局
                if lyricAnimation == .randomSize {
                    previewRandomSizeLayout
                } else if lyricAnimation == .kineticGold {
                    previewKineticGoldLayout
                } else if lyricAnimation == .neonPulse {
                    previewNeonPulseLayout
                } else if lyricAnimation == .kineticTypo {
                    previewKineticTypoLayout
                } else if lyricAnimation == .tangzhuo {
                    previewTangzhuoLayout
                } else if lyricAnimation == .karaoke {
                    // karaoke 模式只显示当前行 + 下一行预告（与实际一致）
                    previewKaraokeLayout
                } else if lyricAnimation == .none {
                    // none 模式只显示当前行（与实际一致）
                    previewNoneLayout
                } else {
                    // scale / wave / pulse / float3D：多行列表布局
                    VStack(alignment: appState.style.alignment.horizontal, spacing: appState.style.lineSpacing * 0.4) {
                        ForEach(0..<previewLines.count, id: \.self) { i in
                            previewLineView(index: i, text: previewLines[i])
                        }
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 16)
                }
            }
            .frame(height: 140)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
            )

            a60AnimationPreviewBox
        }
        .onAppear { startPreviewTimer() }
        .onDisappear { stopPreviewTimer() }
        .onChange(of: appState.style.animationStyle) { _ in
            karaokeProgress = 0
            restartPreviewTimer()
        }
        .onChange(of: appState.style.animationSpeed) { _ in
            restartPreviewTimer()
        }
    }

    private var a60AnimationPreviewBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("A60冰屏歌词预览")
                .font(.caption)
                .foregroundColor(.secondary)

            ZStack {
                Color.black

                if previewCurrentLine >= 0 && previewCurrentLine < previewLines.count {
                    Text(previewLines[previewCurrentLine])
                        .font(.custom(appState.style.fontName, size: 16))
                        .fontWeight(appState.style.fontWeight.swiftUI)
                        .foregroundColor(appState.style.currentLineColor.color)
                        .shadow(
                            color: appState.style.currentLineGlow
                                ? appState.style.currentLineColor.color.opacity(0.65)
                                : .clear,
                            radius: appState.style.currentLineGlow ? 5 : 0
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(
                            "a60_preview_\(appState.style.a60AnimationStyle.rawValue)_\(previewCurrentLine)"
                        )
                        .transition(a60PreviewTransition)
                }
            }
            .frame(height: 72)
            .clipped()
            .overlay(
                Rectangle()
                    .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
            )
            .animation(a60PreviewAnimation, value: previewCurrentLine)
        }
    }

    private var a60PreviewTransition: AnyTransition {
        switch appState.style.a60AnimationStyle {
        case .none:
            return .identity
        case .fade:
            return .opacity
        case .horizontalSlide:
            return .asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity)
            )
        case .verticalSlide:
            return .asymmetric(
                insertion: .move(edge: .bottom).combined(with: .opacity),
                removal: .move(edge: .top).combined(with: .opacity)
            )
        }
    }

    private var a60PreviewAnimation: Animation? {
        guard appState.style.a60AnimationStyle != .none else { return nil }
        let duration = max(0.18, 0.95 - appState.style.a60AnimationSpeed * 0.65)
        return .easeInOut(duration: duration)
    }

    // MARK: - None 模式预览布局（只显示当前行）
    private var previewNoneLayout: some View {
        VStack(spacing: appState.style.lineSpacing * 0.4) {
            let style = appState.style
            let fontName = style.fontName
            let weight = style.fontWeight.swiftUI
            if previewCurrentLine >= 0 && previewCurrentLine < previewLines.count {
                Text(previewLines[previewCurrentLine])
                    .font(.custom(fontName, size: 16))
                    .fontWeight(weight)
                    .foregroundColor(style.currentLineColor.color)
                    .shadow(
                        color: style.currentLineGlow ? style.currentLineColor.color.opacity(0.6) : .clear,
                        radius: style.currentLineGlow ? 6 : 0
                    )
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Karaoke 模式预览布局（当前行 + 下一行预告）
    private var previewKaraokeLayout: some View {
        VStack(spacing: appState.style.lineSpacing * 0.6) {
            let style = appState.style
            let fontName = style.fontName
            let weight = style.fontWeight.swiftUI
            // 当前行（逐字填色）
            if previewCurrentLine >= 0 && previewCurrentLine < previewLines.count {
                karaokeLineView(text: previewLines[previewCurrentLine], fontName: fontName, weight: weight)
                    .shadow(
                        color: style.currentLineGlow ? style.currentLineColor.color.opacity(0.6) : .clear,
                        radius: style.currentLineGlow ? 6 : 0
                    )
            }
            // 下一行预告
            let nextIdx = (previewCurrentLine + 1) % previewLines.count
            Text(previewLines[nextIdx])
                .font(.custom(fontName, size: 13))
                .fontWeight(weight)
                .foregroundColor(style.otherLineColor.color)
                .opacity(0.4)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - RandomSize 模式预览布局（模拟实际 ZStack 布局）
    private var previewRandomSizeLayout: some View {
        let style = appState.style
        let fontName = style.fontName
        let weight = style.fontWeight.swiftUI

        return GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // === 退场动画层 ===
                if previewRandomSizeExitActive && previewRandomSizePrevLine >= 0 && previewRandomSizePrevLine < previewLines.count {
                    previewRandomSizeCharsView(
                        text: previewLines[previewRandomSizePrevLine],
                        seed: previewRandomSizePrevLine,
                        color: style.pastLineColor.color
                    )
                    .frame(width: w * 0.92)
                    .position(x: w * 0.5, y: h * 0.48)
                    .opacity(previewRandomSizeExitOpacity)
                    .offset(y: previewRandomSizeExitOffset)
                }

                // === 当前行 ===
                if previewCurrentLine >= 0 && previewCurrentLine < previewLines.count {
                    previewRandomSizeCharsView(
                        text: previewLines[previewCurrentLine],
                        seed: previewCurrentLine,
                        color: style.currentLineColor.color
                    )
                    .frame(width: w * 0.92)
                    .scaleEffect(previewRandomSizeScale)
                    .opacity(previewRandomSizeOpacity)
                    .blur(radius: previewRandomSizeBlur)
                    .position(x: w * 0.5, y: h * 0.45)
                    .shadow(
                        color: style.currentLineGlow ? style.currentLineColor.color.opacity(0.6) : .clear,
                        radius: style.currentLineGlow ? 6 : 0
                    )
                }

                // === 下一行预告 ===
                let nextIdx = (previewCurrentLine + 1) % previewLines.count
                Text(previewLines[nextIdx])
                    .font(.custom(fontName, size: 9))
                    .fontWeight(weight)
                    .foregroundColor(style.otherLineColor.color)
                    .shadow(color: .black.opacity(0.3), radius: 2, x: 1, y: 1)
                    .opacity(0.25)
                    .position(x: w * 0.5, y: h * 0.82)
                    .animation(.easeInOut(duration: 0.5), value: previewCurrentLine)
            }
        }
    }

    // MARK: - RandomSize 预览字符视图（模拟实际的分行+随机大小布局）
    @ViewBuilder
    private func previewRandomSizeCharsView(text: String, seed: Int, color: Color) -> some View {
        let style = appState.style
        let fontName = style.fontName
        let weight = style.fontWeight.swiftUI
        let chars = Array(text)
        let baseSize: CGFloat = 12  // 预览区域用较小字号

        // 分行逻辑（与实际一致）
        let segments = previewRandomSizeSplit(chars: chars, seed: seed)
        // 计算每字参数（与实际一致的放大/普通比例）
        let bigRatio: CGFloat = 2.2
        let normalRatio: CGFloat = 0.75
        let params: [(CGFloat, Bool)] = {
            var result: [(CGFloat, Bool)] = []
            for (si, segment) in segments.enumerated() {
                let rowSeed = seed * 7 + si * 3 + 1
                let bigIdx = abs(Int(sin(Double(rowSeed) * 3.7 + 1.2) * Double(segment.count))) % max(1, segment.count)
                for ci in 0..<segment.count {
                    let isBig = (ci == bigIdx)
                    let sz = isBig ? baseSize * bigRatio : baseSize * normalRatio
                    result.append((sz, isBig))
                }
            }
            return result
        }()

        // 交错对齐（与实际一致）
        let alignPattern: [Alignment] = [.leading, .trailing, .center, .trailing, .leading, .center]

        VStack(spacing: -baseSize * 0.1) {
            ForEach(0..<segments.count, id: \.self) { si in
                let segment = segments[si]
                let globalOffset = segments[0..<si].reduce(0) { $0 + $1.count }
                let alignIdx = (si + abs(seed)) % alignPattern.count
                let align = alignPattern[alignIdx]

                HStack(alignment: .center, spacing: 0) {
                    ForEach(0..<segment.count, id: \.self) { ci in
                        let gIdx = ci + globalOffset
                        let p = gIdx < params.count ? params[gIdx] : (baseSize, false)
                        let glowRadius: CGFloat = style.currentLineGlow ? (p.1 ? 8 : 4) : 0
                        let glowColor = style.currentLineGlow ? color.opacity(0.5) : Color.clear
                        // 放大字呼吸动画
                        let breatheScale: CGFloat = p.1 ? (previewRandomSizeBreathe ? 1.06 : 0.94) : 1.0
                        Text(String(segment[ci]))
                            .font(.custom(fontName, size: p.0))
                            .fontWeight(p.1 ? .bold : weight)
                            .foregroundColor(color)
                            .shadow(color: glowColor, radius: glowRadius)
                            .shadow(color: .black.opacity(0.7), radius: 1, x: 1, y: 1.5)
                            .shadow(color: .black.opacity(0.35), radius: 3, x: 1.5, y: 2.5)
                            .scaleEffect(breatheScale)
                    }
                }
                .frame(maxWidth: .infinity, alignment: align)
            }
        }
    }

    // 预览用分行函数（与实际 randomSizeSplitLine 一致）
    private func previewRandomSizeSplit(chars: [Character], seed: Int) -> [[Character]] {
        let total = chars.count
        guard total > 0 else { return [chars] }
        let charsPerRow = max(3, min(8, total / 2 + (abs(seed) % 2)))
        if total <= charsPerRow { return [chars] }

        var result: [[Character]] = []
        var start = 0
        var lineIdx = 0
        while start < total {
            let jitter = (lineIdx == 0) ? 0 : ((seed + lineIdx) % 3 - 1)
            let count = max(2, charsPerRow + jitter)
            let end = min(total, start + count)
            result.append(Array(chars[start..<end]))
            start = end
            lineIdx += 1
        }
        return result
    }

    // MARK: - KineticTypo 动力学排版预览布局（整行方向性滑入 + 旧行飞角落）
    // 预览用滑入方向
    private static let previewKTDirs: [(dx: CGFloat, dy: CGFloat)] = [
        ( 1.0,  0.0), (-1.0, 0.0), (0.0, 0.8), (0.0, -0.8),
        ( 0.8,  0.5), (-0.8, 0.5), (0.8, -0.5), (-0.8, -0.5),
    ]

    // MARK: - 霓虹脉冲 预览（霓虹色 + 发光 + 光圈 + 弹跳）
    private var previewNeonPulseLayout: some View {
        let style = appState.style
        let color = Self.previewNeonPalette[abs(previewCurrentLine) % Self.previewNeonPalette.count]
        return GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                Circle()
                    .stroke(color, lineWidth: 1.5)
                    .frame(width: h * 0.34, height: h * 0.34)
                    .shadow(color: color.opacity(0.8), radius: 4)
                    .scaleEffect(previewNPRing)
                    .opacity(Double(min(1, previewNPRing)) * 0.18)
                    .position(x: w * 0.28, y: h * 0.66)
                if previewCurrentLine >= 0 && previewCurrentLine < previewLines.count {
                    previewNPBlock(text: previewLines[previewCurrentLine], color: color, seed: previewCurrentLine, style: style, w: w)
                        .scaleEffect(previewNPScale)
                        .opacity(previewNPOpacity)
                        .position(x: w * 0.5, y: h * 0.5)
                }
            }
        }
    }

    private func previewNPBlock(text: String, color: Color, seed: Int, style: LyricsStyle, w: CGFloat) -> some View {
        let tokens = kgPvTokenize(text)
        let count = tokens.count
        let cnt = max(1, count)
        let base: CGFloat = 14
        let bigRatio: CGFloat = cnt <= 3 ? 1.7 : (cnt <= 6 ? 1.4 : 1.2)
        let normalRatio: CGFloat = 0.82
        let bigIdx = count == 0 ? -1 : abs(seed &* 2654435761 &+ count) % count
        func tokSize(_ i: Int) -> CGFloat { i == bigIdx ? base * bigRatio : base * normalRatio }
        func tokW(_ i: Int) -> CGFloat {
            var ww: CGFloat = 0
            for ch in tokens[i] { ww += kgPvIsCJK(ch) ? tokSize(i) * 1.02 : tokSize(i) * 0.6 }
            return ww + tokSize(i) * 0.32
        }
        let safeW = w * 0.9
        var rows: [[Int]] = []; var cur: [Int] = []; var curW: CGFloat = 0
        for i in 0..<count {
            let tw = tokW(i)
            if !cur.isEmpty && curW + tw > safeW { rows.append(cur); cur = []; curW = 0 }
            cur.append(i); curW += tw
        }
        if !cur.isEmpty { rows.append(cur) }
        return VStack(spacing: -base * 0.04) {
            ForEach(Array(rows.enumerated()), id: \.offset) { item in
                let row = item.element
                let rowW = row.reduce(CGFloat(0)) { $0 + tokW($1) }
                let sc = rowW > safeW ? safeW / rowW : 1.0
                HStack(alignment: .lastTextBaseline, spacing: base * 0.16) {
                    ForEach(row, id: \.self) { i in
                        Text(tokens[i])
                            .font(.custom(style.fontName, size: tokSize(i)))
                            .fontWeight(style.fontWeight.swiftUI)
                            .foregroundColor(color)
                            .shadow(color: color.opacity(0.9), radius: i == bigIdx ? 6 : 4)
                    }
                }
                .scaleEffect(sc)
            }
        }
    }

    private func startPreviewNeonPulseAnimation() {
        previewNPVersion += 1
        previewNPScale = 0.3; previewNPOpacity = 0; previewNPRing = 0
        withAnimation(.spring(response: 0.5, dampingFraction: 0.45)) { previewNPScale = 1; previewNPOpacity = 1 }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.5)) { previewNPRing = 1 }
    }

    // MARK: - 动感金句 预览（金白错落 + 左→右扫光揭示）
    private var previewKineticGoldLayout: some View {
        let style = appState.style
        return GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                if previewCurrentLine >= 0 && previewCurrentLine < previewLines.count {
                    previewKGBlock(text: previewLines[previewCurrentLine], seed: previewCurrentLine, style: style, w: w)
                        .scaleEffect(previewKGScale)
                        .opacity(previewKGOpacity)
                        .mask(
                            GeometryReader { mg in
                                HStack(spacing: 0) {
                                    Rectangle().frame(width: mg.size.width * min(1, max(0, previewKGReveal)))
                                    Spacer(minLength: 0)
                                }
                            }
                        )
                        .position(x: w * 0.5, y: h * 0.5)
                }
            }
        }
    }

    private func kgPvIsCJK(_ ch: Character) -> Bool {
        guard let s = ch.unicodeScalars.first?.value else { return false }
        return (s >= 0x4E00 && s <= 0x9FFF) || (s >= 0x3400 && s <= 0x4DBF)
    }
    private func kgPvTokenize(_ text: String) -> [String] {
        var tokens: [String] = []; var buf = ""
        func flush() { if !buf.isEmpty { tokens.append(buf); buf = "" } }
        for ch in text {
            if ch == " " { flush() }
            else if kgPvIsCJK(ch) { flush(); tokens.append(String(ch)) }
            else { buf.append(ch) }
        }
        flush(); return tokens
    }

    private func previewKGBlock(text: String, seed: Int, style: LyricsStyle, w: CGFloat) -> some View {
        let tokens = kgPvTokenize(text)
        let count = tokens.count
        let cnt = max(1, count)
        let base: CGFloat = 13
        let bigRatio: CGFloat = cnt <= 3 ? 2.0 : (cnt <= 5 ? 1.6 : (cnt <= 8 ? 1.35 : 1.15))
        let normalRatio: CGFloat = 0.74
        let bigIdx = count == 0 ? -1 : abs(seed &* 2654435761 &+ count) % count
        let goldColor = style.currentLineColor.color
        func tokSize(_ i: Int) -> CGFloat { i == bigIdx ? base * bigRatio : base * normalRatio }
        let secondGold = count <= 1 ? -1 : (bigIdx == 0 ? count - 1 : 0)
        func tokGold(_ i: Int) -> Bool { i == bigIdx || i == secondGold }
        func tokW(_ i: Int) -> CGFloat {
            var ww: CGFloat = 0
            for ch in tokens[i] { ww += kgPvIsCJK(ch) ? tokSize(i) * 1.02 : tokSize(i) * 0.6 }
            return ww + tokSize(i) * 0.3
        }
        let safeW = w * 0.9
        var rows: [[Int]] = []; var cur: [Int] = []; var curW: CGFloat = 0
        for i in 0..<count {
            let tw = tokW(i)
            if !cur.isEmpty && curW + tw > safeW { rows.append(cur); cur = []; curW = 0 }
            cur.append(i); curW += tw
        }
        if !cur.isEmpty { rows.append(cur) }

        return VStack(spacing: base * 0.05) {
            ForEach(Array(rows.enumerated()), id: \.offset) { item in
                let row = item.element
                let rowW = row.reduce(CGFloat(0)) { $0 + tokW($1) }
                let sc = rowW > safeW ? safeW / rowW : 1.0
                HStack(alignment: .lastTextBaseline, spacing: base * 0.14) {
                    ForEach(row, id: \.self) { i in
                        Text(tokens[i])
                            .font(.custom(style.fontName, size: tokSize(i)))
                            .fontWeight(style.fontWeight.swiftUI)
                            .foregroundColor(tokGold(i) ? goldColor : .white)
                            .shadow(color: .black.opacity(0.6), radius: 1, x: 0.5, y: 1)
                    }
                }
                .scaleEffect(sc)
            }
        }
    }

    private func startPreviewKineticGoldAnimation() {
        previewKGVersion += 1
        previewKGReveal = 0; previewKGScale = 0.9; previewKGOpacity = 0
        withAnimation(.easeOut(duration: 0.35)) { previewKGScale = 1; previewKGOpacity = 1 }
        withAnimation(.easeInOut(duration: 0.6)) { previewKGReveal = 1.15 }
    }

    private var previewKineticTypoLayout: some View {
        let style = appState.style
        let fontName = style.fontName

        // 旧行角落位置
        let cornerPositions: [(x: CGFloat, y: CGFloat, fScale: CGFloat, rot: Double)] = [
            (0.15, 0.14, 0.30, -3.0),
            (0.85, 0.14, 0.26,  3.0),
            (0.15, 0.86, 0.22,  2.5),
        ]

        return GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // 旧行（飞到角落的小字）
                ForEach(2..<min(previewLines.count, 5), id: \.self) { i in
                    let displayIdx = (previewCurrentLine - i + previewLines.count) % previewLines.count
                    let text = previewLines[displayIdx]
                    let cornerIdx = min(i - 2, cornerPositions.count - 1)
                    let corner = cornerPositions[cornerIdx]
                    let color = style.pastLineColor.color
                    let baseFontSize: CGFloat = 14

                    Text(text)
                        .font(.custom(fontName, size: baseFontSize * corner.fScale))
                        .fontWeight(style.fontWeight.swiftUI)
                        .foregroundColor(color)
                        .shadow(color: color.opacity(0.3), radius: 3)
                        .shadow(color: .black.opacity(0.5), radius: 1, x: 1, y: 1)
                        .rotationEffect(.degrees(corner.rot))
                        .opacity(max(0.15, 0.35 - Double(i - 2) * 0.1))
                        .position(x: corner.x * w, y: corner.y * h)
                }

                // 当前行（全局颜色 + 发光 + 方向滑入 + 自动换行）
                let currentText = previewLines[previewCurrentLine]
                let baseFontSize: CGFloat = 14
                let currentColor = style.currentLineColor.color

                Text(currentText)
                    .font(.custom(fontName, size: baseFontSize))
                    .fontWeight(style.fontWeight.swiftUI)
                    .foregroundColor(currentColor)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .frame(maxWidth: w * 0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: style.currentLineGlow ? currentColor.opacity(0.9) : .clear,
                            radius: style.currentLineGlow ? 5 : 0)
                    .shadow(color: .black.opacity(0.6), radius: 1, x: 1, y: 1.5)
                .scaleEffect(previewKTScale)
                .opacity(previewKTOpacity)
                .blur(radius: previewKTBlur)
                .rotationEffect(.degrees(previewKTRotation))
                .rotation3DEffect(
                    .degrees(Double(previewKTOffsetX) * 0.12),
                    axis: (x: 0, y: 1, z: 0),
                    perspective: 0.4
                )
                .rotation3DEffect(
                    .degrees(Double(previewKTOffsetY) * 0.15),
                    axis: (x: 1, y: 0, z: 0),
                    perspective: 0.4
                )
                .offset(x: previewKTOffsetX, y: previewKTOffsetY)
                .position(x: w * 0.5, y: h * 0.42)
            }
        }
    }

    private func startPreviewKineticTypoAnimation() {
        previewKTVersion += 1
        let version = previewKTVersion

        // 选择随机滑入方向
        let dirIdx = abs(previewCurrentLine * 37 + 13) % Self.previewKTDirs.count
        let dir = Self.previewKTDirs[dirIdx]

        // 初始状态：可见 + 大角度Z轴旋转 + 偏移
        let rotDir: Double = dir.dx > 0 ? 1.0 : -1.0
        previewKTOffsetX = dir.dx * 150
        previewKTOffsetY = dir.dy * 90
        previewKTScale = 0.50
        previewKTOpacity = 0.75                          // 入场就可见（旋转才看得到）
        previewKTBlur = 5
        previewKTRotation = rotDir * 35                  // 大角度倾斜

        // Z轴旋转 + 3D弹簧入场
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [self] in
            guard previewKTVersion == version else { return }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.65, blendDuration: 0.05)) {
                previewKTOffsetX = 0
                previewKTOffsetY = 0
                previewKTScale = 1.0
                previewKTOpacity = 1.0
                previewKTBlur = 0
                previewKTRotation = 0
            }
        }
    }

    // MARK: - 民谣棠灼哥力作预览

    private var previewTangzhuoLayout: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let style = appState.style
            let fontName = style.fontName
            let baseFontSize: CGFloat = 13
            let currentText = previewLines[previewCurrentLine]
            let chars = Array(currentText)
            let color = style.currentLineColor.color

            ZStack {
                // 当前行逐字显示
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(0..<chars.count, id: \.self) { i in
                        let hash = abs(i * 31 + previewCurrentLine * 17 + 7)
                        let bucket = hash % 10
                        let sizeMultiplier: CGFloat = bucket < 3 ? (1.4 + CGFloat(hash % 5) * 0.1) : 0.9
                        let charSize = baseFontSize * sizeMultiplier
                        let isLarge = sizeMultiplier > 1.2

                        Text(String(chars[i]))
                            .font(.custom(fontName, size: charSize))
                            .fontWeight(isLarge ? .bold : style.fontWeight.swiftUI)
                            .foregroundColor(color)
                            .shadow(color: isLarge && style.currentLineGlow ? color.opacity(0.7) : .clear,
                                    radius: isLarge && style.currentLineGlow ? 4 : 0)
                            .shadow(color: .black.opacity(0.5), radius: 1, x: 1, y: 1)
                            .scaleEffect(i < previewTZCharScales.count ? previewTZCharScales[i] : 1.0)
                            .opacity(i < previewTZCharOpacities.count ? previewTZCharOpacities[i] : 1.0)
                            .offset(y: i < previewTZCharOffsetYs.count ? previewTZCharOffsetYs[i] : 0)
                    }
                }
                .position(x: w * 0.5, y: h * 0.42)

                // 下一行预告
                let nextIdx = (previewCurrentLine + 1) % previewLines.count
                Text(previewLines[nextIdx])
                    .font(.custom(fontName, size: baseFontSize * 0.55))
                    .fontWeight(style.fontWeight.swiftUI)
                    .foregroundColor(style.otherLineColor.color)
                    .opacity(0.2)
                    .position(x: w * 0.5, y: h * 0.82)
            }
        }
    }

    private func startPreviewTangzhuoAnimation() {
        previewTZVersion += 1
        let version = previewTZVersion

        let currentText = previewLines[previewCurrentLine]
        let count = currentText.count

        // 初始化隐藏
        previewTZCharScales = Array(repeating: 0.0, count: count)
        previewTZCharOpacities = Array(repeating: 0.0, count: count)
        previewTZCharOffsetYs = Array(repeating: 20.0, count: count)

        // 逐字弹入
        let charDelay: Double = min(0.05, 1.0 / Double(max(1, count)))
        for i in 0..<count {
            let delay = Double(i) * charDelay
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.02) { [self] in
                guard previewTZVersion == version else { return }
                guard i < previewTZCharScales.count else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.5, blendDuration: 0)) {
                    previewTZCharScales[i] = 1.0
                    previewTZCharOpacities[i] = 1.0
                    previewTZCharOffsetYs[i] = 0
                }
            }
        }
    }

    // MARK: - 多行模式的逐行预览视图（scale / wave / pulse / float3D）
    @ViewBuilder
    private func previewLineView(index: Int, text: String) -> some View {
        let isCurrent = index == previewCurrentLine
        let isPast = index < previewCurrentLine
        let style = appState.style
        let fontName = style.fontName
        let weight = style.fontWeight.swiftUI
        let animStyle = style.effectiveLyricsAnimationStyle
        let speed = style.animationSpeed

        Group {
            switch animStyle {
            case .scale:
                // 缩放高亮（与实际一致：current 1.15, others 0.85, spring 动画）
                Text(text)
                    .font(.custom(fontName, size: isCurrent ? 16 : 13))
                    .fontWeight(weight)
                    .foregroundColor(
                        isCurrent ? style.currentLineColor.color :
                        isPast ? style.pastLineColor.color :
                        style.otherLineColor.color
                    )
                    .scaleEffect(isCurrent ? 1.15 : 0.85)
                    .transition(.identity)
                    .animation(.spring(response: speed, dampingFraction: 0.7), value: previewCurrentLine)

            case .wave:
                // 波浪律动（与实际一致：x+y offset, scale 1.05/0.9, opacity 1.0/0.3/0.5）
                let relIdx = index - previewCurrentLine
                let yAmp: CGFloat = isCurrent ? 8 : 4
                let yOff = yAmp * CGFloat(sin(previewWavePhase + Double(relIdx) * 0.8))
                let xOff = (isCurrent ? 6 : 3) * CGFloat(cos(previewWavePhase + Double(relIdx) * 0.6))
                Text(text)
                    .font(.custom(fontName, size: isCurrent ? 16 : 13))
                    .fontWeight(weight)
                    .foregroundColor(
                        isCurrent ? style.currentLineColor.color :
                        isPast ? style.pastLineColor.color :
                        style.otherLineColor.color
                    )
                    .offset(x: xOff, y: yOff)
                    .scaleEffect(isCurrent ? 1.05 : 0.9)
                    .opacity(isCurrent ? 1.0 : (isPast ? 0.3 : 0.5))
                    .transition(.identity)
                    .animation(.easeInOut(duration: speed), value: previewCurrentLine)

            case .pulse:
                // 脉冲呼吸（与实际一致：pulseScale / 0.88, opacity 1.0/0.3/0.5）
                Text(text)
                    .font(.custom(fontName, size: isCurrent ? 16 : 13))
                    .fontWeight(weight)
                    .foregroundColor(
                        isCurrent ? style.currentLineColor.color :
                        isPast ? style.pastLineColor.color :
                        style.otherLineColor.color
                    )
                    .scaleEffect(isCurrent ? previewPulseScale : 0.88)
                    .opacity(isCurrent ? 1.0 : (isPast ? 0.3 : 0.5))
                    .transition(.identity)
                    .animation(.easeInOut(duration: speed * 0.5), value: previewCurrentLine)

            case .float3D:
                // 3D浮现（与实际一致：rotationX 12度, zOffset, scale 1.08/递减, opacity 递减）
                let relIdx = index - previewCurrentLine
                let rotX: Double = isCurrent ? 0 : Double(relIdx) * 12
                let zOffset: CGFloat = isCurrent ? 0 : CGFloat(abs(relIdx)) * -15  // 预览缩小偏移
                Text(text)
                    .font(.custom(fontName, size: isCurrent ? 16 : 13))
                    .fontWeight(weight)
                    .foregroundColor(
                        isCurrent ? style.currentLineColor.color :
                        isPast ? style.pastLineColor.color :
                        style.otherLineColor.color
                    )
                    .shadow(color: .black.opacity(0.5), radius: 3, x: 2, y: 2)
                    .rotation3DEffect(.degrees(rotX), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
                    .offset(y: zOffset)
                    .scaleEffect(isCurrent ? 1.08 : max(0.65, 1.0 - CGFloat(abs(relIdx)) * 0.15))
                    .opacity(isCurrent ? 1.0 : max(0.15, 1.0 - Double(abs(relIdx)) * 0.3))
                    .transition(.identity)
                    .animation(.spring(response: speed * 0.5, dampingFraction: 0.7), value: previewCurrentLine)

            default:
                EmptyView()
            }
        }
        .shadow(
            color: isCurrent && style.currentLineGlow ? style.currentLineColor.color.opacity(0.6) : .clear,
            radius: isCurrent && style.currentLineGlow ? 6 : 0
        )
        .frame(maxWidth: .infinity, alignment: {
            switch style.alignment {
            case .leading: return .leading
            case .trailing: return .trailing
            case .center: return .center
            }
        }())
    }

    @ViewBuilder
    private func karaokeLineView(text: String, fontName: String, weight: Font.Weight) -> some View {
        let style = appState.style
        ZStack(alignment: .leading) {
            // 底层：未唱颜色
            Text(text)
                .font(.custom(fontName, size: 16))
                .fontWeight(weight)
                .foregroundColor(style.otherLineColor.color)

            // 上层：已唱颜色，用 mask 裁剪
            Text(text)
                .font(.custom(fontName, size: 16))
                .fontWeight(weight)
                .foregroundColor(style.currentLineColor.color)
                .mask(
                    GeometryReader { geo in
                        Rectangle()
                            .frame(width: geo.size.width * karaokeProgress)
                    }
                )
        }
    }

    // MARK: - 预览计时器
    private func startPreviewTimer() {
        stopPreviewTimer()
        let animStyle = appState.style.effectiveLyricsAnimationStyle
        let speed = Double(appState.style.animationSpeed)
        let interval: TimeInterval = max(1.2, 2.5 * (1.1 - speed))

        previewTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            DispatchQueue.main.async {
                withAnimation {
                    previewCurrentLine = (previewCurrentLine + 1) % previewLines.count
                }
                handleLineChangeForAnimation(animStyle: animStyle, interval: interval, speed: speed)
            }
        }

        // 首次立即启动特殊动画
        handleLineChangeForAnimation(animStyle: animStyle, interval: interval, speed: speed)

        // 波浪律动：启动持续波浪
        if animStyle == .wave {
            startPreviewWaveAnimation(speed: speed)
        }

        // 脉冲呼吸：启动持续脉冲
        if animStyle == .pulse {
            startPreviewPulseAnimation(speed: speed)
        }

        // 随机大小：启动呼吸动画
        if animStyle == .randomSize {
            startPreviewRandomSizeBreathe()
        }
    }

    private func handleLineChangeForAnimation(animStyle: LyricsStyle.AnimationStyleType, interval: TimeInterval, speed: Double) {
        switch animStyle {
        case .karaoke:
            startKaraokeAnimation(duration: interval * 0.85)
        case .pulse:
            startPreviewPulseAnimation(speed: speed)
        case .randomSize:
            startPreviewRandomSizeAnimation()
        case .kineticGold:
            startPreviewKineticGoldAnimation()
        case .neonPulse:
            startPreviewNeonPulseAnimation()
        case .kineticTypo:
            startPreviewKineticTypoAnimation()
        case .tangzhuo, .starrySky:
            startPreviewTangzhuoAnimation()
        default:
            break
        }
    }

    private func stopPreviewTimer() {
        previewTimer?.invalidate()
        previewTimer = nil
        karaokeTimer?.invalidate()
        karaokeTimer = nil
        previewWaveTimer?.invalidate()
        previewWaveTimer = nil
    }

    private func restartPreviewTimer() {
        stopPreviewTimer()
        previewPulseScale = 1.0
        previewWavePhase = 0
        previewRandomSizeVersion += 1  // 使旧闭包失效
        previewRandomSizeScale = 1.0
        previewRandomSizeOpacity = 1.0
        previewRandomSizeBlur = 0
        previewRandomSizeEntryDone = true
        previewRandomSizeExitActive = false
        previewRandomSizeBreathe = false
        previewKTVersion += 1
        previewKTScale = 1.0
        previewKTOpacity = 1.0
        previewKTOffsetX = 0
        previewKTOffsetY = 0
        previewKTBlur = 0
        previewKTRotation = 0
        previewTZVersion += 1
        previewTZCharScales = []
        previewTZCharOpacities = []
        previewTZCharOffsetYs = []
        startPreviewTimer()
    }

    private func startKaraokeAnimation(duration: TimeInterval) {
        karaokeTimer?.invalidate()
        karaokeProgress = 0
        let steps = 30
        let stepInterval = duration / Double(steps)
        var step = 0
        karaokeTimer = Timer.scheduledTimer(withTimeInterval: stepInterval, repeats: true) { timer in
            DispatchQueue.main.async {
                step += 1
                karaokeProgress = min(1.0, CGFloat(step) / CGFloat(steps))
                if step >= steps {
                    timer.invalidate()
                }
            }
        }
    }

    private func startPreviewWaveAnimation(speed: Double) {
        // 与实际一致：用 withAnimation(.linear).repeatForever 驱动波浪
        previewWaveTimer?.invalidate()
        previewWaveTimer = nil
        previewWavePhase = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            withAnimation(.linear(duration: max(0.8, 2.0 * (1.1 - speed))).repeatForever(autoreverses: false)) {
                previewWavePhase = .pi * 2
            }
        }
    }

    private func startPreviewPulseAnimation(speed: Double) {
        // 与实际一致：先重置打断之前的 repeatForever，再启动
        let duration = max(0.4, 0.8 * (1.1 - speed))
        previewPulseScale = 1.0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            withAnimation(.easeInOut(duration: duration).repeatForever(autoreverses: true)) {
                previewPulseScale = 1.12
            }
        }
    }

    private func startPreviewRandomSizeAnimation() {
        // 版本号递增（与实际一致，防止闭包冲突）
        previewRandomSizeVersion += 1
        let version = previewRandomSizeVersion
        let entryDur: Double = 0.5
        let exitDur: Double = 0.5

        // === 退场：记录上一行 ===
        let prevLine = (previewCurrentLine - 1 + previewLines.count) % previewLines.count
        previewRandomSizePrevLine = prevLine
        previewRandomSizeExitOpacity = 1.0
        previewRandomSizeExitOffset = 0
        previewRandomSizeExitActive = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in
            guard previewRandomSizeVersion == version else { return }
            withAnimation(.easeIn(duration: exitDur)) {
                previewRandomSizeExitOpacity = 0
                previewRandomSizeExitOffset = prevLine % 2 == 0 ? 60 : -60  // 与实际一致的大偏移
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + exitDur + 0.1) { [self] in
            guard previewRandomSizeVersion == version else { return }
            previewRandomSizeExitActive = false
        }

        // === 进场：由小变大+模糊变清晰（与实际一致）===
        previewRandomSizeEntryDone = false
        previewRandomSizeScale = 0.3
        previewRandomSizeOpacity = 0
        previewRandomSizeBlur = 12  // 与实际一致的模糊值

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [self] in
            guard previewRandomSizeVersion == version else { return }
            withAnimation(.easeOut(duration: entryDur)) {
                previewRandomSizeScale = 1.0
                previewRandomSizeOpacity = 1.0
                previewRandomSizeBlur = 0
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + entryDur + 0.05) { [self] in
            guard previewRandomSizeVersion == version else { return }
            previewRandomSizeEntryDone = true
        }
    }

    private func startPreviewRandomSizeBreathe() {
        // 与实际一致：呼吸动画
        previewRandomSizeBreathe = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                previewRandomSizeBreathe = true
            }
        }
    }

    // MARK: - 主题预览卡片
    @ViewBuilder
    private func themePreviewCard(theme: ThemeInfo) -> some View {
        let s = theme.style
        let globalFont = appState.style.fontName  // 使用全局字体预览
        let globalWeight = appState.style.fontWeight.swiftUI
        Button(action: {
            pendingTheme = theme
            showThemeConfirm = true
        }) {
            VStack(spacing: 0) {
                // 迷你歌词预览（使用当前全局字体）
                ZStack {
                    s.backgroundColor.color
                        .opacity(s.backgroundOpacity)

                    VStack(spacing: 4) {
                        // 已唱行
                        Text("已唱过的歌词")
                            .font(.custom(globalFont, size: 9))
                            .fontWeight(globalWeight)
                            .foregroundColor(s.pastLineColor.color)

                        // 当前行
                        Text("当前正在唱的歌词")
                            .font(.custom(globalFont, size: 11))
                            .fontWeight(globalWeight)
                            .foregroundColor(s.currentLineColor.color)
                            .shadow(
                                color: s.currentLineGlow ? s.currentLineColor.color.opacity(0.6) : .clear,
                                radius: s.currentLineGlow ? 6 : 0
                            )

                        // 待唱行
                        Text("即将要唱的歌词")
                            .font(.custom(globalFont, size: 9))
                            .fontWeight(globalWeight)
                            .foregroundColor(s.otherLineColor.color)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
                }
                .frame(height: 70)
                .clipShape(RoundedRectangle(cornerRadius: 6))

                // 主题名
                Text(theme.name)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.primary)
                    .padding(.top, 4)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }

    // MARK: - 主题数据
    struct ThemeInfo {
        let name: String
        let style: ThemeStyle
    }

    struct ThemeStyle {
        // 字体设置为全局，不随主题切换
        let currentLineColor: CodableColor
        let currentLineGlow: Bool
        let otherLineColor: CodableColor
        let pastLineColor: CodableColor
        let backgroundColor: CodableColor
        let backgroundOpacity: Double
        let animationStyle: LyricsStyle.AnimationStyleType
        let alignment: LyricsStyle.TextAlignmentType
    }

    static let ktvTheme = ThemeInfo(
        name: "KTV经典",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 1, g: 0.85, b: 0),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 1, g: 1, b: 1, a: 0.5),
            pastLineColor: CodableColor(r: 0.5, g: 0.5, b: 0.5, a: 0.3),
            backgroundColor: CodableColor(r: 0, g: 0, b: 0),
            backgroundOpacity: 1.0,
            animationStyle: .karaoke, alignment: .center
        )
    )

    static let concertTheme = ThemeInfo(
        name: "演唱会",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 1, g: 1, b: 1),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 0.7, g: 0.7, b: 1, a: 0.4),
            pastLineColor: CodableColor(r: 0.4, g: 0.4, b: 0.6, a: 0.2),
            backgroundColor: CodableColor(r: 0.05, g: 0.02, b: 0.15),
            backgroundOpacity: 1.0,
            animationStyle: .scale, alignment: .center
        )
    )

    static let minimalTheme = ThemeInfo(
        name: "简约白",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 0.1, g: 0.1, b: 0.1),
            currentLineGlow: false,
            otherLineColor: CodableColor(r: 0.5, g: 0.5, b: 0.5, a: 0.5),
            pastLineColor: CodableColor(r: 0.7, g: 0.7, b: 0.7, a: 0.3),
            backgroundColor: CodableColor(r: 0.95, g: 0.95, b: 0.95),
            backgroundOpacity: 1.0,
            animationStyle: .scale, alignment: .center
        )
    )

    static let neonTheme = ThemeInfo(
        name: "霓虹灯",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 0, g: 1, b: 0.8),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 1, g: 0.2, b: 0.8, a: 0.5),
            pastLineColor: CodableColor(r: 0.3, g: 0.1, b: 0.3, a: 0.3),
            backgroundColor: CodableColor(r: 0.05, g: 0, b: 0.1),
            backgroundOpacity: 1.0,
            animationStyle: .scale, alignment: .center
        )
    )

    // 浪漫婚礼 - 粉金配色，温馨柔和
    static let weddingTheme = ThemeInfo(
        name: "浪漫婚礼",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 0.85, g: 0.65, b: 0.5),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 1, g: 0.85, b: 0.85, a: 0.5),
            pastLineColor: CodableColor(r: 0.7, g: 0.55, b: 0.55, a: 0.25),
            backgroundColor: CodableColor(r: 0.15, g: 0.05, b: 0.08),
            backgroundOpacity: 1.0,
            animationStyle: .scale, alignment: .center
        )
    )

    // 复古港风 - 红黄经典港式卡拉OK
    static let retroHKTheme = ThemeInfo(
        name: "复古港风",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 1, g: 0.2, b: 0.2),
            currentLineGlow: false,
            otherLineColor: CodableColor(r: 1, g: 0.95, b: 0.6, a: 0.6),
            pastLineColor: CodableColor(r: 0.6, g: 0.6, b: 0.4, a: 0.25),
            backgroundColor: CodableColor(r: 0.08, g: 0.05, b: 0.15),
            backgroundOpacity: 1.0,
            animationStyle: .karaoke, alignment: .center
        )
    )

    // 清新自然 - 绿色系，适合轻音乐/民谣
    static let natureTheme = ThemeInfo(
        name: "清新自然",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 0.3, g: 0.8, b: 0.4),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 0.6, g: 0.85, b: 0.7, a: 0.45),
            pastLineColor: CodableColor(r: 0.35, g: 0.5, b: 0.4, a: 0.2),
            backgroundColor: CodableColor(r: 0.02, g: 0.08, b: 0.04),
            backgroundOpacity: 1.0,
            animationStyle: .wave, alignment: .center
        )
    )

    // 热血摇滚 - 红黑撞色，大字粗体
    static let rockTheme = ThemeInfo(
        name: "热血摇滚",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 1, g: 0.15, b: 0.1),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 0.9, g: 0.9, b: 0.9, a: 0.4),
            pastLineColor: CodableColor(r: 0.4, g: 0.1, b: 0.1, a: 0.25),
            backgroundColor: CodableColor(r: 0.05, g: 0.02, b: 0.02),
            backgroundOpacity: 1.0,
            animationStyle: .pulse, alignment: .center
        )
    )

    // 深海蓝 - 冷色调，沉静优雅
    static let oceanTheme = ThemeInfo(
        name: "深海蓝",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 0.4, g: 0.8, b: 1),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 0.5, g: 0.7, b: 0.9, a: 0.4),
            pastLineColor: CodableColor(r: 0.3, g: 0.4, b: 0.55, a: 0.2),
            backgroundColor: CodableColor(r: 0.02, g: 0.05, b: 0.12),
            backgroundOpacity: 1.0,
            animationStyle: .wave, alignment: .center
        )
    )

    // 暖光酒吧 - 暖黄昏暗，适合酒吧/餐厅
    static let barTheme = ThemeInfo(
        name: "暖光酒吧",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 1, g: 0.75, b: 0.35),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 0.8, g: 0.65, b: 0.45, a: 0.4),
            pastLineColor: CodableColor(r: 0.5, g: 0.4, b: 0.25, a: 0.2),
            backgroundColor: CodableColor(r: 0.1, g: 0.06, b: 0.02),
            backgroundOpacity: 1.0,
            animationStyle: .pulse, alignment: .center
        )
    )

    // 海边日落 - 仿视频MV风格，白色粗体+暗蓝背景+逐字弹入
    static let sunsetBeachTheme = ThemeInfo(
        name: "海边日落",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 1, g: 1, b: 1),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 0.7, g: 0.8, b: 0.9, a: 0.5),
            pastLineColor: CodableColor(r: 0.5, g: 0.6, b: 0.7, a: 0.25),
            backgroundColor: CodableColor(r: 0.04, g: 0.08, b: 0.18),
            backgroundOpacity: 1.0,
            animationStyle: .float3D, alignment: .center
        )
    )

    // MV散落 - 歌词散落式布局，适合抒情MV
    static let mvScatterTheme = ThemeInfo(
        name: "MV散落",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 1, g: 0.95, b: 0.85),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 0.75, g: 0.7, b: 0.65, a: 0.45),
            pastLineColor: CodableColor(r: 0.5, g: 0.45, b: 0.4, a: 0.2),
            backgroundColor: CodableColor(r: 0.06, g: 0.04, b: 0.1),
            backgroundOpacity: 1.0,
            animationStyle: .randomSize, alignment: .center
        )
    )

    // 立体舞台 - 3D透视旋转，适合演出场景
    static let stage3DTheme = ThemeInfo(
        name: "立体舞台",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 0.95, g: 0.85, b: 1),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 0.6, g: 0.5, b: 0.8, a: 0.4),
            pastLineColor: CodableColor(r: 0.35, g: 0.3, b: 0.5, a: 0.2),
            backgroundColor: CodableColor(r: 0.08, g: 0.03, b: 0.12),
            backgroundOpacity: 1.0,
            animationStyle: .float3D, alignment: .center
        )
    )

    // 随机律动 - 字体随机大小+模糊进场+滑出退场
    static let randomSizeTheme = ThemeInfo(
        name: "随机律动",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 1, g: 0.92, b: 0.7),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 0.65, g: 0.6, b: 0.55, a: 0.4),
            pastLineColor: CodableColor(r: 0.45, g: 0.4, b: 0.35, a: 0.25),
            backgroundColor: CodableColor(r: 0.05, g: 0.03, b: 0.08),
            backgroundOpacity: 1.0,
            animationStyle: .randomSize, alignment: .center
        )
    )

    // 动力学排版 - 多行散布弹入，AE Kinetic Typography 风格
    static let kineticTypoTheme = ThemeInfo(
        name: "动力学排版",
        style: ThemeStyle(
            currentLineColor: CodableColor(r: 1, g: 1, b: 1),
            currentLineGlow: true,
            otherLineColor: CodableColor(r: 0.6, g: 0.6, b: 0.7, a: 0.4),
            pastLineColor: CodableColor(r: 0.55, g: 0.55, b: 0.65, a: 0.5),
            backgroundColor: CodableColor(r: 0.03, g: 0.02, b: 0.06),
            backgroundOpacity: 1.0,
            animationStyle: .kineticTypo, alignment: .center
        )
    )

    // 全部主题集合
    static let allThemes: [ThemeInfo] = [
        ktvTheme, concertTheme, minimalTheme, neonTheme,
        weddingTheme, retroHKTheme, natureTheme,
        rockTheme, oceanTheme, barTheme,
        sunsetBeachTheme, mvScatterTheme, stage3DTheme,
        randomSizeTheme, kineticTypoTheme
    ]

    // MARK: - 应用主题（一次性赋值，避免多次触发 didSet 导致卡顿）
    // 字体设置（fontName / fontSize / fontWeight）为全局设置，切换主题时保留不变
    private func applyTheme(_ t: ThemeStyle) {
        var newStyle = appState.style  // 保留字体、lineSpacing、padding 等全局设置
        // 只覆盖颜色、背景、动画、对齐
        newStyle.currentLineColor = t.currentLineColor
        newStyle.currentLineGlow = t.currentLineGlow
        newStyle.otherLineColor = t.otherLineColor
        newStyle.pastLineColor = t.pastLineColor
        newStyle.backgroundColor = t.backgroundColor
        newStyle.backgroundOpacity = t.backgroundOpacity
        newStyle.backgroundMode = .solidColor
        newStyle.animationStyle = t.animationStyle
        newStyle.alignment = t.alignment
        appState.style = newStyle  // 只触发一次 didSet → saveStyle()
    }

    // MARK: - 颜色绑定
    private var currentLineColorBinding: Binding<Color> {
        Binding(
            get: { appState.style.currentLineColor.color },
            set: { appState.style.currentLineColor = CodableColor(from: NSColor($0)) }
        )
    }

    private var otherLineColorBinding: Binding<Color> {
        Binding(
            get: { appState.style.otherLineColor.color },
            set: { appState.style.otherLineColor = CodableColor(from: NSColor($0)) }
        )
    }

    private var pastLineColorBinding: Binding<Color> {
        Binding(
            get: { appState.style.pastLineColor.color },
            set: { appState.style.pastLineColor = CodableColor(from: NSColor($0)) }
        )
    }

    private var bgColorBinding: Binding<Color> {
        Binding(
            get: { appState.style.backgroundColor.color },
            set: { appState.style.backgroundColor = CodableColor(from: NSColor($0)) }
        )
    }

    // MARK: - 预设
    private func applyPresetBG(r: Double, g: Double, b: Double) {
        appState.style.backgroundMode = .solidColor
        appState.style.backgroundColor = CodableColor(r: r, g: g, b: b)
        appState.style.backgroundOpacity = 1.0
    }

}

// MARK: - Sheet 包装器（二级页面）
struct StyleEditorSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        VStack(spacing: 0) {
            // 顶部标题栏
            HStack {
                Button(action: { presentationMode.wrappedValue.dismiss() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("返回")
                    }
                }
                .buttonStyle(.borderless)

                Spacer()

                Text("歌词显示设置")
                    .font(.headline)

                Spacer()

                // 占位，让标题居中
                Button("") {}
                    .hidden()
                    .frame(width: 60)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.05))

            Divider()

            // 内容
            StyleEditorView()
                .environmentObject(appState)
        }
        .frame(minWidth: 420, idealWidth: 500, minHeight: 600, idealHeight: 750)
    }
}
