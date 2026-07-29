// OpenMicStore.swift
// 民谣开放麦 - 状态与本地持久化
//
// 队列以数组顺序为「上场顺序」的权威来源。所有改动即时写入本地 JSON 文件，
// App 重启后自动恢复当晚的排麦队列。

import Foundation
import Combine

final class OpenMicStore: ObservableObject {

    /// 排麦队列（数组顺序 = 上场顺序）
    @Published private(set) var entries: [PerformanceEntry] = []

    /// 历史记录：所有录入过的歌（含已被「重置全场/清除已唱」删掉的），按天回看
    @Published private(set) var history: [PerformanceEntry] = []

    /// 上次使用的桌号（方便服务员连续录入同桌多首歌）
    @Published var lastUsedTable: String = ""

    /// 数据变动回调（投影管理器据此自动重推看板）
    var onChange: (() -> Void)?

    private let fileName = "openmic_queue.json"
    private let historyFileName = "openmic_history.json"

    init() {
        load()
        loadHistory()
    }

    // MARK: - 统计

    var totalCount: Int { entries.count }
    var sungCount: Int { entries.filter { $0.isSung }.count }
    var pendingCount: Int { entries.filter { !$0.isSung }.count }

    /// 正在/即将上场（队列中第一个未唱）
    var onStageEntry: PerformanceEntry? { entries.first { !$0.isSung } }

    /// 下一位（第二个未唱）
    var nextEntry: PerformanceEntry? {
        let pending = entries.filter { !$0.isSung }
        return pending.count >= 2 ? pending[1] : nil
    }

    /// 演出进度 0~1
    var progress: Double {
        totalCount == 0 ? 0 : Double(sungCount) / Double(totalCount)
    }

    // MARK: - 增删改

    /// 新增一条排麦记录，追加到队列末尾
    func add(tableNumber: String, songName: String) {
        let table = tableNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let song = songName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !song.isEmpty else { return }
        let entry = PerformanceEntry(tableNumber: table, songName: song)
        entries.append(entry)
        lastUsedTable = table
        // 同步写入历史（即使之后被重置/删除，历史仍保留）
        history.append(entry)
        saveHistory()
        save()
    }

    /// 编辑某条记录的桌号与歌名
    func update(_ entry: PerformanceEntry, tableNumber: String, songName: String) {
        guard let idx = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let song = songName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !song.isEmpty else { return }
        entries[idx].tableNumber = tableNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        entries[idx].songName = song
        syncHistory(entries[idx])
        save()
    }

    /// 标记为已唱，并沉到队列底部（顶部始终保持待唱的现场队列）
    func markSung(_ entry: PerformanceEntry) {
        guard let idx = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        var e = entries.remove(at: idx)
        e.isSung = true
        e.sungAt = Date()
        entries.append(e)
        syncHistory(e)
        save()
    }

    /// 撤销已唱，回到待唱队列的底部（已唱区之上）
    func undoSung(_ entry: PerformanceEntry) {
        guard let idx = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        var e = entries.remove(at: idx)
        e.isSung = false
        e.sungAt = nil
        let insertAt = entries.firstIndex(where: { $0.isSung }) ?? entries.count
        entries.insert(e, at: insertAt)
        syncHistory(e)
        save()
    }

    /// 切换已唱/未唱
    func toggleSung(_ entry: PerformanceEntry) {
        if entry.isSung { undoSung(entry) } else { markSung(entry) }
    }

