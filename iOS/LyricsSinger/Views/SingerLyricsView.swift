// SingerLyricsView.swift
// iOS端 - 歌手歌词显示页面
// 歌手在台上看这个界面，同时实时同步歌词到Mac

import SwiftUI

struct SingerLyricsView: View {
    @EnvironmentObject var client: MultipeerClient
    @ObservedObject private var pm = PlaybackManager.shared
    let song: SongInfo
    @Binding var lyrics: [LyricLine]
    var autoPlay: Bool = true  // 默认自动播放

    // 上一首/下一首（播放列表模式）
    var hasPrevSong: Bool = false
    var hasNextSong: Bool = false
    var onPrevSong: (() -> Void)?
    var onNextSong: (() -> Void)?

    @State private var scrollMode: ScrollMode = .auto
    @State private var showControls = true
    @State private var suppressOnChange = false // 防止 jumpToLine 后 onChange 重复发送

    // 设置相关
    @State private var showSettingsMenu = false
    @State private var showFontSizeSheet = false
    @State private var showSpeedSheet = false
    @State private var lyricsFontSize: Double = 20  // 默认字号
    @State private var currentFontSize: Double = 28  // 当前行字号（默认字号+8）
    @State private var speedOffset: Double = 0       // 歌词进度偏移（秒），正=提前，负=延后
    @State private var karaokeMode: Bool = true       // 卡拉OK模式（逐字变色）
    @State private var displayLineCount: Int = 0       // 显示行数，0=全部显示
    @State private var showDisplayLinesSheet = false    // 显示行数设置面板
    @State private var showRoma: Bool = false             // 显示罗马音/音标
    @State private var hasGeneratedJyutping: Bool = false  // 是否已本地生成过粤语拼音

    enum ScrollMode {
        case auto    // 自动按时间滚动
        case manual  // 手动点击切换行
    }

