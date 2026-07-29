// OpenMicApp.swift
// 民谣开放麦 - App 入口
//
// 服务员用：晚场开放麦排麦管理。按桌录入点歌 → 形成上场队列 → 唱完标记已唱。

import SwiftUI

@main
struct OpenMicApp: App {
    @StateObject private var store = OpenMicStore()
    @StateObject private var projector = OpenMicProjector()
    @StateObject private var settings = OpenMicSettings()

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)   // 固定黑夜模式，不随系统切换
                .environmentObject(store)
                .environmentObject(projector)
                .environmentObject(settings)
                .onAppear {
                    // 排麦时屏幕常亮，避免服务员频繁点亮
                    UIApplication.shared.isIdleTimerDisabled = true
                    // 绑定投影管理器到数据源（队列变动自动重推看板）+ 设置
                    projector.settings = settings
                    projector.attach(store: store)
                }
        }
    }
}
