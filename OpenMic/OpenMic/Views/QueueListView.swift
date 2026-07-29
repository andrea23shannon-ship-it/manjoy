// QueueListView.swift
// 民谣开放麦 - 排麦队列主页面（双模式）
//
// 随机抽歌模式：老虎机抽签决定上场，抽中歌高亮停留原位，
// 完成后进入歌词界面并投屏，「完成本首」标记已唱。
// 统计 + 滑动「已唱/撤销/删除」 + 拖动排序 + 录入。

import SwiftUI

struct QueueListView: View {
    @EnvironmentObject var store: OpenMicStore
    @EnvironmentObject var projector: OpenMicProjector
    @EnvironmentObject var settings: OpenMicSettings

    @State private var showingAdd = false
    @State private var editingEntry: PerformanceEntry?
    @State private var showResetConfirm = false
    @State private var showClearSungConfirm = false
    @State private var showDraw = false
    @State private var scrollTarget: UUID?
    @State private var lyricsTarget: LyricsTarget?   // 抽歌完成后进入歌词页
    @State private var pendingLyricsSong: String?    // 等抽歌弹窗收起后再弹歌词页

    /// 当前上场者：抽中且未唱的歌
    private var currentEntry: PerformanceEntry? {
        guard let id = projector.lastDrawnEntryId else { return nil }
        return store.entries.first { $0.id == id && !$0.isSung }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if store.totalCount > 0 {
                    StatsHeader()
                        .environmentObject(store)
                        .padding(.horizontal)
                        .padding(.top, 8)
                        .padding(.bottom, 6)

                    stageCard
                        .padding(.horizontal)
                        .padding(.bottom, 6)
                }

                if projector.isProjecting {
                    projectionBanner
                }

                if store.entries.isEmpty {
                    emptyState
                } else {
                    queueList
                }
            }
            .navigationTitle("随机抽歌")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !store.entries.isEmpty { EditButton() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 16) {
                        Button {
                            projector.toggle()
                        } label: {
                            Image(systemName: projector.isProjecting ? "tv.fill" : "tv")
                                .foregroundColor(projector.isProjecting
                                                 ? (projector.isConnected ? .green : .orange)
                                                 : .secondary)
                        }
                        .disabled(store.entries.isEmpty && !projector.isProjecting)

                        Menu {
                            Button(role: .destructive) {
                                showClearSungConfirm = true
                            } label: {
                                Label("清除已唱记录", systemImage: "checkmark.circle.badge.xmark")
                            }
                            Button(role: .destructive) {
                                showResetConfirm = true
                            } label: {
                                Label("重置全场", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .disabled(store.entries.isEmpty)

                        Button {
                            showingAdd = true
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                        }
                    }
                }
            }
            .sheet(isPresented: $showingAdd) {
                AddEntryView(editing: nil)
                    .environmentObject(store)
            }
            .sheet(item: $editingEntry) { entry in
                AddEntryView(editing: entry)
                    .environmentObject(store)
            }
            .confirmationDialog("确定清除所有「已唱」记录？", isPresented: $showClearSungConfirm, titleVisibility: .visible) {
                Button("清除已唱", role: .destructive) { store.clearSung() }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("确定重置全场？将清空整条排麦队列。", isPresented: $showResetConfirm, titleVisibility: .visible) {
                Button("重置全场", role: .destructive) {
                    store.resetNight()
                    settings.clearRotationSongs()
                    settings.resetDrawCount()
                }
                Button("取消", role: .cancel) {}
            }
            .sheet(isPresented: $showDraw, onDismiss: {
                // 抽歌结束返回列表 → 滚动定位到抽中的歌
                scrollTarget = projector.lastDrawnEntryId
                // 弹窗完全收起后，再进入歌词页（避免转场重叠）
                if let songName = pendingLyricsSong {
                    pendingLyricsSong = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        lyricsTarget = LyricsTarget(name: songName)
                    }
                }
            }) {
                DrawSpinView(onFinish: { songName in
                    pendingLyricsSong = songName
                })
                .environmentObject(projector)
                .environmentObject(settings)
            }
            .fullScreenCover(item: $lyricsTarget) { target in
                LyricsFlowView(songName: target.name)
                    .environmentObject(projector)
                    .environmentObject(settings)
            }
        }
    }

    // MARK: - 上场卡片

    private let accent: Color = .purple

    private var stageCard: some View {
        VStack(spacing: 10) {
            if let cur = currentEntry {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                        .foregroundColor(accent)
                    Text("抽中上场")
                        .font(.caption.weight(.bold))
                        .foregroundColor(accent)
                    Spacer()
                }

                HStack(spacing: 10) {
                    Text("桌 \(cur.tableNumber.isEmpty ? "—" : cur.tableNumber)")
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(accent.opacity(0.15)))
                        .foregroundColor(accent)
                    Text(cur.songName)
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Spacer()
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: store.pendingCount == 0 ? "checkmark.seal.fill" : "wand.and.stars")
                        .foregroundColor(store.pendingCount == 0 ? .green : .purple)
                    Text(placeholderText)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.secondary)
                    Spacer()
                }
            }

            HStack(spacing: 10) {
                Button {
                    showDraw = true
                } label: {
                    Label(drawButtonTitle, systemImage: "wand.and.stars")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .disabled(!settings.canDraw || store.pendingCount == 0)

                if let cur = currentEntry {
                    Button {
                        withAnimation(.easeInOut(duration: 0.3)) { store.markSung(cur) }
                    } label: {
                        Label("完成本首", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(accent.opacity(0.08))
        )
    }

    private var placeholderText: String {
        if store.pendingCount == 0 {
            return "全部唱完啦 🎉"
        }
        return "尚未抽歌，点「随机抽歌」决定下一位"
    }

    private var drawButtonTitle: String {
        if !settings.canDraw { return "次数已用完" }
        if let r = settings.remaining { return "随机抽歌（剩 \(r)）" }
        return "随机抽歌"
    }

    // MARK: - 队列列表

    private var queueList: some View {
        ScrollViewReader { proxy in
        List {
            ForEach(store.entries) { entry in
                QueueRow(
                    entry: entry,
                    index: store.displayIndex(of: entry),
                    isDrawn: entry.id == projector.lastDrawnEntryId
                )
                .environmentObject(store)
                .id(entry.id)
                .contentShape(Rectangle())
                .onTapGesture { editingEntry = entry }
                .listRowBackground(rowBackground(for: entry))
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    // 左滑：已唱（已唱的歌显示撤销）
                    if entry.isSung {
                        Button {
                            withAnimation(.easeInOut(duration: 0.3)) { store.undoSung(entry) }
                        } label: {
                            Label("撤销", systemImage: "arrow.uturn.backward")
                        }
                        .tint(.orange)
                    } else {
                        Button {
                            withAnimation(.easeInOut(duration: 0.3)) { store.markSung(entry) }
                        } label: {
                            Label("已唱", systemImage: "checkmark")
                        }
                        .tint(.green)
                    }
                }
                .swipeActions(edge: .leading) {
                    // 右滑：重唱（进入歌词界面并投屏）
                    Button {
                        lyricsTarget = LyricsTarget(name: entry.songName)
                    } label: {
                        Label("重唱", systemImage: "music.mic")
                    }
                    .tint(.purple)
                }
            }
            .onMove { source, destination in store.move(from: source, to: destination) }
            .onDelete { offsets in store.delete(at: offsets) }
        }
        .listStyle(.plain)
        .onChange(of: scrollTarget) { target in
            guard let target = target else { return }
            withAnimation(.easeInOut(duration: 0.4)) {
                proxy.scrollTo(target, anchor: .center)
            }
            scrollTarget = nil
        }
        }
    }

    private func rowBackground(for entry: PerformanceEntry) -> Color? {
        return entry.id == projector.lastDrawnEntryId ? Color.purple.opacity(0.16) : nil
    }

    // MARK: - 投影状态条

    private var projectionBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "tv.fill")
                .foregroundColor(projector.isConnected ? .green : .orange)
            Text(projector.isConnected
                 ? "投影中 · 已连接 \(projector.peer.connectedMacName)"
                 : "投影已开启 · 正在连接 Mac…")
                .font(.caption.weight(.medium))
                .foregroundColor(.primary)
                .lineLimit(1)
            Spacer()
            Button("停止") { projector.stop() }
                .font(.caption.weight(.semibold))
                .foregroundColor(.red)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background((projector.isConnected ? Color.green : Color.orange).opacity(0.12))
    }

    // MARK: - 空状态

    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "music.mic")
                .font(.system(size: 56))
                .foregroundColor(.orange.opacity(0.7))
            Text("还没有排麦")
                .font(.title3.weight(.semibold))
            Text("点击右上角 ＋ 录入客人的桌号和歌名")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button {
                showingAdd = true
            } label: {
                Label("录入第一首", systemImage: "plus.circle.fill")
                    .font(.headline)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .padding(.top, 4)
            Spacer()
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 统计头部（计数 + 进度条）

struct StatsHeader: View {
    @EnvironmentObject var store: OpenMicStore

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                statCell(title: "待唱", value: store.pendingCount, color: .orange)
                Divider().frame(height: 28)
                statCell(title: "已唱", value: store.sungCount, color: .green)
                Divider().frame(height: 28)
                statCell(title: "共", value: store.totalCount, color: .primary)
            }

            ProgressView(value: store.progress)
                .tint(.green)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(.secondarySystemBackground))
        )
    }

    private func statCell(title: String, value: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundColor(color)
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 队列行

struct QueueRow: View {
    @EnvironmentObject var store: OpenMicStore
    let entry: PerformanceEntry
    let index: Int
    var isDrawn: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            // 序号圈
            ZStack {
                Circle()
                    .fill(entry.isSung ? Color.green.opacity(0.18)
                          : (isDrawn ? Color.purple : Color(.tertiarySystemFill)))
                    .frame(width: 30, height: 30)
                if entry.isSung {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.green)
                } else {
                    Text("\(index)")
                        .font(.footnote.weight(.bold).monospacedDigit())
                        .foregroundColor(isDrawn ? .white : .secondary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("桌 \(entry.tableNumber.isEmpty ? "—" : entry.tableNumber)")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        .foregroundColor(.accentColor)

                    if entry.isSung {
                        tag("已唱", .green)
                    } else if isDrawn {
                        tag("🎯 上场", .purple)
                    }
                }

                Text(entry.songName)
                    .font(.headline)
                    .strikethrough(entry.isSung, color: .secondary)
                    .foregroundColor(entry.isSung ? .secondary : .primary)
                    .lineLimit(1)
            }

            Spacer()

            // 快捷标记按钮
            Button {
                withAnimation(.easeInOut(duration: 0.3)) { store.toggleSung(entry) }
            } label: {
                Image(systemName: entry.isSung ? "arrow.uturn.backward.circle" : "checkmark.circle")
                    .font(.title2)
                    .foregroundColor(entry.isSung ? .orange : .green)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.15)))
            .foregroundColor(color)
    }
}