    var body: some View {
        ZStack {
            // 背景
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                // 顶部信息栏
                if showControls {
                    topBar
                }

                // 歌词滚动区域
                lyricsScrollView

                // 底部控制栏 - 参考"歌词音箱"布局
                if showControls {
                    bottomBar
                }
            }
        }
        .statusBarHidden(!showControls)
        .onTapGesture(count: 2) {
            withAnimation { showControls.toggle() }
        }
        .onAppear {
            loadSettings()
            showRoma = false
            hasGeneratedJyutping = false
            pm.speedOffset = speedOffset
            print("[SingerLyricsView] onAppear, pm.isPlaying=\(pm.isPlaying), pm.currentTime=\(pm.currentTime)")
        }
        .onDisappear {
            // 不做任何事！PlaybackManager Timer 继续运行，Mac 持续收到同步
            print("[SingerLyricsView] onDisappear, pm.isPlaying=\(pm.isPlaying) - 不停止播放")
        }
        .sheet(isPresented: $showSettingsMenu) {
            settingsMenuSheet
        }
        .sheet(isPresented: $showFontSizeSheet) {
            fontSizeSheet
        }
        .sheet(isPresented: $showSpeedSheet) {
            speedSheet
        }
        .sheet(isPresented: $showDisplayLinesSheet) {
            displayLinesSheet
        }
    }

    // MARK: - 顶部信息栏
    private var topBar: some View {
        VStack(spacing: 4) {
            Text(song.title)
                .font(.headline)
                .foregroundColor(.white)
            Text(song.artist)
                .font(.caption)
                .foregroundColor(.white.opacity(0.6))

            // Mac连接状态 + AI模式指示
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(client.isConnected ? Color.green : Color.red)
                        .frame(width: 6, height: 6)
                    Text(client.isConnected ? "Mac已连接" : "Mac未连接")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.5))
                }

                if pm.aiModeEnabled {
                    HStack(spacing: 4) {
                        Image(systemName: "waveform.circle.fill")
                            .font(.caption2)
                            .foregroundColor(.green)
                        Text("AI校准")
                            .font(.caption2)
                            .foregroundColor(.green)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.green.opacity(0.2)))
                }
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.8))
    }

    // MARK: - 歌词滚动
    private var lyricsScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                // 上方空白
                Spacer().frame(height: UIScreen.main.bounds.height * 0.35)

                LazyVStack(spacing: 24) {
                    ForEach(Array(lyrics.enumerated()), id: \.element.id) { index, line in
                        Button(action: {
                            jumpToLine(index)
                        }) {
                            VStack(spacing: 6) {
                                if index == pm.currentLineIndex {
                                    if karaokeMode {
                                        karaokeText(line.text, progress: pm.lineProgress)
                                            .multilineTextAlignment(.center)
                                            .scaleEffect(1.05)
                                            .animation(.easeInOut(duration: 0.3), value: pm.currentLineIndex)
                                    } else {
                                        Text(line.text)
                                            .font(.system(size: currentFontSize, weight: .bold))
                                            .foregroundColor(Color(red: 0.2, green: 0.9, blue: 0.4))
                                            .multilineTextAlignment(.center)
                                            .scaleEffect(1.05)
                                            .animation(.easeInOut(duration: 0.3), value: pm.currentLineIndex)
                                    }
                                } else {
                                    Text(line.text)
                                        .font(.system(size: lyricsFontSize, weight: .regular))
                                        .foregroundColor(lineColor(index: index))
                                        .multilineTextAlignment(.center)
                                }

                                // 罗马音/音标（显示在歌词和翻译之间）
                                if showRoma, let roma = line.roma, !roma.isEmpty {
                                    if index == pm.currentLineIndex {
                                        Text(roma)
                                            .font(.system(size: currentFontSize * 0.55, weight: .medium))
                                            .foregroundColor(Color(red: 0.6, green: 0.8, blue: 1.0))
                                            .multilineTextAlignment(.center)
                                    } else {
                                        Text(roma)
                                            .font(.system(size: lyricsFontSize * 0.6))
                                            .foregroundColor(Color(red: 0.6, green: 0.8, blue: 1.0).opacity(index < pm.currentLineIndex ? 0.3 : 0.5))
                                            .multilineTextAlignment(.center)
                                    }
                                }

                                if let trans = line.translation, !trans.isEmpty {
                                    if index == pm.currentLineIndex {
                                        if karaokeMode {
                                            karaokeText(trans, progress: pm.lineProgress, fontSize: currentFontSize * 0.6)
                                                .multilineTextAlignment(.center)
                                        } else {
                                            Text(trans)
                                                .font(.system(size: currentFontSize * 0.6, weight: .bold))
                                                .foregroundColor(Color(red: 0.2, green: 0.9, blue: 0.4).opacity(0.7))
                                                .multilineTextAlignment(.center)
                                        }
                                    } else {
                                        Text(trans)
                                            .font(.system(size: lyricsFontSize * 0.7))
                                            .foregroundColor(lineColor(index: index).opacity(0.7))
                                            .multilineTextAlignment(.center)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 20)
                        }
                        .buttonStyle(.plain)
                        .id(line.id)
                        .opacity(lineVisibilityOpacity(index: index))
                        .animation(.easeInOut(duration: 0.3), value: pm.currentLineIndex)
                    }
                }

                // 下方空白
                Spacer().frame(height: UIScreen.main.bounds.height * 0.35)
            }
            .onChange(of: pm.currentLineIndex, perform: { newIdx in
                guard newIdx >= 0 && newIdx < lyrics.count else { return }
                withAnimation(.easeInOut(duration: 0.4)) {
                    proxy.scrollTo(lyrics[newIdx].id, anchor: .center)
                }
                // Mac 端通过 playbackSync + updateCurrentLine() 自行计算行号
                // 不再从这里发 lineChanged，避免两个源冲突导致歌词跳跃
            })
            .onAppear {
                // 回到歌词页时，滚动到当前播放行
                let idx = pm.currentLineIndex
                if idx >= 0 && idx < lyrics.count {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            proxy.scrollTo(lyrics[idx].id, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 底部控制栏（参考歌词音箱布局）
    private var bottomBar: some View {
        VStack(spacing: 0) {
            // 进度信息行
            if !lyrics.isEmpty {
                HStack {
                    Text(formatTime(pm.currentTime))
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.white.opacity(0.5))
                    Spacer()
                    Text("\(max(0, pm.currentLineIndex + 1))/\(lyrics.count)")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.5))
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
            }

            // 功能按钮行（参考QQ音乐布局）
            HStack(spacing: 0) {
                // 上一行
                bottomIconButton(icon: "backward.end.fill", label: "上一句") {
                    previousLine()
                }

                // 词（歌词设置）
                bottomIconButton(icon: "text.quote", label: "词") {
                    showSettingsMenu = true
                }

                // 音（音标开关，仅粤语歌显示，参考QQ音乐"音"按钮）
                if isCantonese {
                    Button(action: {
                        showRoma.toggle()
                        if showRoma {
                            generateJyutpingIfNeeded()
                        }
                        saveSettings()
                    }) {
                        VStack(spacing: 3) {
                            Image(systemName: "textformat.abc")
                                .font(.system(size: 20))
                            Text(showRoma ? "音on" : "音off")
                                .font(.system(size: 10))
                        }
                        .foregroundColor(showRoma ? Color(red: 0.2, green: 0.9, blue: 0.4) : .white.opacity(0.7))
                        .frame(width: 60, height: 50)
                    }
                }

                // 重头
                bottomIconButton(icon: "arrow.counterclockwise", label: "重头") {
                    restart()
                }

                Spacer()

                // 上一首/下一首 + 播放/暂停
                if hasPrevSong || hasNextSong {
                    // 上一首
                    Button(action: { onPrevSong?() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 22))
                            .foregroundColor(hasPrevSong ? .white : .white.opacity(0.3))
                    }
                    .disabled(!hasPrevSong)
                    .padding(.trailing, 12)
                }

                // 播放/暂停（大按钮）
                Button(action: togglePlayback) {
                    Image(systemName: pm.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 50))
                        .foregroundColor(.white)
                }

                if hasPrevSong || hasNextSong {
                    // 下一首
                    Button(action: { onNextSong?() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 22))
                            .foregroundColor(hasNextSong ? .white : .white.opacity(0.3))
                    }
                    .disabled(!hasNextSong)
                    .padding(.leading, 12)
                }

                Spacer().frame(width: 16)
            }
            .padding(.vertical, 8)
        }
        .background(Color.black.opacity(0.85))
    }

    // 底部小图标按钮
    private func bottomIconButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                Text(label)
                    .font(.system(size: 10))
            }
            .foregroundColor(.white.opacity(0.7))
            .frame(width: 60, height: 50)
        }
    }

    // MARK: - 歌词设置菜单（图2）
    private var settingsMenuSheet: some View {
        NavigationView {
            List {
                Button(action: {
                    showSettingsMenu = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        showFontSizeSheet = true
                    }
                }) {
                    HStack {
                        Image(systemName: "textformat.size")
                            .frame(width: 28)
                            .foregroundColor(.primary)
                        Text("字体字号")
                            .foregroundColor(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Button(action: {
                    showSettingsMenu = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        showSpeedSheet = true
                    }
                }) {
                    HStack {
                        Image(systemName: "chevron.left.chevron.right")
                            .frame(width: 28)
                            .foregroundColor(.primary)
                        Text("调整快慢")
                            .foregroundColor(.primary)
                        Spacer()
                        if speedOffset != 0 {
                            Text(speedOffset > 0 ? "提前\(String(format: "%.1f", speedOffset))秒" : "延后\(String(format: "%.1f", abs(speedOffset)))秒")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Button(action: {
                    showSettingsMenu = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        showDisplayLinesSheet = true
                    }
                }) {
                    HStack {
                        Image(systemName: "line.3.horizontal")
                            .frame(width: 28)
                            .foregroundColor(.primary)
                        Text("显示行数")
                            .foregroundColor(.primary)
                        Spacer()
                        Text(displayLineCount == 0 ? "全部" : "\(displayLineCount)行")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Toggle(isOn: $karaokeMode) {
                    HStack {
                        Image(systemName: "music.mic")
                            .frame(width: 28)
                            .foregroundColor(.primary)
                        Text("卡拉OK模式")
                            .foregroundColor(.primary)
                    }
                }
                .onChange(of: karaokeMode) { _ in saveSettings() }

                // AI语音校准开关
                Toggle(isOn: Binding(
                    get: { pm.aiModeEnabled },
                    set: { newValue in
                        pm.aiModeEnabled = newValue
                        // 通知Mac端同步开关状态
                        client.sendToMac(PeerMessage.aiModeSync(enabled: newValue))
                    }
                )) {
                    HStack {
                        Image(systemName: "waveform.circle")
                            .frame(width: 28)
                            .foregroundColor(pm.aiModeEnabled ? .green : .primary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AI语音校准")
                                .foregroundColor(.primary)
                            Text("Mac端分析人声自动跟踪歌词")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .tint(.green)

                // 音标开关 - 仅粤语歌显示（language==1）
                if isCantonese {
                    Toggle(isOn: $showRoma) {
                        HStack {
                            Image(systemName: "textformat.abc")
                                .frame(width: 28)
                                .foregroundColor(.primary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("显示音标")
                                    .foregroundColor(.primary)
                                if JyutpingService.shared.isAvailable {
                                    Text("粤语拼音 Jyutping")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                    .onChange(of: showRoma) { newValue in
                        if newValue {
                            generateJyutpingIfNeeded()
                        }
                        saveSettings()
                    }
                }

                Button(action: {
                    showSettingsMenu = false
                    restart()
                }) {
                    HStack {
                        Image(systemName: "arrow.counterclockwise")
                            .frame(width: 28)
                            .foregroundColor(.primary)
                        Text("重新开始")
                            .foregroundColor(.primary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("歌词设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { showSettingsMenu = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - 字体字号设置（图3）
    private var fontSizeSheet: some View {
        NavigationView {
            VStack(spacing: 30) {
                Spacer()

                // 预览文字
                Text("预览歌词文字大小")
                    .font(.system(size: currentFontSize, weight: .bold))
                    .foregroundColor(Color(red: 0.2, green: 0.9, blue: 0.4))
                    .padding()

                Text("普通歌词文字大小")
                    .font(.system(size: lyricsFontSize))
                    .foregroundColor(.white.opacity(0.6))
                    .padding(.bottom, 20)

                Spacer()

                // 字号大小滑块
                VStack(spacing: 12) {
                    Text("字号大小")
                        .font(.headline)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 16) {
                        Text("小")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Slider(value: $lyricsFontSize, in: 14...56, step: 2)
                            .tint(Color(red: 0.2, green: 0.9, blue: 0.4))
                            .onChange(of: lyricsFontSize, perform: { _ in
                                currentFontSize = lyricsFontSize + 8
                                saveSettings()
                            })
                        Text("巨大")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    // 当前字号显示
                    Text("当前字号: \(Int(lyricsFontSize))pt / 当前行: \(Int(currentFontSize))pt")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)

                    // 档位标记
                    HStack {
                        Text("14").font(.caption2).foregroundColor(.secondary)
                        Spacer()
                        Text("小").font(.caption2).foregroundColor(.secondary)
                        Spacer()
                        Text("标准").font(.caption2).foregroundColor(.secondary)
                        Spacer()
                        Text("大").font(.caption2).foregroundColor(.secondary)
                        Spacer()
                        Text("超大").font(.caption2).foregroundColor(.secondary)
                        Spacer()
                        Text("巨大").font(.caption2).foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 4)
                }
                .padding(.horizontal, 24)

                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .navigationTitle("字体字号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { showFontSizeSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - 调整快慢设置（图4）
    private var speedSheet: some View {
        NavigationView {
            VStack(spacing: 30) {
                Spacer()

                // 偏移量显示
                VStack(spacing: 8) {
                    Text("歌词进度")
                        .font(.headline)
                        .foregroundColor(.white)
                    if speedOffset == 0 {
                        Text("标准")
                            .font(.title2.weight(.bold))
                            .foregroundColor(Color(red: 0.2, green: 0.9, blue: 0.4))
                    } else if speedOffset > 0 {
                        Text("提前 \(String(format: "%.1f", speedOffset)) 秒")
                            .font(.title2.weight(.bold))
                            .foregroundColor(Color(red: 0.2, green: 0.9, blue: 0.4))
                    } else {
                        Text("延后 \(String(format: "%.1f", abs(speedOffset))) 秒")
                            .font(.title2.weight(.bold))
                            .foregroundColor(.orange)
                    }
                }

                Spacer()

                // 调整按钮（参考图4）
                HStack(spacing: 40) {
                    // 延后
                    VStack(spacing: 8) {
                        Button(action: {
                            speedOffset = max(speedOffset - 0.1, -5.0)
                            saveSettings()
                        }) {
                            VStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                    .font(.title2.weight(.bold))
                            }
                            .frame(width: 60, height: 60)
                            .background(Color(.systemGray5))
                            .cornerRadius(12)
                        }
                        Text("延后0.1秒")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    // 重置
                    VStack(spacing: 8) {
                        Button(action: {
                            speedOffset = 0
                            saveSettings()
                        }) {
                            VStack(spacing: 4) {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.title2.weight(.bold))
                            }
                            .frame(width: 60, height: 60)
                            .background(Color(.systemGray5))
                            .cornerRadius(12)
                        }
                        Text("重置")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    // 提前
                    VStack(spacing: 8) {
                        Button(action: {
                            speedOffset = min(speedOffset + 0.1, 5.0)
                            saveSettings()
                        }) {
                            VStack(spacing: 4) {
                                Image(systemName: "chevron.right")
                                    .font(.title2.weight(.bold))
                            }
                            .frame(width: 60, height: 60)
                            .background(Color(.systemGray5))
                            .cornerRadius(12)
                        }
                        Text("提前0.1秒")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .navigationTitle("调整快慢")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { showSpeedSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - 显示行数设置
    private var displayLinesSheet: some View {
        NavigationView {
            List {
                Section(header: Text("选择显示行数")) {
                    ForEach([0, 3, 5, 7, 9], id: \.self) { count in
                        Button(action: {
                            displayLineCount = count
                            saveSettings()
                        }) {
                            HStack {
                                Text(count == 0 ? "全部显示" : "\(count) 行")
                                    .foregroundColor(.primary)
                                Spacer()
                                if displayLineCount == count {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(Color(red: 0.2, green: 0.9, blue: 0.4))
                                }
                            }
                        }
                    }
                }

                Section(header: Text("说明")) {
                    Text("控制歌词页面同时显示的行数，减少行数可让当前歌词更突出。选择「全部显示」则显示所有歌词。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("显示行数")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { showDisplayLinesSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - 卡拉OK逐字变色（AttributedString方式，支持自动换行）
    private func karaokeText(_ text: String, progress: Double, fontSize: CGFloat = 0) -> some View {
        let size = fontSize > 0 ? fontSize : currentFontSize
        let clampedProgress = min(max(progress, 0), 1)
        let chars = Array(text)
        let total = chars.count
        let filledCount = Double(total) * clampedProgress
        let fullFilled = Int(filledCount)

        var attr = AttributedString(text)
        attr.font = .system(size: size, weight: .bold)
        attr.foregroundColor = .white

        // 逐字设置颜色
        let greenColor = UIColor(red: 0.2, green: 0.9, blue: 0.4, alpha: 1.0)
        var currentIndex = attr.startIndex
        for i in 0..<total {
            let nextIndex = attr.index(afterCharacter: currentIndex)
            let range = currentIndex..<nextIndex
            if i < fullFilled {
                attr[range].foregroundColor = Color(greenColor)
            } else if i == fullFilled {
                let partial = filledCount - Double(fullFilled)
                let r = 0.2 + 0.8 * (1 - partial)
                let g = 0.9 + 0.1 * (1 - partial)
                let b = 0.4 - 0.4 * (1 - partial)
                attr[range].foregroundColor = Color(red: r, green: g, blue: b)
            }
            // else: keep white
            currentIndex = nextIndex
        }

        return Text(attr)
            .multilineTextAlignment(.center)
    }

    // MARK: - 显示行数控制（透明度方式，不影响布局）
    private func lineVisibilityOpacity(index: Int) -> Double {
        // 0 = 全部显示
        guard displayLineCount > 0 else { return 1.0 }
        let activeIndex = max(pm.currentLineIndex, 0)
        let distance = abs(index - activeIndex)
        let half = displayLineCount / 2
        if distance <= half {
            return 1.0  // 在显示范围内，完全显示
        } else if distance <= half + 2 {
            // 边缘渐隐效果
            let fade = Double(distance - half) / 2.0
            return max(0.05, 1.0 - fade * 0.45)
        } else {
            return 0.05  // 远处的行几乎透明但仍占位
        }
    }

    // MARK: - 颜色
    private func lineColor(index: Int) -> Color {
        if index == pm.currentLineIndex {
            return Color(red: 0.2, green: 0.9, blue: 0.4)
        } else if index < pm.currentLineIndex {
            return .white.opacity(0.3)
        } else {
            return .white.opacity(0.6)
        }
    }

    // MARK: - 播放控制
    private func togglePlayback() {
        if pm.isPlaying {
            pausePlayback()
        } else {
            startPlayback()
        }
    }

    private func startPlayback() {
        pm.startPlayback()
    }

    private func pausePlayback() {
        pm.pausePlayback()
    }

    private func stopPlayback() {
        pm.stopPlayback()
    }

    private func restart() {
        pm.restart()
    }

    // MARK: - 行导航
    private func nextLine() {
        pm.nextLine()
    }

    private func previousLine() {
        pm.previousLine()
    }

    private func jumpToLine(_ index: Int) {
        suppressOnChange = true
        pm.jumpToLine(index)
    }



    // MARK: - 设置持久化
    private func loadSettings() {
        lyricsFontSize = UserDefaults.standard.double(forKey: "lyrics_font_size")
        if lyricsFontSize < 14 { lyricsFontSize = 20 }
        currentFontSize = lyricsFontSize + 8
        speedOffset = UserDefaults.standard.double(forKey: "lyrics_speed_offset")
        // 卡拉OK模式默认开启，只有明确关闭过才为 false
        if UserDefaults.standard.object(forKey: "lyrics_karaoke_mode") != nil {
            karaokeMode = UserDefaults.standard.bool(forKey: "lyrics_karaoke_mode")
        }
        // 显示行数，默认0=全部
        displayLineCount = UserDefaults.standard.integer(forKey: "lyrics_display_line_count")
        // 音标开关不从持久化读取，每首歌默认关闭
    }

    private func saveSettings() {
        UserDefaults.standard.set(lyricsFontSize, forKey: "lyrics_font_size")
        UserDefaults.standard.set(speedOffset, forKey: "lyrics_speed_offset")
        UserDefaults.standard.set(karaokeMode, forKey: "lyrics_karaoke_mode")
        UserDefaults.standard.set(displayLineCount, forKey: "lyrics_display_line_count")
        // 音标开关不持久化，只在当前歌词生效
    }

    // MARK: - 粤语拼音(Jyutping)本地生成
    /// 是否为粤语歌（QQ音乐 language==1）
    private var isCantonese: Bool {
        song.language == 1
    }

    /// 按需生成粤语拼音（只生成一次）
    private func generateJyutpingIfNeeded() {
        // 如果已经有 API 返回的 roma 数据，不覆盖
        let hasApiRoma = lyrics.contains { $0.roma != nil && !($0.roma?.isEmpty ?? true) }
        if hasApiRoma {
            print("[SingerLyricsView] 已有API音标数据，跳过本地生成")
            return
        }
        guard !hasGeneratedJyutping else { return }
        guard JyutpingService.shared.isAvailable else {
            print("[SingerLyricsView] Jyutping字典不可用")
            return
        }
        JyutpingService.shared.generateRomaForLyrics(&lyrics)
        hasGeneratedJyutping = true
    }

    private func formatTime(_ seconds: Double) -> String {
        let mins = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
