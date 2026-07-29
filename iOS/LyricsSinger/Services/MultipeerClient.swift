// MultipeerClient.swift
// iOS端 - MultipeerConnectivity 客户端
// 自动发现Mac端，建立连接，发送歌词数据

import Foundation
import MultipeerConnectivity
import UIKit

class MultipeerClient: NSObject, ObservableObject {
    private let serviceType = "lyricscaster"  // 必须与Mac端一致

    /// 店铺配对码：连接时随邀请发给 Mac 校验；存本机，自动重连复用，无需重复输入。
    var pairCode: String { (UserDefaults.standard.string(forKey: "StorePairCode") ?? "").trimmingCharacters(in: .whitespaces) }
    /// 设置配对码（首次输入一次即可），并立即重连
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
    @Published var discoveredPeers: [MCPeerID] = []

    /// Mac→iOS 消息回调
    var onMessageReceived: ((PeerMessage) -> Void)?
    /// 连接恢复回调（重连成功后触发，用于重发状态）
    var onReconnected: (() -> Void)?

    /// 标记：之前是否有过连接（用于区分首次连接和重连）
    private var hadPreviousConnection = false
    /// 防止并发重连
    private var isReconnecting = false
    /// 重连版本号（用于取消过期的延迟重连）
    private var reconnectVersion = 0
    /// 连续重连失败次数（用于退避）
    private var reconnectAttempts = 0
    /// 最大重连延迟（秒）
    private let maxReconnectDelay: Double = 5.0
    /// 记录已发送邀请但尚未connected的peer（防止重复邀请）
    private var invitingPeerNames: Set<String> = []
    /// connecting 超时计时器
    private var connectingTimer: DispatchWorkItem?
    /// connecting 超时秒数
    private let connectingTimeout: Double = 12.0

    /// 心跳计时器：连接期间每5秒发一个空ping，防止连接闲置被系统掐断
    private var heartbeatTimer: Timer?

    override init() {
        self.myPeerID = MCPeerID(displayName: UIDevice.current.name)
        super.init()
        setupSession()
        startHeartbeat()
    }

    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            guard let self = self, !self.session.connectedPeers.isEmpty else { return }
            if let data = try? JSONEncoder().encode(PeerMessage(type: .ping, payload: Data())) {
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
        print("[MultipeerClient] 开始搜索Mac")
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
        connectingTimer?.cancel()
        connectingTimer = nil
    }

    /// 完全重建连接（用于连接异常时恢复）
    func reconnect() {
        // 防止并发重连
        guard !isReconnecting else {
            print("[MultipeerClient] 已在重连中，跳过")
            return
        }
        isReconnecting = true
        reconnectAttempts += 1
        reconnectVersion += 1
        let version = reconnectVersion

        print("[MultipeerClient] 重建连接（第 \(reconnectAttempts) 次）...")

        // 清理所有状态
        connectingTimer?.cancel()
        connectingTimer = nil
        invitingPeerNames.removeAll()
        stopSearching()
        session.disconnect()
        discoveredPeers.removeAll()

        // 重建 session 和 browser（解决 session 状态异常的问题）
        session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .none)
        session.delegate = self
        browser = MCNearbyServiceBrowser(peer: myPeerID, serviceType: serviceType)
        browser.delegate = self

        isConnected = false
        connectedMacName = ""

        // 退避延迟：首次0.5秒，之后每次+0.5秒，上限5秒
        let delay = min(0.5 + Double(reconnectAttempts - 1) * 0.5, maxReconnectDelay)
        statusMessage = reconnectAttempts <= 1 ? "快速重连中..." : "重连中(\(reconnectAttempts))..."

        // 延迟后再搜索，给Mac端足够时间重建session
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else { return }
            // 版本校验：如果期间已经连上或触发了新的重连，就不执行
            guard self.reconnectVersion == version else {
                print("[MultipeerClient] 重连已被取消（version mismatch）")
                self.isReconnecting = false
                return
            }
            self.isReconnecting = false
            if !self.isConnected {
                self.statusMessage = "重新搜索Mac..."
                self.startSearching()
            }
        }
    }

    /// 启动connecting超时检测
    private func startConnectingTimeout() {
        connectingTimer?.cancel()
        let version = reconnectVersion
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard self.reconnectVersion == version else { return }
            if !self.isConnected {
                print("[MultipeerClient] connecting超时(\(self.connectingTimeout)s)，触发重连")
                self.statusMessage = "连接超时，重连中..."
                self.isReconnecting = false  // 允许reconnect()执行
                self.reconnect()
            }
        }
        connectingTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + connectingTimeout, execute: work)
    }

    // MARK: - 发送数据到Mac
    func sendToMac(_ message: PeerMessage) {
        guard !session.connectedPeers.isEmpty else {
            print("[MultipeerClient] 未连接Mac，无法发送")
            return
        }
        guard let data = try? JSONEncoder().encode(message) else {
            print("[MultipeerClient] 消息编码失败")
            return
        }
        do {
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
            print("[MultipeerClient] 发送成功: \(message.type.rawValue), \(data.count) bytes")
        } catch {
            print("[MultipeerClient] 发送失败: \(error)")
        }
    }

    /// 发送歌曲和歌词到Mac
    func sendSongLoaded(song: SongInfo, lyrics: [LyricLine]) {
        sendToMac(.songLoaded(song: song, lyrics: lyrics))
    }

    /// 发送播放进度到Mac（含行内逐字进度）
    func sendPlaybackSync(currentTime: Double, isPlaying: Bool, lineProgress: Double = 0) {
        sendToMac(.playbackSync(currentTime: currentTime, isPlaying: isPlaying, lineProgress: lineProgress))
    }

    /// 发送当前行变化到Mac
    func sendLineChanged(lineIndex: Int, currentTime: Double) {
        sendToMac(.lineChanged(lineIndex: lineIndex, currentTime: currentTime))
    }

    /// 发送播放控制到Mac
    func sendPlaybackControl(action: PlaybackAction) {
        sendToMac(.playbackControl(action: action))
    }
}

