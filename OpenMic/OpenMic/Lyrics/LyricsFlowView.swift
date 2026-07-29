// LyricsFlowView.swift
// 民谣棠开放麦 - 抽歌完成后的歌词流程：搜索 → 歌词显示
// 界面参考 LyricsSinger 的 SongSearchView / SingerLyricsView

import SwiftUI

// MARK: - 流程容器（fullScreenCover 入口）

struct LyricsFlowView: View {
    let songName: String
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var projector: OpenMicProjector

    @StateObject private var searchService = LyricsSearchService()
    @StateObject private var player = LyricsPlayer()

    @State private var loadedSong: SearchResult?
    @State private var lyrics: [LyricLine] = []
    @State private var isLoadingLyrics = false

    private static var didFetchRemoteConfig = false

    var body: some View {
        Group {
            if let song = loadedSong, !lyrics.isEmpty {
                LyricsDisplayView(song: song, lyrics: lyrics, player: player) {
                    // 退出歌词页 → 停止投屏歌词，Mac 自动切回排麦看板
                    player.stop()
                    projector.endLyricsSession()
                    dismiss()
                }
            } else {
                LyricsSearchView(
                    initialKeyword: songName,
                    searchService: searchService,
                    isLoadingLyrics: $isLoadingLyrics,
                    onPick: { result in pick(result) },
                    onClose: { dismiss() }
                )
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if !Self.didFetchRemoteConfig {
                Self.didFetchRemoteConfig = true
                Task { await APIConfigManager.shared.fetchRemoteConfig() }
            }
        }
        .onDisappear {
            // 兜底：无论以何种方式关闭，都结束歌词投屏会话（已结束则无副作用）
            player.stop()
            projector.endLyricsSession()
        }
    }

    private func pick(_ result: SearchResult) {
        guard !isLoadingLyrics else { return }
        isLoadingLyrics = true
        Task {
            let lines = await searchService.fetchLyrics(result: result)
            await MainActor.run {
                isLoadingLyrics = false
                if let lines = lines, !lines.isEmpty {
                    lyrics = lines
                    loadedSong = result
                    // 接上投屏：歌词期间暂停看板推送，Mac 收到歌词自动切换投影
                    projector.beginLyricsSession()
                    player.peer = projector.peer
                    projector.onLyricsReconnect = { [weak player] in player?.resyncToMac() }
                    player.currentSong = SongInfo(title: result.title,
                                                  artist: result.artist,
                                                  album: result.album,
                                                  duration: nil,
                                                  language: result.language)
                    player.load(lyrics: lines, autoPlay: true)
                } else {
                    searchService.error = "「\(result.title)」歌词获取失败，换一个结果试试"
                }
            }
        }
    }
}

// MARK: - 歌词搜索页

struct LyricsSearchView: View {
    let initialKeyword: String
    @ObservedObject var searchService: LyricsSearchService
    @Binding var isLoadingLyrics: Bool
    let onPick: (SearchResult) -> Void
    let onClose: () -> Void

    @State private var keyword: String = ""
    @State private var didAutoSearch = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                // 音乐源切换
                Picker("音乐源", selection: $searchService.selectedSource) {
                    ForEach(LyricsSource.allCases, id: \.self) { source in
                        Text(source.rawValue).tag(source)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .onChange(of: searchService.selectedSource) { _ in
                    doSearch()
                }

                // 搜索框
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField("歌名 / 歌手", text: $keyword)
                        .submitLabel(.search)
                        .onSubmit { doSearch() }
                    if !keyword.isEmpty {
                        Button {
                            keyword = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
                .padding(.horizontal)

                // 结果区
                if searchService.isSearching {
                    Spacer()
                    ProgressView("搜索中…")
                    Spacer()
                } else if let err = searchService.error, searchService.searchResults.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.magnifyingglass")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text(err)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)
                    }
                    Spacer()
                } else {
                    List(searchService.searchResults) { result in
                        Button {
                            onPick(result)
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(result.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Text("\(result.artist)\(result.album.map { " · \($0)" } ?? "")")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(result.source.rawValue)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.purple.opacity(0.15)))
                                    .foregroundColor(.purple)
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .padding(.top, 8)
            .background(Color(.systemBackground).ignoresSafeArea())   // 不透明背景，防止透底重叠
            .navigationTitle("搜索歌词")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { onClose() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isLoadingLyrics { ProgressView() }
                }
            }
            .onAppear {
                guard !didAutoSearch else { return }
                didAutoSearch = true
                keyword = initialKeyword
                doSearch()
            }
        }
    }

    private func doSearch() {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty || searchService.selectedSource == .library else { return }
        Task { await searchService.search(keyword: kw) }
    }
}

// MARK: - 歌词显示页（参考 SingerLyricsView）

struct LyricsDisplayView: View {
    let song: SearchResult
    let lyrics: [LyricLine]
    @ObservedObject var player: LyricsPlayer
    let onExit: () -> Void
    @EnvironmentObject var projector: OpenMicProjector

