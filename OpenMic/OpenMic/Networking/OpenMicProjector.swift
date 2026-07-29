// OpenMicProjector.swift
// 民谣开放麦 - 投影管理器
//
// 把当前排麦队列打包成看板数据，通过 Multipeer 推送给 Mac 投影。
// 队列每次变动（增删改/标记已唱/排序）自动重推，看板实时刷新。
//
// 随机抽歌（老虎机）：App 端用定时器让高亮在待唱卡片间快速随机跳动，
// 每跳一格推送一次 spinHighlightId；倒计时归零时定格。若设置了三首轮唱歌曲，
// 接下来三次会按选择顺序定格，执行完后自动恢复普通随机。

import Foundation
import Combine

final class OpenMicProjector: ObservableObject {
    @Published var isProjecting = false

    /// 底层 Multipeer 客户端（连接状态供 UI 显示）
    let peer = OpenMicMultipeer()

    /// 看板标题
    var boardTitle = "今晚开放麦"

    // 抽歌（老虎机）状态
    @Published var isSpinning = false
    @Published var spinningSong: String?    // 当前高亮的歌名（供 App 弹窗显示）
    @Published var drawResult: String?      // 定格后选中的歌名
    @Published var lastDrawnEntryId: UUID?  // 中签条目ID（App 列表滚动定位/高亮用）
    @Published var spinCountdown: Int?      // 倒计时剩余秒数（nil=未在倒计时）

    /// 歌词投屏会话进行中（true 时暂停看板推送，避免把 Mac 从歌词切回看板）
    @Published var lyricsActive = false

    /// 歌词投屏中连接恢复时的回调（由歌词页注入，用于重发歌曲与进度）
    var onLyricsReconnect: (() -> Void)?

    private weak var store: OpenMicStore?
    weak var settings: OpenMicSettings?
    private var cancellables = Set<AnyCancellable>()

    private var spinTimer: Timer?
    private var countdownTimer: Timer?
    private var spinIds: [String] = []       // 参与抽签的卡片ID（待唱）
    private var spinIndex = 0
    private var currentSpinHighlightId: String?
    private var forcedWinnerId: String?       // 本轮需要按轮唱计划定格的歌曲

    init() {
        peer.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
        peer.onConnected = { [weak self] in
            guard let self = self else { return }
            if self.lyricsActive {
                // 歌词投屏中重连：重发当前歌曲与进度，而不是把 Mac 切回看板
                self.onLyricsReconnect?()
            } else if self.isProjecting {
                self.push(show: true)
            }
        }
    }

    var isConnected: Bool { peer.isConnected }
    var statusMessage: String { peer.statusMessage }

    /// 绑定数据源，并在每次数据变动时自动重推
    func attach(store: OpenMicStore) {
        self.store = store
        // 设置变化（如抽奖次数/上限/重置）时，若正在投影则重推，使看板的「已抽次数」实时刷新
        settings?.objectWillChange
            .sink { [weak self] in
                guard let self = self, self.isProjecting, !self.isSpinning, !self.lyricsActive else { return }
                DispatchQueue.main.async { self.push(show: true) }
            }
            .store(in: &cancellables)
        store.onChange = { [weak self] in
            guard let self = self else { return }
            self.settings?.pruneRotationSongs(
                validIds: Set(self.store?.entries.map(\.id) ?? [])
            )
            guard self.isProjecting, !self.isSpinning, !self.lyricsActive else { return }
            // 若中签高亮的歌已唱完或被删除，自动取消高亮
            if let hid = self.currentSpinHighlightId,
               !(self.store?.entries.contains { $0.id.uuidString == hid && !$0.isSung } ?? false) {
                self.currentSpinHighlightId = nil
                self.lastDrawnEntryId = nil
            }
            self.push(show: true)
        }
        peer.startSearching()
    }

    func toggle() {
        isProjecting ? stop() : start()
    }

    func start() {
        isProjecting = true
        peer.startSearching()
        push(show: true)
    }

    func stop() {
        push(show: false)
        isProjecting = false
    }

    // MARK: - 随机抽歌（老虎机）

    /// 开始转动：橙色高亮在待唱卡片间快速顺序跳动
    func startSpin() {
        guard let store = store else { return }
        guard settings?.canDraw ?? true else { return }   // 达到最大抽奖次数则不再转动
        let pending = store.entries.filter { !$0.isSung }
        guard !pending.isEmpty else { return }

        if !isProjecting {
            isProjecting = true
            peer.startSearching()
        }

        spinIds = pending.map { $0.id.uuidString }
        forcedWinnerId = settings?
            .nextRotationSongID(eligibleIds: Set(pending.map(\.id)))?
            .uuidString
        spinIndex = 0
        drawResult = nil
        isSpinning = true

        let interval = settings?.spinSpeed.interval ?? 0.09
        spinTimer?.invalidate()
        spinTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self = self, !self.spinIds.isEmpty else { return }
            self.spinIndex = self.nextRandomIndex()   // 随机跳，不按顺序
            self.emitSpinFrame()
        }

