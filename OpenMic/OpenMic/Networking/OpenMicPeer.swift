// OpenMicPeer.swift
// 民谣开放麦 - 与 Mac (LyricsCaster) 的 MultipeerConnectivity 客户端
//
// 仅负责把排麦看板数据发送给 Mac，由 Mac 投影到投影仪。
// 复用与歌手端相同的服务类型 "lyricscaster"，但设备名加「排麦」后缀以区分，
// 不影响歌手端 LyricsSinger 的连接与歌词投影。

import Foundation
import MultipeerConnectivity
import UIKit

// MARK: - 跨 App JSON 协议（字段名必须与 Mac 端 LyricsModels 中同名结构完全一致）

enum OMPeerMessageType: String, Codable {
    case openMicQueue
    // 歌词投屏（复用歌手端 LyricsSinger ↔ Mac 协议，Mac 收到后自动切到歌词投影）
    case songLoaded
    case playbackSync
    case lineChanged
    case playbackControl
    case ping              // 心跳保活
}

struct OMPeerMessage: Codable {
    let type: OMPeerMessageType
    let payload: Data
}

struct OpenMicBoardItem: Codable, Identifiable, Equatable {
    let id: String
    let order: Int
    let table: String
    let song: String
    let isSung: Bool
}

struct OpenMicQueuePayload: Codable, Equatable {
    let show: Bool
    let title: String
    let items: [OpenMicBoardItem]
    let sungCount: Int
    let totalCount: Int
    let onStageId: String?
    let nextId: String?
    var spinHighlightId: String?  // 老虎机抽歌：当前橙色高亮卡片ID（非空=抽卡进行中）
    var drawCount: Int?           // 已抽歌次数
    var maxDraws: Int?            // 最大抽歌次数（0/缺省=不限）
    var spinCountdown: Int?       // 抽歌倒计时剩余秒数（非空=正在倒计时，投影端显示呼吸圆圈）
    var spinColor: String?        // 抽奖圆圈颜色（purple/orange/blue/green/red/gold）
    var spinOpacity: Double?      // 抽奖圆圈透明度系数（0.2~1.0，缺省=1.0）
    var subtitle: String?         // 看板副标题（显示在标题旁，缺省用 Mac 端默认文案）
}

extension OMPeerMessage {
    static func openMicQueue(_ payload: OpenMicQueuePayload) -> OMPeerMessage {
        let data = (try? JSONEncoder().encode(payload)) ?? Data()
        return OMPeerMessage(type: .openMicQueue, payload: data)
    }
}

// MARK: - 歌词投屏协议载荷（字段名与 Mac 端 LyricsModels 完全一致）

struct SongInfo: Codable {
    let title: String
    let artist: String
    let album: String?
    let duration: Double?
    var language: Int?
}

struct SongLoadedPayload: Codable {
    let song: SongInfo
    let lyrics: [LyricLine]
}

struct PlaybackSyncPayload: Codable {
    let currentTime: Double
    let isPlaying: Bool
    var lineProgress: Double = 0
}

struct LineChangedPayload: Codable {
    let lineIndex: Int
    let currentTime: Double
}

enum PlaybackAction: String, Codable {
    case play, pause, stop
}

struct PlaybackControlPayload: Codable {
    let action: PlaybackAction
}

extension OMPeerMessage {
    static func songLoaded(song: SongInfo, lyrics: [LyricLine]) -> OMPeerMessage {
        let data = (try? JSONEncoder().encode(SongLoadedPayload(song: song, lyrics: lyrics))) ?? Data()
        return OMPeerMessage(type: .songLoaded, payload: data)
    }

    static func playbackSync(currentTime: Double, isPlaying: Bool, lineProgress: Double = 0) -> OMPeerMessage {
        let data = (try? JSONEncoder().encode(PlaybackSyncPayload(currentTime: currentTime, isPlaying: isPlaying, lineProgress: lineProgress))) ?? Data()
        return OMPeerMessage(type: .playbackSync, payload: data)
    }

    static func lineChanged(lineIndex: Int, currentTime: Double) -> OMPeerMessage {
        let data = (try? JSONEncoder().encode(LineChangedPayload(lineIndex: lineIndex, currentTime: currentTime))) ?? Data()
        return OMPeerMessage(type: .lineChanged, payload: data)
    }

    static func playbackControl(action: PlaybackAction) -> OMPeerMessage {
        let data = (try? JSONEncoder().encode(PlaybackControlPayload(action: action))) ?? Data()
        return OMPeerMessage(type: .playbackControl, payload: data)
    }
}

// MARK: - Multipeer 客户端

final class OpenMicMultipeer: NSObject, ObservableObject {
    private let serviceType = "lyricscaster"   // 必须与 Mac 端一致

    /// 店铺配对码：连接时随邀请发给 Mac 校验；存本机，自动重连复用，无需重复输入。
    var pairCode: String { (UserDefaults.standard.string(forKey: "StorePairCode") ?? "").trimmingCharacters(in: .whitespaces) }
    func setPairCode(_ code: String) {
        UserDefaults.standard.set(code.trimmingCharacters(in: .whitespaces), forKey: "StorePairCode")
        reconnect()
    }