    /// 删除
    func delete(_ entry: PerformanceEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    /// 按 IndexSet 删除（List 滑动/编辑）
    func delete(at offsets: IndexSet) {
        entries.remove(atOffsets: offsets)
        save()
    }

    /// 拖动调整上场顺序
    func move(from source: IndexSet, to destination: Int) {
        entries.move(fromOffsets: source, toOffset: destination)
        save()
    }

    /// 将某条记录移到队首（随机抽歌中签后使其成为「上场」）
    func moveToFront(_ entry: PerformanceEntry) {
        guard let idx = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let e = entries.remove(at: idx)
        entries.insert(e, at: 0)
        save()
    }

    /// 清空整场（重置当晚队列）
    func resetNight() {
        entries.removeAll()
        save()
    }

    /// 一键清除所有「已唱」记录
    func clearSung() {
        entries.removeAll { $0.isSung }
        save()
    }

    // MARK: - 历史记录

    /// 把队列中某条的最新状态同步进历史
    private func syncHistory(_ e: PerformanceEntry) {
        guard let i = history.firstIndex(where: { $0.id == e.id }) else { return }
        history[i] = e
        saveHistory()
    }

    /// 某一天录入的所有歌（按录入时间排序）
    func historyEntries(on date: Date) -> [PerformanceEntry] {
        let cal = Calendar.current
        return history
            .filter { cal.isDate($0.createdAt, inSameDayAs: date) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    /// 历史中有记录的天数
    var historyDayCount: Int {
        Set(history.map { Calendar.current.startOfDay(for: $0.createdAt) }).count
    }

    private var historyFileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent(historyFileName)
    }

    private func saveHistory() {
        do {
            let data = try JSONEncoder().encode(history)
            try data.write(to: historyFileURL, options: [.atomic])
        } catch {
            print("[OpenMicStore] 历史保存失败: \(error.localizedDescription)")
        }
    }

    private func loadHistory() {
        let url = historyFileURL
        if FileManager.default.fileExists(atPath: url.path),
           let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([PerformanceEntry].self, from: data) {
            history = list
        }
        // 迁移：首次启用历史功能时，把当前队列补进历史
        if history.isEmpty && !entries.isEmpty {
            history = entries
            saveHistory()
        }
    }

    // MARK: - 按桌号分组

    /// 按桌号分组，桌号做自然排序（数字优先按数值，其余按字典序）
    func groupedByTable() -> [TableGroup] {
        let groups = Dictionary(grouping: entries) { $0.tableNumber.isEmpty ? "（未填桌号）" : $0.tableNumber }
        return groups
            .map { TableGroup(tableNumber: $0.key, items: $0.value) }
            .sorted { lhs, rhs in
                naturalLess(lhs.tableNumber, rhs.tableNumber)
            }
    }

    /// 自然排序比较：纯数字按数值比，否则按本地化字典序
    private func naturalLess(_ a: String, _ b: String) -> Bool {
        if let na = Int(a), let nb = Int(b) { return na < nb }
        if Int(a) != nil { return true }   // 纯数字排在前
        if Int(b) != nil { return false }
        return a.localizedStandardCompare(b) == .orderedAscending
    }

    /// 某条记录在整个队列中的序号（从 1 开始）
    func displayIndex(of entry: PerformanceEntry) -> Int {
        (entries.firstIndex(where: { $0.id == entry.id }) ?? 0) + 1
    }

    // MARK: - 持久化

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent(fileName)
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(entries)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            print("[OpenMicStore] 保存失败: \(error.localizedDescription)")
        }
        // 通知投影管理器队列已变动（自动重推看板）
        onChange?()
    }

    private func load() {
        let url = fileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let data = try Data(contentsOf: url)
            entries = try JSONDecoder().decode([PerformanceEntry].self, from: data)
        } catch {
            print("[OpenMicStore] 读取失败: \(error.localizedDescription)")
        }
    }
}

// MARK: - 设置（动画速度 / 最大抽奖次数），本地持久化

final class OpenMicSettings: ObservableObject {

    /// 抽奖圆圈颜色（App 弹窗与投影端呼吸圆圈共用）
    enum SpinColor: String, CaseIterable, Identifiable {
        case purple, orange, blue, green, red, gold
        var id: String { rawValue }
        var label: String {
            switch self {
            case .purple: return "紫"
            case .orange: return "橙"
            case .blue:   return "蓝"
            case .green:  return "绿"
            case .red:    return "红"
            case .gold:   return "金"
            }
        }
    }

    enum SpinSpeed: String, CaseIterable, Identifiable {
        case slow, normal, fast
        var id: String { rawValue }
        var label: String {
            switch self {
            case .slow:   return "慢"
            case .normal: return "正常"
            case .fast:   return "快"
            }
        }
        /// 老虎机每跳一格的间隔（秒），越小越快
        var interval: Double {
            switch self {
            case .slow:   return 0.16
            case .normal: return 0.09
            case .fast:   return 0.045
            }
        }
    }

    /// 抽奖动画速度
    @Published var spinSpeed: SpinSpeed {
        didSet { UserDefaults.standard.set(spinSpeed.rawValue, forKey: "om_spinSpeed") }
    }

    /// 投影看板副标题（显示在「今晚开放麦」旁边，可自定义）
    @Published var boardSubtitle: String {
        didSet { UserDefaults.standard.set(boardSubtitle, forKey: "om_boardSubtitle") }
    }

    /// 抽奖圆圈颜色
    @Published var spinColor: SpinColor {
        didSet { UserDefaults.standard.set(spinColor.rawValue, forKey: "om_spinColor") }
    }

    /// 抽奖圆圈透明度（0.2~1.0，越小越透）
    @Published var spinOpacity: Double {
        didSet { UserDefaults.standard.set(spinOpacity, forKey: "om_spinOpacity") }
    }

    /// 抽歌倒计时秒数（倒计时结束自动定格选中）
    @Published var drawCountdown: Int {
        didSet { UserDefaults.standard.set(drawCountdown, forKey: "om_drawCountdown") }
    }

    /// 最大抽奖次数；0 = 不限
    @Published var maxDraws: Int {
        didSet { UserDefaults.standard.set(maxDraws, forKey: "om_maxDraws") }
    }