        // 倒计时：每秒 -1，归零时自动定格（无需手动暂停）
        spinCountdown = max(1, settings?.drawCountdown ?? 5)
        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, let c = self.spinCountdown else { return }
            if c <= 1 {
                self.pauseSpin()                       // 倒计时结束 → 自动选中当前高亮
            } else {
                self.spinCountdown = c - 1
                self.push(show: true)                  // 看板倒计时数字刷新
            }
        }
        emitSpinFrame()
    }

    /// 随机选下一格（避免与当前同一格，看起来才像在跳）
    private func nextRandomIndex() -> Int {
        guard spinIds.count > 1 else { return 0 }
        var i = Int.random(in: 0..<spinIds.count)
        if i == spinIndex { i = (i + 1) % spinIds.count }
        return i
    }

    /// 定格：轮唱计划优先，否则选择当前随机高亮卡片
    @discardableResult
    func pauseSpin() -> String? {
        guard isSpinning else { return nil }
        spinTimer?.invalidate()
        spinTimer = nil
        countdownTimer?.invalidate()
        countdownTimer = nil
        spinCountdown = nil
        isSpinning = false

        guard !spinIds.isEmpty, spinIndex < spinIds.count, let store = store else { return nil }

        let eligibleIds = Set(
            store.entries
                .filter { !$0.isSung }
                .map { $0.id.uuidString }
        )
        let randomWinnerId = eligibleIds.contains(spinIds[spinIndex])
            ? spinIds[spinIndex]
            : spinIds.first(where: eligibleIds.contains)
        let rotationWinnerId = forcedWinnerId.flatMap {
            eligibleIds.contains($0) ? $0 : nil
        }
        guard let winnerId = rotationWinnerId ?? randomWinnerId,
              let winner = store.entries.first(where: { $0.id.uuidString == winnerId }) else {
            forcedWinnerId = nil
            return nil
        }

        spinIndex = spinIds.firstIndex(of: winnerId) ?? spinIndex
        let usedRotationWinner = winnerId == forcedWinnerId
        forcedWinnerId = nil

        currentSpinHighlightId = winnerId   // 保持高亮停在中签歌原位
        lastDrawnEntryId = winner.id        // 供 App 列表滚动定位
        drawResult = winner.songName
        spinningSong = winner.songName
        if let settings {
            if usedRotationWinner {
                settings.consumeRotationSong(winner.id)
            }
            settings.drawCount += 1
        }
        push(show: true)
        return winner.songName
    }

    /// 关闭抽歌弹窗后清理。中途取消则撤掉高亮；已选中则保留高亮（中签歌继续高亮在原位）。
    func endDraw() {
        if isSpinning {
            // 中途取消：停止并清除高亮
            spinTimer?.invalidate()
            spinTimer = nil
            countdownTimer?.invalidate()
            countdownTimer = nil
            spinCountdown = nil
            isSpinning = false
            currentSpinHighlightId = nil
            lastDrawnEntryId = nil
            if isProjecting { push(show: true) }
        }
        forcedWinnerId = nil
        spinningSong = nil
        drawResult = nil
    }

    // MARK: - 歌词投屏会话

    /// 进入歌词投屏：暂停看板推送（Mac 收到 songLoaded 后自动切到歌词投影）
    func beginLyricsSession() {
        lyricsActive = true
        peer.startSearching()   // 确保连接
    }

    /// 退出歌词投屏：恢复看板推送，Mac 自动切回排麦看板
    func endLyricsSession() {
        guard lyricsActive else { return }
        lyricsActive = false
        peer.send(.playbackControl(action: .stop))
        if isProjecting {
            // 稍等 Mac 处理完 stop，再推看板把投影切回排麦
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self = self, self.isProjecting, !self.lyricsActive else { return }
                self.push(show: true)
            }
        }
    }

    /// 清除抽中高亮，看板同步恢复
    func clearDrawHighlight() {
        guard !isSpinning else { return }
        currentSpinHighlightId = nil
        lastDrawnEntryId = nil
        spinningSong = nil
        drawResult = nil
        if isProjecting { push(show: true) }
    }

    private func emitSpinFrame() {
        guard spinIndex < spinIds.count else { return }
        currentSpinHighlightId = spinIds[spinIndex]
        if let store = store,
           let e = store.entries.first(where: { $0.id.uuidString == currentSpinHighlightId }) {
            spinningSong = e.songName
        }
        push(show: true)
    }

    // MARK: - 推送

    private func push(show: Bool) {
        guard let store = store else { return }
        // App 仅有随机抽歌模式：始终推送抽奖数据，看板不显示「下一位」
        let payload = Self.buildPayload(store: store, title: boardTitle, show: show,
                                        spinHighlightId: currentSpinHighlightId,
                                        drawCount: settings?.drawCount,
                                        maxDraws: settings?.maxDraws,
                                        spinCountdown: spinCountdown,
                                        spinColor: settings?.spinColor.rawValue,
                                        spinOpacity: settings?.spinOpacity,
                                        includeNextHint: false,
                                        subtitle: settings?.boardSubtitle)
        peer.send(.openMicQueue(payload))
    }

    static func buildPayload(store: OpenMicStore, title: String, show: Bool,
                             spinHighlightId: String? = nil,
                             drawCount: Int? = nil, maxDraws: Int? = nil,
                             spinCountdown: Int? = nil,
                             spinColor: String? = nil,
                             spinOpacity: Double? = nil,
                             includeNextHint: Bool = true,
                             subtitle: String? = nil) -> OpenMicQueuePayload {
        let items = store.entries.enumerated().map { index, e in
            OpenMicBoardItem(
                id: e.id.uuidString,
                order: index + 1,
                table: e.tableNumber,
                song: e.songName,
                isSung: e.isSung
            )
        }
        return OpenMicQueuePayload(
            show: show,
            title: title,
            items: items,
            sungCount: store.sungCount,
            totalCount: store.totalCount,
            onStageId: store.onStageEntry?.id.uuidString,
            nextId: includeNextHint ? store.nextEntry?.id.uuidString : nil,
            spinHighlightId: spinHighlightId,
            drawCount: drawCount,
            maxDraws: maxDraws,
            spinCountdown: spinCountdown,
            spinColor: spinColor,
            spinOpacity: spinOpacity,
            subtitle: subtitle
        )
    }
}
