// ScreenManager.swift
// Mac端 - 多外接屏幕、投影窗口与 LED 映射管理

import AppKit
import CoreGraphics
import SwiftUI

final class ScreenManager: ObservableObject {
    typealias ScreenID = UInt32

    @Published private(set) var externalScreens: [NSScreen] = []
    @Published private(set) var isProjecting = false
    @Published private(set) var activeProjectionScreenIDs: Set<ScreenID> = []
    @Published private(set) var mappingProfiles: [String: ProjectionMappingProfile]
    @Published private(set) var calibrationScreenIDs: Set<ScreenID> = []

    // 保留旧接口，供现有代码和偏好设置兼容；多屏投影不再只使用该索引。
    @Published var selectedScreenIndex: Int = 0
    @Published var boardMode: Bool = false

    @Published var autoProjection: Bool {
        didSet {
            UserDefaults.standard.set(autoProjection, forKey: Self.autoProjectionKey)
        }
    }

    // 旧版预览偏好继续保留，避免用户升级后设置丢失。
    @Published var previewScale: CGFloat = 1.0
    @Published var previewWidthAdjust: CGFloat = 0
    @Published var previewHeightAdjust: CGFloat = 0

    weak var appState: AppState? {
        didSet {
            guard appState !== oldValue else { return }
            activateAutoProjectionAfterLaunchIfNeeded()
        }
    }

    private final class ProjectionWindowSession {
        let window: NSWindow
        let hostingView: NSHostingView<AnyView>
        var lastUsedSequence: UInt64

        init(
            window: NSWindow,
            hostingView: NSHostingView<AnyView>,
            lastUsedSequence: UInt64
        ) {
            self.window = window
            self.hostingView = hostingView
            self.lastUsedSequence = lastUsedSequence
        }
    }

    private static let autoProjectionKey = "autoProjection"
    private static let mappingProfilesKey = "projectionMappingProfiles.v1"
    private static let maxRetainedProjectionSessions = 8

    private var projectionSessions: [ScreenID: ProjectionWindowSession] = [:]
    private var screenObserver: Any?
    private var profilesSaveWorkItem: DispatchWorkItem?
    private var sessionSequence: UInt64 = 0
    private var deferredProjectionGeneration: UInt64 = 0
    private var wasProjectingBeforeDisconnect = false