#Preview {
    let store = OpenMicStore()
    store.add(tableNumber: "1", songName: "海阔天空")
    store.add(tableNumber: "3", songName: "晴天")
    store.add(tableNumber: "3", songName: "稻香")
    return QueueListView()
        .environmentObject(store)
        .environmentObject(OpenMicProjector())
        .environmentObject(OpenMicSettings())
}

// MARK: - 随机抽歌（倒计时老虎机）弹窗
// 倒计时呼吸圆圈：倒计时归零自动定格选中，无需手动暂停。

/// 歌词页目标（fullScreenCover 用）
struct LyricsTarget: Identifiable {
    let id = UUID()
    let name: String
}

struct DrawSpinView: View {
    @EnvironmentObject var projector: OpenMicProjector
    @EnvironmentObject var settings: OpenMicSettings
    @Environment(\.dismiss) private var dismiss
    var onFinish: ((String) -> Void)? = nil   // 点「完成」后回调中签歌名（进入歌词页）
    @State private var circleScale: CGFloat = 0.94

    private var picked: Bool { projector.drawResult != nil }
    private var accent: Color { settings.spinColor.color }

    var body: some View {
        VStack(spacing: 22) {
            Text("随机抽歌")
                .font(.title2.weight(.bold))
                .padding(.top, 24)

            Text(picked ? "🎉 抽中" : "倒计时结束自动选定")
                .font(.headline)
                .foregroundColor(picked ? .green : .secondary)

            // 呼吸大圆圈：倒计时 + 当前跳动歌名；定格后变绿显示中签歌
            ZStack {
                Circle()
                    .fill((picked ? Color.green : accent).opacity((picked ? 0.20 : 0.14) * settings.spinOpacity))
                Circle()
                    .stroke((picked ? Color.green : accent).opacity(0.7 * settings.spinOpacity),
                            lineWidth: picked ? 5 : 3)

                VStack(spacing: 6) {
                    if !picked, let c = projector.spinCountdown {
                        Text("\(c)")
                            .font(.system(size: 72, weight: .heavy).monospacedDigit())
                            .foregroundColor(accent)
                            .id(c)
                            .transition(.opacity)
                    }
                    Text(projector.drawResult ?? projector.spinningSong ?? "—")
                        .font(.system(size: picked ? 32 : 20, weight: .heavy))
                        .foregroundColor(.primary)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.4)
                        .lineLimit(2)
                        .padding(.horizontal, 28)
                        .id(projector.spinningSong)   // 切换时触发刷新
                }
            }
            .frame(width: 250, height: 250)
            .scaleEffect(circleScale)
            .onChange(of: picked) { p in
                guard p else { return }
                // 定格：停止呼吸，弹一下放大
                withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { circleScale = 1.06 }
            }

            Spacer()

            if picked {
                Button {
                    let songName = projector.drawResult
                    projector.endDraw()
                    dismiss()
                    if let songName = songName {
                        onFinish?(songName)   // 进入歌词显示流程
                    }
                } label: {
                    Label("完成，进入歌词", systemImage: "music.note.list")
                        .font(.title3.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .padding(.horizontal, 24)
            }

            Text(picked ? "已选中，停留在原位" : "正在随机跳动，归零定格…")
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.bottom, 20)
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(projector.isSpinning)
        .onAppear {
            projector.startSpin()
            // 呼吸动画：0.94 ↔ 1.05 无限往复
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                circleScale = 1.05
            }
        }
        .onDisappear { projector.endDraw() }
    }
}
