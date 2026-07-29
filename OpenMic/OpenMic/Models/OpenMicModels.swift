// OpenMicModels.swift
// 民谣开放麦 - 数据模型
//
// 使用场景：晚场开放麦，客人按桌报名点歌。服务员按顺序录入「桌号 + 歌名」，
// App 形成一条上场队列；客人依次上台演唱，唱完一首即标记「已唱」。

import Foundation

/// 一条排麦记录：某桌客人报名的一首歌
struct PerformanceEntry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()

    /// 桌号（允许 "8"、"A3"、"包间1" 等任意字符串）
    var tableNumber: String

    /// 歌名
    var songName: String

    /// 是否已唱完
    var isSung: Bool = false

    /// 录入时间（用于排序兜底）
    var createdAt: Date = Date()

    /// 唱完时间（撤销后清空）
    var sungAt: Date? = nil

    init(id: UUID = UUID(),
         tableNumber: String,
         songName: String,
         isSung: Bool = false,
         createdAt: Date = Date(),
         sungAt: Date? = nil) {
        self.id = id
        self.tableNumber = tableNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        self.songName = songName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isSung = isSung
        self.createdAt = createdAt
        self.sungAt = sungAt
    }
}

/// 按桌号分组后的结果
struct TableGroup: Identifiable {
    var id: String { tableNumber }
    let tableNumber: String
    let items: [PerformanceEntry]

    var sungCount: Int { items.filter { $0.isSung }.count }
    var totalCount: Int { items.count }
    var allSung: Bool { totalCount > 0 && sungCount == totalCount }
}