    init() {
        self.autoProjection = UserDefaults.standard.object(forKey: Self.autoProjectionKey) != nil
            ? UserDefaults.standard.bool(forKey: Self.autoProjectionKey)
            : true
        self.mappingProfiles = Self.loadMappingProfiles()

        updateScreens()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleScreenChange()
        }
    }

    deinit {
        profilesSaveWorkItem?.cancel()
        persistMappingProfiles()

        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        for session in projectionSessions.values {
            session.hostingView.rootView = AnyView(Color.black)
            session.window.orderOut(nil)
        }
    }

    // MARK: - 屏幕发现

    func updateScreens() {
        let screens = NSScreen.screens
        externalScreens = screens.count > 1 ? Array(screens.dropFirst()) : []

        if selectedScreenIndex >= externalScreens.count {
            selectedScreenIndex = max(0, externalScreens.count - 1)
        }

        ensureProfilesExist(for: externalScreens)
        positionControlWindowOnPrimaryScreenIfNeeded()
    }

    func positionControlWindowOnPrimaryScreenIfNeeded() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            guard
                let primaryScreen = NSScreen.screens.first,
                let controlWindow = NSApp.windows.first(where: {
                    $0.level == .normal
                        && $0.styleMask.contains(.titled)
                        && $0.title == "民谣棠投屏助手"
                })
            else {
                return
            }

            if let currentScreen = controlWindow.screen,
               self.screenID(for: currentScreen) == self.screenID(for: primaryScreen) {
                return
            }

            let visibleFrame = primaryScreen.visibleFrame
            var frame = controlWindow.frame
            frame.size.width = min(frame.width, visibleFrame.width)
            frame.size.height = min(frame.height, visibleFrame.height)
            frame.origin.x = visibleFrame.midX - frame.width / 2
            frame.origin.y = visibleFrame.midY - frame.height / 2
            controlWindow.setFrame(frame, display: true)
        }
    }

    var hasExternalScreen: Bool {
        !externalScreens.isEmpty
    }

    var targetScreen: NSScreen? {
        guard selectedScreenIndex >= 0, selectedScreenIndex < externalScreens.count else {
            return externalScreens.first
        }
        return externalScreens[selectedScreenIndex]
    }

    func screenID(for screen: NSScreen) -> ScreenID {
        if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return number.uint32Value
        }

        let fallback = "\(screen.localizedName)|\(screen.frame.origin.x)|\(screen.frame.origin.y)"
        return ScreenID(truncatingIfNeeded: fallback.hashValue)
    }

    func screen(for identifier: ScreenID) -> NSScreen? {
        externalScreens.first { screenID(for: $0) == identifier }
    }

    func screenDescription(_ screen: NSScreen) -> String {
        let size = pixelSize(for: screen)
        return "\(screen.localizedName) (\(Int(size.width))×\(Int(size.height)))"
    }

    func pixelSize(for screen: NSScreen) -> CGSize {
        let identifier = screenID(for: screen)
        let width = CGDisplayPixelsWide(identifier)
        let height = CGDisplayPixelsHigh(identifier)
        if width > 0, height > 0 {
            return CGSize(width: width, height: height)
        }
        return CGSize(
            width: screen.frame.width * screen.backingScaleFactor,
            height: screen.frame.height * screen.backingScaleFactor
        )
    }

    // MARK: - 映射配置

    func profile(for screenID: ScreenID) -> ProjectionMappingProfile {
        guard let screen = screen(for: screenID) else {
            return .fullScreen()
        }
        return mappingProfiles[profileKey(for: screen)] ?? defaultProfile(for: screen)
    }

    func setProfile(_ profile: ProjectionMappingProfile, for screenID: ScreenID) {
        guard let screen = screen(for: screenID) else { return }
        var normalized = profile
        normalized.normalize()

        var profiles = mappingProfiles
        profiles[profileKey(for: screen)] = normalized
        mappingProfiles = profiles
        scheduleProfilesSave()
    }

    func applyFullScreenPreset(to screenID: ScreenID) {
        setProfile(.fullScreen(), for: screenID)
    }

    func applySevenPanelPreset(to screenID: ScreenID) {
        setProfile(.sevenPanelThreeGroups(), for: screenID)
    }

    func isCalibrationEnabled(for screenID: ScreenID) -> Bool {
        calibrationScreenIDs.contains(screenID)
    }

    func setCalibrationEnabled(_ enabled: Bool, for screenID: ScreenID) {
        var identifiers = calibrationScreenIDs
        if enabled {
            identifiers.insert(screenID)
        } else {
            identifiers.remove(screenID)
        }
        calibrationScreenIDs = identifiers
    }

    func disableAllCalibration() {
        calibrationScreenIDs = []
    }

    private func ensureProfilesExist(for screens: [NSScreen]) {
        var profiles = mappingProfiles
        var changed = false

        for screen in screens {
            let key = profileKey(for: screen)
            if profiles[key] == nil {
                profiles[key] = defaultProfile(for: screen)
                changed = true
            }
        }

        if changed {
            mappingProfiles = profiles
            scheduleProfilesSave()
        }
    }

    private func defaultProfile(for screen: NSScreen) -> ProjectionMappingProfile {
        let name = screen.localizedName.lowercased()
        let size = pixelSize(for: screen)
        let looksLikeCurrentLED = name.contains("a60")
            && Int(size.width) == 1920
            && Int(size.height) == 1080
        return looksLikeCurrentLED ? .sevenPanelThreeGroups() : .fullScreen()
    }

    private func profileKey(for screen: NSScreen) -> String {
        let identifier = screenID(for: screen)
        let size = pixelSize(for: screen)
        let vendor = CGDisplayVendorNumber(identifier)
        let model = CGDisplayModelNumber(identifier)
        let serial = CGDisplaySerialNumber(identifier)
        return "\(vendor)-\(model)-\(serial)|\(screen.localizedName)|\(Int(size.width))x\(Int(size.height))"
    }

    private static func loadMappingProfiles() -> [String: ProjectionMappingProfile] {
        guard
            let data = UserDefaults.standard.data(forKey: mappingProfilesKey),
            let profiles = try? JSONDecoder().decode(
                [String: ProjectionMappingProfile].self,
                from: data
            )
        else {
            return [:]
        }
        return profiles
    }

    private func scheduleProfilesSave() {
        profilesSaveWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.persistMappingProfiles()
        }
        profilesSaveWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: workItem)
    }

    private func persistMappingProfiles() {
        guard let data = try? JSONEncoder().encode(mappingProfiles) else { return }
        UserDefaults.standard.set(data, forKey: Self.mappingProfilesKey)
    }

    // MARK: - 多屏投影

    func startProjection(appState: AppState) {
        invalidateDeferredProjectionRequests()
        boardMode = false
        wasProjectingBeforeDisconnect = false
        presentProjectionOnAllScreens(appState: appState)
    }

    func showOpenMicBoard(appState: AppState) {
        boardMode = true
        if isProjecting {
            objectWillChange.send()
        } else {
            presentProjectionOnAllScreens(appState: appState)
        }
    }

    func exitBoardMode(appState: AppState) {
        guard boardMode else { return }
        boardMode = false
        if isProjecting {
            objectWillChange.send()
        }
    }

    func closeProjection() {
        // 全量隐藏所有保留窗口，避免热插拔后会话与活动 ID 短暂不同步时留下画面。
        for screenID in projectionSessions.keys {
            hideProjectionWindow(for: screenID)
        }
        activeProjectionScreenIDs = []
        isProjecting = false
        NSApp.presentationOptions = []
    }

    func stopProjectionManually() {
        invalidateDeferredProjectionRequests()
        wasProjectingBeforeDisconnect = false
        closeProjection()
        appState?.addLog("已手动停止全部投影")
    }

    func toggleProjection(appState: AppState) {
        if isProjecting {
            stopProjectionManually()
        } else {
            startProjection(appState: appState)
        }
    }

    func isProjecting(on screenID: ScreenID) -> Bool {
        activeProjectionScreenIDs.contains(screenID)
    }

    private func presentProjectionOnAllScreens(appState: AppState) {
        guard !externalScreens.isEmpty else { return }
        synchronizeProjectionWindows(appState: appState)
        NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
    }

    private func synchronizeProjectionWindows(appState: AppState) {
        let currentIDs = Set(externalScreens.map { screenID(for: $0) })
        let removedIDs = activeProjectionScreenIDs.subtracting(currentIDs)

        for identifier in removedIDs {
            hideProjectionWindow(for: identifier)
        }

        for screen in externalScreens {
            presentProjectionWindow(on: screen, appState: appState)
        }

        activeProjectionScreenIDs = currentIDs
        isProjecting = !currentIDs.isEmpty
    }

    private func presentProjectionWindow(on screen: NSScreen, appState: AppState) {
        let identifier = screenID(for: screen)
        let session = projectionSession(for: screen)
        session.lastUsedSequence = nextSessionSequence()

        if !activeProjectionScreenIDs.contains(identifier) {
            session.hostingView.rootView = AnyView(
                MappedProjectionOutputView(screenID: identifier)
                    .environmentObject(appState)
                    .environmentObject(self)
                    .ignoresSafeArea()
            )
        }

        session.window.setFrame(screen.frame, display: true)
        session.window.orderFrontRegardless()
    }

    private func projectionSession(for screen: NSScreen) -> ProjectionWindowSession {
        let identifier = screenID(for: screen)
        if let existing = projectionSessions[identifier] {
            return existing
        }

        let window = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.level = .screenSaver
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.isMovableByWindowBackground = false
        window.collectionBehavior = [.fullScreenNone, .canJoinAllSpaces, .stationary]
        window.hidesOnDeactivate = false
        window.canHide = false
        window.ignoresMouseEvents = true
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbar = nil
        window.isReleasedWhenClosed = false

        let hostingView = NSHostingView(rootView: AnyView(Color.black))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.black.cgColor
        window.contentView = hostingView

        let session = ProjectionWindowSession(
            window: window,
            hostingView: hostingView,
            lastUsedSequence: nextSessionSequence()
        )
        projectionSessions[identifier] = session
        trimRetainedSessionsIfNeeded()
        return session
    }

    private func hideProjectionWindow(for screenID: ScreenID) {
        guard let session = projectionSessions[screenID] else { return }
        session.window.orderOut(nil)
        session.hostingView.rootView = AnyView(Color.black)
    }

    private func trimRetainedSessionsIfNeeded() {
        guard projectionSessions.count > Self.maxRetainedProjectionSessions else { return }

        let removable = projectionSessions
            .filter { !activeProjectionScreenIDs.contains($0.key) }
            .min { $0.value.lastUsedSequence < $1.value.lastUsedSequence }

        guard let (identifier, session) = removable else { return }
        session.hostingView.rootView = AnyView(Color.black)
        session.window.orderOut(nil)
        session.window.contentView = nil
        session.window.close()
        projectionSessions.removeValue(forKey: identifier)
    }

    private func nextSessionSequence() -> UInt64 {
        sessionSequence &+= 1
        return sessionSequence
    }

    // MARK: - 热插拔

    private func handleScreenChange() {
        let previousIDs = Set(externalScreens.map { screenID(for: $0) })
        let wasProjecting = isProjecting

        updateScreens()

        let currentIDs = Set(externalScreens.map { screenID(for: $0) })
        let addedCount = currentIDs.subtracting(previousIDs).count
        let removedCount = previousIDs.subtracting(currentIDs).count

        if wasProjecting {
            if currentIDs.isEmpty {
                wasProjectingBeforeDisconnect = true
                closeProjection()
                appState?.addLog("所有投影屏已断开，重新接入后将自动恢复")
            } else if let appState = appState {
                synchronizeProjectionWindows(appState: appState)
                if addedCount > 0 {
                    appState.addLog("新增 \(addedCount) 块投影屏，已自动同步歌词画面")
                }
                if removedCount > 0 {
                    appState.addLog("移除 \(removedCount) 块投影屏，其余投影继续运行")
                }
            }
            return
        }

        let firstExternalScreenConnected = previousIDs.isEmpty && !currentIDs.isEmpty
        guard firstExternalScreenConnected else { return }

        let shouldAutoStart = wasProjectingBeforeDisconnect || autoProjection
        guard shouldAutoStart, let appState = appState else { return }

        let isReconnect = wasProjectingBeforeDisconnect
        wasProjectingBeforeDisconnect = false
        let requestGeneration = nextDeferredProjectionGeneration()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak appState] in
            guard
                let self = self,
                let appState = appState,
                self.deferredProjectionGeneration == requestGeneration,
                self.hasExternalScreen,
                !self.isProjecting
            else {
                return
            }
            self.startProjection(appState: appState)
            appState.addLog(
                isReconnect
                    ? "投影屏重新接入，已自动恢复全部投影"
                    : "检测到 \(self.externalScreens.count) 块外接屏，已自动开始投影"
            )
        }
    }

    private func activateAutoProjectionAfterLaunchIfNeeded() {
        guard autoProjection, hasExternalScreen, !isProjecting else { return }
        let requestGeneration = nextDeferredProjectionGeneration()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard
                let self = self,
                let appState = self.appState,
                self.deferredProjectionGeneration == requestGeneration,
                self.autoProjection,
                self.hasExternalScreen,
                !self.isProjecting
            else {
                return
            }
            self.startProjection(appState: appState)
            appState.addLog("启动时检测到 \(self.externalScreens.count) 块外接屏，已自动投影")
        }
    }

    private func nextDeferredProjectionGeneration() -> UInt64 {
        deferredProjectionGeneration &+= 1
        return deferredProjectionGeneration
    }

    private func invalidateDeferredProjectionRequests() {
        deferredProjectionGeneration &+= 1
    }
}