    /// 今晚已抽次数
    @Published var drawCount: Int {
        didSet { UserDefaults.standard.set(drawCount, forKey: "om_drawCount") }
    }

    /// 轮唱内定歌曲，按数组顺序依次作为接下来三次抽奖结果
    @Published private(set) var rotationSongIds: [UUID] {
        didSet {
            UserDefaults.standard.set(
                rotationSongIds.map(\.uuidString),
                forKey: "om_rotationSongIds"
            )
        }
    }

    /// 下一首轮唱歌曲在 rotationSongIds 中的位置
    @Published private(set) var rotationNextIndex: Int {
        didSet {
            UserDefaults.standard.set(rotationNextIndex, forKey: "om_rotationNextIndex")
        }
    }

    init() {
        let raw = UserDefaults.standard.string(forKey: "om_spinSpeed") ?? SpinSpeed.normal.rawValue
        spinSpeed = SpinSpeed(rawValue: raw) ?? .normal
        boardSubtitle = UserDefaults.standard.string(forKey: "om_boardSubtitle") ?? "随机抽歌上场，每桌一人"
        let colorRaw = UserDefaults.standard.string(forKey: "om_spinColor") ?? SpinColor.purple.rawValue
        spinColor = SpinColor(rawValue: colorRaw) ?? .purple
        let op = UserDefaults.standard.double(forKey: "om_spinOpacity")
        spinOpacity = op > 0 ? min(max(op, 0.2), 1.0) : 1.0                // 默认 1.0（不透明度系数）
        let cd = UserDefaults.standard.integer(forKey: "om_drawCountdown")
        drawCountdown = cd > 0 ? cd : 5                                    // 默认 5 秒
        maxDraws = UserDefaults.standard.integer(forKey: "om_maxDraws")    // 默认 0 = 不限
        drawCount = UserDefaults.standard.integer(forKey: "om_drawCount")
        let savedRotationSongIds = Array(
            (UserDefaults.standard.stringArray(forKey: "om_rotationSongIds") ?? [])
                .compactMap(UUID.init(uuidString:))
                .prefix(3)
        )
        rotationSongIds = savedRotationSongIds
        rotationNextIndex = min(
            max(UserDefaults.standard.integer(forKey: "om_rotationNextIndex"), 0),
            savedRotationSongIds.count
        )
    }

    /// 是否不限次数
    var isUnlimited: Bool { maxDraws <= 0 }

    /// 是否还能继续抽
    var canDraw: Bool { isUnlimited || drawCount < maxDraws }

    /// 剩余次数（不限时为 nil）
    var remaining: Int? { isUnlimited ? nil : max(0, maxDraws - drawCount) }

    /// 选满三首后，轮唱计划才会接管抽奖结果
    var isRotationReady: Bool { rotationSongIds.count == 3 }

    /// 尚未执行的轮唱歌曲数量
    var rotationRemainingCount: Int {
        guard isRotationReady else { return 0 }
        return max(0, rotationSongIds.count - rotationNextIndex)
    }

    func rotationOrder(of id: UUID) -> Int? {
        rotationSongIds.firstIndex(of: id).map { $0 + 1 }
    }

    /// 在仍可抽取的歌曲中，取得下一首有效的轮唱歌曲
    func nextRotationSongID(eligibleIds: Set<UUID>) -> UUID? {
        guard isRotationReady, rotationNextIndex < rotationSongIds.count else { return nil }
        return rotationSongIds[rotationNextIndex...].first { eligibleIds.contains($0) }
    }

    /// 轮唱歌曲成功中签后才推进进度；被删或已唱的歌曲会自动跨过
    func consumeRotationSong(_ id: UUID) {
        guard isRotationReady,
              let index = rotationSongIds.firstIndex(of: id),
              index >= rotationNextIndex else { return }
        rotationNextIndex = index + 1
    }

    /// 点击顺序就是轮唱顺序。任何修改都会从第 1 首重新开始。
    func toggleRotationSong(_ id: UUID) {
        if let index = rotationSongIds.firstIndex(of: id) {
            rotationSongIds.remove(at: index)
        } else {
            guard rotationSongIds.count < 3 else { return }
            rotationSongIds.append(id)
        }
        rotationNextIndex = 0
    }

    func restartRotation() {
        rotationNextIndex = 0
    }

    func clearRotationSongs() {
        rotationSongIds = []
        rotationNextIndex = 0
    }

    /// 删除排麦歌曲后清掉失效选择，避免占住三个名额
    func pruneRotationSongs(validIds: Set<UUID>) {
        let validSelections = rotationSongIds.filter { validIds.contains($0) }
        guard validSelections != rotationSongIds else { return }
        rotationSongIds = validSelections
        rotationNextIndex = 0
    }

    func resetDrawCount() {
        drawCount = 0
        restartRotation()
    }
}
