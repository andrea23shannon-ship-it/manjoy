// ScreenManager.swift
// Mac端 - 外接屏幕（投影仪）管理
// 检测副屏，在副屏上全屏显示歌词窗口

import SwiftUI
import AppKit

class ScreenManager: ObservableObject {
    @Published var externalScreens: [NSScreen] = []
    @Published var isProjecting = false
    @Published var selectedScreenIndex: Int = 0

    /// 投影内容模式：false = 歌词投影（默认/原有），true = 开放麦排麦看板
    @Published var boardMode: Bool = false

    // 自动投影：检测到外接屏幕时自动开始投影
    @Published var autoProjection: Bool {
        didSet { UserDefaults.standard.set(autoProjection, forKey: "autoProjection") }
    }

    // 预览缩放比例
    @Published var previewScale: CGFloat = 1.0  // 1.0 = 100%, 0.7 = 70%, 0.5 = 50%

    // 在缩放基础上微调宽高（像素）
    @Published var previewWidthAdjust: CGFloat = 0
    @Published var previewHeightAdjust: CGFloat = 0

    private var projectionWindow: NSWindow?
    private var projectionHostingView: NSHostingView<AnyView>?
    private var screenObserver: Any?

    /// 弱引用 AppState，用于自动投影时调用 startProjection
    weak var appState: AppState?

    /// 标记：投影是否因屏幕断开而被动关闭（区别于用户主动停止）
    /// true = HDMI意外断开导致投影关闭，重新接入时应自动恢复
    /// false = 用户主动点击停止投影，重新接入时不自动恢复（除非 autoProjection 开启）
    private var wasProjectingBeforeDisconnect = false