    private let myPeerID: MCPeerID
    private var session: MCSession!
    private var browser: MCNearbyServiceBrowser!

    @Published var isSearching = false
    @Published var isConnected = false
    @Published var connectedMacName = ""
    @Published var statusMessage = "未连接"

    /// 连接成功回调（用于连上后立即补发当前看板）
    var onConnected: (() -> Void)?

    private var invitingPeerNames: Set<String> = []
    private var reconnectVersion = 0
    private var isReconnecting = false
    private var reconnectAttempts = 0
    private let maxReconnectDelay: Double = 5.0

    /// 心跳计时器：连接期间每5秒发一个空ping，防止连接闲置被系统掐断
    private var heartbeatTimer: Timer?

    override init() {
        let baseName = UIDevice.current.name
        self.myPeerID = MCPeerID(displayName: "\(baseName) 排麦")
        super.init()
        setupSession()
        startHeartbeat()
    }

    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            guard let self = self, !self.session.connectedPeers.isEmpty else { return }
            if let data = try? JSONEncoder().encode(OMPeerMessage(type: .ping, payload: Data())) {
                try? self.session.send(data, toPeers: self.session.connectedPeers, with: .reliable)
            }
        }
        if let t = heartbeatTimer {
            RunLoop.main.add(t, forMode: .common)
        }
    }

    deinit {
        heartbeatTimer?.invalidate()
    }

    private func setupSession() {
        session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .none)
        session.delegate = self
        browser = MCNearbyServiceBrowser(peer: myPeerID, serviceType: serviceType)
        browser.delegate = self
    }

    // MARK: - 控制

    func startSearching() {
        browser.startBrowsingForPeers()
        isSearching = true
        statusMessage = "搜索Mac中..."
    }

    func stopSearching() {
        browser.stopBrowsingForPeers()
        isSearching = false
    }

    func disconnect() {
        session.disconnect()
        isConnected = false
        connectedMacName = ""
        statusMessage = "已断开"
        invitingPeerNames.removeAll()
        stopSearching()
    }

    private func reconnect() {
        guard !isReconnecting else { return }
        isReconnecting = true
        reconnectAttempts += 1
        reconnectVersion += 1
        let version = reconnectVersion

        invitingPeerNames.removeAll()
        stopSearching()
        session.disconnect()
        session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .none)
        session.delegate = self
        browser = MCNearbyServiceBrowser(peer: myPeerID, serviceType: serviceType)
        browser.delegate = self
        isConnected = false
        connectedMacName = ""

        let delay = min(0.5 + Double(reconnectAttempts - 1) * 0.5, maxReconnectDelay)
        statusMessage = reconnectAttempts <= 1 ? "重连中..." : "重连中(\(reconnectAttempts))..."
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else { return }
            guard self.reconnectVersion == version else { self.isReconnecting = false; return }
            self.isReconnecting = false
            if !self.isConnected { self.startSearching() }
        }
    }

    // MARK: - 发送

    func send(_ message: OMPeerMessage) {
        guard !session.connectedPeers.isEmpty else { return }
        guard let data = try? JSONEncoder().encode(message) else { return }
        do {
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
        } catch {
            print("[OpenMicMultipeer] 发送失败: \(error)")
        }
    }
}

// MARK: - MCSessionDelegate

extension OpenMicMultipeer: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            switch state {
            case .connected:
                self.isConnected = true
                self.connectedMacName = peerID.displayName
                self.statusMessage = "已连接: \(peerID.displayName)"
                self.reconnectAttempts = 0
                self.reconnectVersion += 1
                self.isReconnecting = false
                self.invitingPeerNames.removeAll()
                self.stopSearching()
                self.onConnected?()
            case .notConnected:
                self.isConnected = false
                self.connectedMacName = ""
                self.invitingPeerNames.remove(peerID.displayName)
                self.statusMessage = "连接断开，重连中..."
                self.reconnectVersion += 1
                let version = self.reconnectVersion
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self = self else { return }
                    guard self.reconnectVersion == version else { return }
                    if !self.isConnected { self.reconnect() }
                }
            case .connecting:
                self.statusMessage = "正在连接..."
            @unknown default:
                break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

// MARK: - MCNearbyServiceBrowserDelegate

extension OpenMicMultipeer: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String : String]?) {
        // 只连接 LyricsCaster 投影端
        guard info?["app"] == "LyricsCaster" else { return }
        if invitingPeerNames.contains(peerID.displayName) { return }
        if session.connectedPeers.contains(where: { $0.displayName == peerID.displayName }) { return }
        invitingPeerNames.insert(peerID.displayName)
        browser.invitePeer(peerID, to: session, withContext: pairCode.data(using: .utf8), timeout: 15)
        DispatchQueue.main.async {
            self.statusMessage = "正在连接 \(peerID.displayName)..."
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async {
            self.invitingPeerNames.remove(peerID.displayName)
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async {
            self.statusMessage = "搜索失败: \(error.localizedDescription)"
        }
    }
}