    @State private var showControls = true
    @State private var showSettings = false
    @State private var lyricsFontSize: Double = 20
    @State private var karaokeMode: Bool = true
    @State private var speedOffset: Double = 0

    private var currentFontSize: Double { lyricsFontSize + 8 }
    private let highlight = Color(red: 0.2, green: 0.9, blue: 0.4)

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                if showControls { topBar }
                lyricsScrollView
                if showControls { bottomBar }
            }
        }
        .statusBarHidden(!showControls)
        .onTapGesture(count: 2) {
            withAnimation { showControls.toggle() }
        }
        .onAppear { loadSettings() }
        .sheet(isPresented: $showSettings) { settingsSheet }
    }

    // MARK: 顶部

    private var topBar: some View {
        ZStack {
            VStack(spacing: 4) {
                Text(song.title)
                    .font(.headline)
                    .foregroundColor(.white)
                Text(song.artist)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.6))
                HStack(spacing: 4) {
                    Circle()
                        .fill(projector.isConnected ? Color.green : Color.red)
                        .frame(width: 6, height: 6)
                    Text(projector.isConnected ? "投屏中 · Mac已连接" : "Mac未连接")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.5))
                }
            }
            HStack {
                Spacer()
                Button {
                    onExit()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundColor(.white.opacity(0.6))
                }
                .padding(.trailing, 16)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.8))
    }

    // MARK: 歌词滚动

    private var lyricsScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                Spacer().frame(height: UIScreen.main.bounds.height * 0.35)

                LazyVStack(spacing: 24) {
                    ForEach(Array(lyrics.enumerated()), id: \.element.id) { index, line in
                        Button {
                            player.jumpToLine(index)
                        } label: {
                            VStack(spacing: 6) {
                                if index == player.currentLineIndex {
                                    if karaokeMode {
                                        karaokeText(line.text, progress: player.lineProgress)
                                            .scaleEffect(1.05)
                                            .animation(.easeInOut(duration: 0.3), value: player.currentLineIndex)
                                    } else {
                                        Text(line.text)
                                            .font(.system(size: currentFontSize, weight: .bold))
                                            .foregroundColor(highlight)
                                            .multilineTextAlignment(.center)
                                            .scaleEffect(1.05)
                                            .animation(.easeInOut(duration: 0.3), value: player.currentLineIndex)
                                    }
                                } else {
                                    Text(line.text)
                                        .font(.system(size: lyricsFontSize, weight: .regular))
                                        .foregroundColor(lineColor(index: index))
                                        .multilineTextAlignment(.center)
                                }

                                if let trans = line.translation, !trans.isEmpty {
                                    Text(trans)
                                        .font(.system(size: (index == player.currentLineIndex ? currentFontSize : lyricsFontSize) * 0.65))
                                        .foregroundColor(index == player.currentLineIndex
                                                         ? highlight.opacity(0.7)
                                                         : lineColor(index: index).opacity(0.7))
                                        .multilineTextAlignment(.center)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 20)
                        }
                        .buttonStyle(.plain)
                        .id(line.id)
                    }
                }

                Spacer().frame(height: UIScreen.main.bounds.height * 0.35)
            }
            .onChange(of: player.currentLineIndex) { newIdx in
                guard newIdx >= 0 && newIdx < lyrics.count else { return }
                withAnimation(.easeInOut(duration: 0.4)) {
                    proxy.scrollTo(lyrics[newIdx].id, anchor: .center)
                }
            }
        }
    }

    // MARK: 底部控制

    private var bottomBar: some View {
        VStack(spacing: 0) {
            HStack {
                Text(formatTime(player.currentTime))
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                Text("\(max(0, player.currentLineIndex + 1))/\(lyrics.count)")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.5))
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

            HStack(spacing: 0) {
                bottomIconButton(icon: "backward.end.fill", label: "上一句") { player.previousLine() }
                bottomIconButton(icon: "forward.end.fill", label: "下一句") { player.nextLine() }
                bottomIconButton(icon: "arrow.counterclockwise", label: "重头") { player.restart() }
                bottomIconButton(icon: "text.quote", label: "设置") { showSettings = true }

                Spacer()

                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 50))
                        .foregroundColor(.white)
                }

                Spacer().frame(width: 16)
            }
            .padding(.vertical, 8)
        }
        .background(Color.black.opacity(0.85))
    }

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

    // MARK: 设置面板（字号 / 快慢 / 卡拉OK）

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Section("字号大小") {
                    VStack(spacing: 8) {
                        Text("当前行 \(Int(currentFontSize))pt / 其他行 \(Int(lyricsFontSize))pt")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        HStack(spacing: 12) {
                            Text("小").font(.caption).foregroundColor(.secondary)
                            Slider(value: $lyricsFontSize, in: 14...56, step: 2)
                                .tint(highlight)
                                .onChange(of: lyricsFontSize) { _ in saveSettings() }
                            Text("大").font(.caption).foregroundColor(.secondary)
                        }
                    }
                }

                Section {
                    HStack {
                        Button {
                            speedOffset = max(speedOffset - 0.1, -5.0)
                            applySpeed()
                        } label: { Image(systemName: "chevron.left").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)

                        VStack {
                            Text(speedLabel)
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(speedOffset >= 0 ? .green : .orange)
                            Button("重置") {
                                speedOffset = 0
                                applySpeed()
                            }
                            .font(.caption)
                        }
                        .frame(maxWidth: .infinity)

                        Button {
                            speedOffset = min(speedOffset + 0.1, 5.0)
                            applySpeed()
                        } label: { Image(systemName: "chevron.right").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                    }
                } header: {
                    Text("歌词快慢")
                } footer: {
                    Text("左=延后 0.1 秒，右=提前 0.1 秒")
                }

                Section {
                    Toggle("卡拉OK逐字变色", isOn: $karaokeMode)
                        .tint(.green)
                        .onChange(of: karaokeMode) { _ in saveSettings() }
                }
            }
            .navigationTitle("歌词设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showSettings = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var speedLabel: String {
        if speedOffset == 0 { return "标准" }
        return speedOffset > 0
            ? "提前 \(String(format: "%.1f", speedOffset)) 秒"
            : "延后 \(String(format: "%.1f", abs(speedOffset))) 秒"
    }

    // MARK: 卡拉OK逐字变色

    private func karaokeText(_ text: String, progress: Double) -> some View {
        let size = currentFontSize
        let clampedProgress = min(max(progress, 0), 1)
        let chars = Array(text)
        let total = chars.count
        let filledCount = Double(total) * clampedProgress
        let fullFilled = Int(filledCount)

        var attr = AttributedString(text)
        attr.font = .system(size: size, weight: .bold)
        attr.foregroundColor = .white

        var currentIndex = attr.startIndex
        for i in 0..<total {
            let nextIndex = attr.index(afterCharacter: currentIndex)
            let range = currentIndex..<nextIndex
            if i < fullFilled {
                attr[range].foregroundColor = highlight
            } else if i == fullFilled {
                let partial = filledCount - Double(fullFilled)
                let r = 0.2 + 0.8 * (1 - partial)
                let g = 0.9 + 0.1 * (1 - partial)
                let b = 0.4 - 0.4 * (1 - partial)
                attr[range].foregroundColor = Color(red: r, green: g, blue: b)
            }
            currentIndex = nextIndex
        }

        return Text(attr).multilineTextAlignment(.center)
    }

    private func lineColor(index: Int) -> Color {
        if index < player.currentLineIndex {
            return .white.opacity(0.3)
        }
        return .white.opacity(0.6)
    }

    // MARK: 设置持久化

    private func loadSettings() {
        lyricsFontSize = UserDefaults.standard.double(forKey: "om_lyrics_font_size")
        if lyricsFontSize < 14 { lyricsFontSize = 20 }
        speedOffset = UserDefaults.standard.double(forKey: "om_lyrics_speed_offset")
        if UserDefaults.standard.object(forKey: "om_lyrics_karaoke") != nil {
            karaokeMode = UserDefaults.standard.bool(forKey: "om_lyrics_karaoke")
        }
        player.speedOffset = speedOffset
    }

    private func saveSettings() {
        UserDefaults.standard.set(lyricsFontSize, forKey: "om_lyrics_font_size")
        UserDefaults.standard.set(speedOffset, forKey: "om_lyrics_speed_offset")
        UserDefaults.standard.set(karaokeMode, forKey: "om_lyrics_karaoke")
    }

    private func applySpeed() {
        player.speedOffset = speedOffset
        saveSettings()
    }

    private func formatTime(_ seconds: Double) -> String {
        let mins = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