    init() {
        // 从 UserDefaults 读取自动投影设置（默认开启）
        self.autoProjection = UserDefaults.standard.object(forKey: "autoProjection") != nil
            ? UserDefaults.standard.bool(forKey: "autoProjection")
            : true
        updateScreens()
        // 监听屏幕连接/断开
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleScreenChange()
        }
    }

    deinit {
        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        projectionWindow?.orderOut(nil)
    }

    /// 处理屏幕变化事件（连接/断开）
    private func handleScreenChange() {
        let hadExternalScreen = !externalScreens.isEmpty
        let wasProjecting = isProjecting
        updateScreens()
        let hasNow = !externalScreens.isEmpty

        // 屏幕断开时：如果正在投影，标记为"意外断开"
        if hadExternalScreen && !hasNow && wasProjecting {
            wasProjectingBeforeDisconnect = true
            appState?.addLog("投影仪已断开，等待重新接入后自动恢复投影...")
        }

        // 屏幕重新接入时：判断是否需要自动开始投影
        if !hadExternalScreen && hasNow && !isProjecting {
            // 情况1：之前正在投影时意外断开 → 无条件自动恢复
            // 情况2：首次接入 → 根据 autoProjection 设置决定
            let shouldAutoStart = wasProjectingBeforeDisconnect || autoProjection

            if shouldAutoStart, let appState = appState {
                let isReconnect = wasProjectingBeforeDisconnect
                wasProjectingBeforeDisconnect = false

                // 延迟 0.5 秒，等屏幕参数稳定后再开始投影
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self = self, self.hasExternalScreen, !self.isProjecting else { return }
                    self.startProjection(appState: appState)
                    appState.addLog(isReconnect
                        ? "投影仪重新接入，已自动恢复投影"
                        : "检测到投影仪接入，已自动开始投影")
                }
            }
        }
    }

    /// 刷新可用屏幕列表
    func updateScreens() {
        let allScreens = NSScreen.screens
        // 排除主屏幕，只保留外接屏幕
        if allScreens.count > 1 {
            externalScreens = Array(allScreens.dropFirst())
        } else {
            externalScreens = []
        }

        // 如果正在投影但屏幕断开了，关闭投影
        if isProjecting && externalScreens.isEmpty {
            closeProjection()
        }

        // 校正选中索引
        if selectedScreenIndex >= externalScreens.count {
            selectedScreenIndex = max(0, externalScreens.count - 1)
        }
    }

    /// 有外接屏幕可用
    var hasExternalScreen: Bool {
        !externalScreens.isEmpty
    }

    /// 当前选中的外接屏幕
    var targetScreen: NSScreen? {
        guard selectedScreenIndex < externalScreens.count else { return nil }
        return externalScreens[selectedScreenIndex]
    }

    /// 在外接屏幕上全屏显示歌词（原有入口，语义不变：始终切到歌词模式）
    func startProjection(appState: AppState) {
        boardMode = false
        presentProjection(appState: appState)
    }

    /// 显示开放麦排麦看板（投影内容切换为看板）
    func showOpenMicBoard(appState: AppState) {
        boardMode = true
        presentProjection(appState: appState)
    }

    /// 退出看板模式 → 若仍在投影则切回歌词内容；不在投影则忽略
    func exitBoardMode(appState: AppState) {
        guard boardMode else { return }
        boardMode = false
        if isProjecting {
            presentProjection(appState: appState)
        }
    }

    /// 在外接屏幕上全屏呈现投影内容（按 boardMode 选择歌词视图或看板视图）
    private func presentProjection(appState: AppState) {
        guard let screen = targetScreen else { return }

        let frame = screen.frame

        // 复用或创建窗口
        let window: NSWindow
        if let existing = projectionWindow {
            window = existing
        } else {
            window = NSWindow(
                contentRect: frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            window.level = .screenSaver          // 最高层级，覆盖菜单栏和Dock
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false
            window.isMovableByWindowBackground = false
            window.collectionBehavior = [.fullScreenNone, .canJoinAllSpaces, .stationary]
            window.acceptsMouseMovedEvents = true
            window.hidesOnDeactivate = false        // 切到其他app时不隐藏
            window.canHide = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.toolbar = nil
            // 防止窗口关闭时释放（由我们手动管理生命周期）
            window.isReleasedWhenClosed = false
            projectionWindow = window
        }

        // 设置 SwiftUI 内容（按模式选择：歌词投影 / 开放麦看板）
        let rootView: AnyView = boardMode
            ? AnyView(OpenMicBoardView().environmentObject(appState).ignoresSafeArea())
            : AnyView(LyricsProjectionView().environmentObject(appState).ignoresSafeArea())
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.layer?.backgroundColor = NSColor.black.cgColor
        window.contentView = hostingView
        projectionHostingView = hostingView

        // 全屏覆盖整个外接屏幕（包括菜单栏区域）
        window.setFrame(frame, display: true)
        window.makeKeyAndOrderFront(nil)

        // 在投影屏幕隐藏菜单栏
        NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]

        isProjecting = true
    }

    /// 关闭投影
    func closeProjection() {
        isProjecting = false

        // 恢复菜单栏和Dock
        NSApp.presentationOptions = []

        guard let window = projectionWindow else { return }

        // 1. 先隐藏窗口
        window.orderOut(nil)

        // 2. 替换 rootView 为空视图（安全解除 EnvironmentObject 绑定，不释放 NSHostingView）
        projectionHostingView?.rootView = AnyView(Color.black)
        projectionHostingView = nil

        // 窗口保留不 close，下次 startProjection 复用
        // 这样彻底避免 NSHostingView 释放链导致 EXC_BAD_ACCESS
    }

    /// 用户主动停止投影（重置意外断开标记，不会触发自动重连）
    func stopProjectionManually() {
        wasProjectingBeforeDisconnect = false
        closeProjection()
    }

    /// 切换投影
    func toggleProjection(appState: AppState) {
        if isProjecting {
            stopProjectionManually()
        } else {
            startProjection(appState: appState)
        }
    }

    /// 屏幕描述（用于UI展示）
    func screenDescription(_ screen: NSScreen) -> String {
        let size = screen.frame.size
        return "\(screen.localizedName) (\(Int(size.width))x\(Int(size.height)))"
    }
}