// MARK: - MCSessionDelegate
extension MultipeerClient: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            switch state {
            case .connected:
                let isReconnect = self.hadPreviousConnection
                self.isConnected = true
                self.connectedMacName = peerID.displayName
                self.statusMessage = "已连接: \(peerID.displayName)"
                self.hadPreviousConnection = true
                // 连接成功 → 重置所有重连状态
                self.reconnectAttempts = 0
                self.reconnectVersion += 1
                self.isReconnecting = false
                self.invitingPeerNames.removeAll()
                self.connectingTimer?.cancel()
                self.connectingTimer = nil
                self.stopSearching()
                print("[MultipeerClient] \(isReconnect ? "重新" : "")连接到 \(peerID.displayName)")
                // 重连后触发状态重发（延迟0.3秒等连接稳定）
                if isReconnect {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                        self?.onReconnected?()
                    }
                }
            case .notConnected:
                self.isConnected = false
                self.connectedMacName = ""
                self.invitingPeerNames.remove(peerID.displayName)
                self.statusMessage = "连接断开，快速重连..."
                print("[MultipeerClient] \(peerID.displayName) 断开连接")
                // 取消connecting超时
                self.connectingTimer?.cancel()
                self.connectingTimer = nil
                // 延迟0.5秒后自动重建（Mac端0.3s已开始重建+0.2s恢复广播≈0.5s）
                self.reconnectVersion += 1
                let version = self.reconnectVersion
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self = self else { return }
                    guard self.reconnectVersion == version else { return }
                    if !self.isConnected {
                        self.reconnect()
                    }
                }
            case .connecting:
                self.statusMessage = "正在连接..."
                print("[MultipeerClient] 正在连接 \(peerID.displayName)")
                // 启动connecting超时检测
                self.startConnectingTimeout()
            @unknown default:
                break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        print("[MultipeerClient] 收到Mac消息: \(data.count) bytes")
        // 解码 PeerMessage 并回调
        if let message = try? JSONDecoder().decode(PeerMessage.self, from: data) {
            print("[MultipeerClient] 解码Mac消息: \(message.type.rawValue)")
            DispatchQueue.main.async { [weak self] in
                self?.onMessageReceived?(message)
            }
        }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

// MARK: - MCNearbyServiceBrowserDelegate
extension MultipeerClient: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String : String]?) {
        print("[MultipeerClient] 发现Mac: \(peerID.displayName)")
        DispatchQueue.main.async {
            if !self.discoveredPeers.contains(peerID) {
                self.discoveredPeers.append(peerID)
            }
        }
        // 自动连接（如果 discoveryInfo 匹配）
        if info?["app"] == "LyricsCaster" {
            // 防止重复邀请：如果已在邀请中或已连接，跳过
            if invitingPeerNames.contains(peerID.displayName) {
                print("[MultipeerClient] \(peerID.displayName) 已在邀请中，跳过重复邀请")
                return
            }
            if session.connectedPeers.contains(where: { $0.displayName == peerID.displayName }) {
                print("[MultipeerClient] \(peerID.displayName) 已连接，跳过邀请")
                return
            }
            invitingPeerNames.insert(peerID.displayName)
            browser.invitePeer(peerID, to: session, withContext: pairCode.data(using: .utf8), timeout: 15)
            DispatchQueue.main.async {
                self.statusMessage = "正在连接 \(peerID.displayName)..."
            }
            print("[MultipeerClient] 发送邀请给 \(peerID.displayName)")
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async {
            self.discoveredPeers.removeAll { $0 == peerID }
            self.invitingPeerNames.remove(peerID.displayName)
        }
        print("[MultipeerClient] Mac消失: \(peerID.displayName)")
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async {
            self.statusMessage = "搜索失败: \(error.localizedDescription)"
        }
        print("[MultipeerClient] 搜索失败: \(error)")
    }
}
