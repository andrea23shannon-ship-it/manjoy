// MultipeerServer.swift
// Mac端 - MultipeerConnectivity 服务端
// 自动广播，等待手机连接，接收歌词数据
// MultipeerConnectivity 走WiFi直连+蓝牙，完全绕过HTTP代理

import Foundation
import MultipeerConnectivity
import Combine

class MultipeerServer: NSObject, ObservableObject {
    // 服务标识（Mac和iOS必须相同）
    private let serviceType = "lyricscaster"

    /// 店铺配对码：手机连接必须在邀请 context 里携带匹配的码，否则拒绝。
    /// 首次自动生成 4 位码并持久化（可在 设置 里查看/修改）。客人没配过码连不上。
    static let pairCodeKey = "StorePairCode"
    var storePairCode: String {
        if let c = UserDefaults.standard.string(forKey: Self.pairCodeKey)?.trimmingCharacters(in: .whitespaces), !c.isEmpty {
            return c
        }
        let code = String(format: "%04d", Int.random(in: 1000...9999))
        UserDefaults.standard.set(code, forKey: Self.pairCodeKey)
        return code
    }

    private let myPeerID: MCPeerID
    private var session: MCSession!
    private var advertiser: MCNearbyServiceAdvertiser!

    @Published var isAdvertising = false
    @Published var connectedPeers: [MCPeerID] = []
    @Published var statusMessage = "未启动"

    var onMessageReceived: ((PeerMessage) -> Void)?
    var onConnectionChanged: ((Bool, String) -> Void)?

    /// 防止并发重建session
    private var isRebuildingSession = false
    /// 用于取消延迟重建的标识
    private var rebuildVersion = 0
    /// connecting 超时计时器（防止卡在connecting状态）
    private var connectingTimer: DispatchWorkItem?
    /// connecting 超时秒数
    private let connectingTimeout: Double = 10.0
    /// 记录当前正在connecting的peer（防止重复接受邀请）
    private var connectingPeerIDs: Set<String> = []
    /// 用户手动停止了广播（看门狗不自动恢复）
    private var userStopped = false
    /// 看门狗计时器（保证无连接时广播一直开着）
    private var watchdogTimer: Timer?
    /// 无连接的累计周期数（用于定期刷新Bonjour广播记录）
    private var idleTicks = 0

    override init() {
        self.myPeerID = MCPeerID(displayName: Host.current().localizedName ?? "Mac-LyricsCaster")
        super.init()
        setupSession()
        startWatchdog()
    }

    /// 看门狗：每8秒检查一次。无连接时确保广播开着；
    /// 长时间（约32秒）无人连接则重建advertiser刷新Bonjour记录（防止广播假死）。
    private func startWatchdog() {
        watchdogTimer?.invalidate()
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            guard !self.userStopped, !self.isRebuildingSession else { return }

            if !self.session.connectedPeers.isEmpty {
                self.idleTicks = 0
                return
            }

            // 无连接：广播必须开着
            if !self.isAdvertising {
                print("[MultipeerServer] 看门狗：广播未开启，自动恢复")
                self.startAdvertising()
                self.idleTicks = 0
                return
            }

            // 广播开着但一直没人连 → 定期重建advertiser，刷新Bonjour记录
            self.idleTicks += 1
            if self.idleTicks >= 4 {
                self.idleTicks = 0
                print("[MultipeerServer] 看门狗：长时间无连接，刷新广播")
                self.advertiser.stopAdvertisingPeer()
                self.advertiser = MCNearbyServiceAdvertiser(
                    peer: self.myPeerID,
                    discoveryInfo: ["app": "LyricsCaster", "role": "projector"],
                    serviceType: self.serviceType
                )
                self.advertiser.delegate = self
                self.advertiser.startAdvertisingPeer()
            }
        }
        if let t = watchdogTimer {
            RunLoop.main.add(t, forMode: .common)
        }
    }

    private func setupSession() {
        session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .none)
        session.delegate = self

        advertiser = MCNearbyServiceAdvertiser(
            peer: myPeerID,
            discoveryInfo: ["app": "LyricsCaster", "role": "projector"],
            serviceType: serviceType
        )
        advertiser.delegate = self
    }

    /// 完全重建 session 和 advertiser（清除旧连接残留状态）
    private func rebuildSession() {
        guard !isRebuildingSession else {
            print("[MultipeerServer] 已在重建中，跳过")
            return
        }
        isRebuildingSession = true
        let wasAdvertising = isAdvertising
        print("[MultipeerServer] 重建 session（清除旧连接残留channel）")

        // 取消connecting超时计时器
        connectingTimer?.cancel()
        connectingTimer = nil
        connectingPeerIDs.removeAll()

        // 停止旧广播
        advertiser.stopAdvertisingPeer()
        isAdvertising = false

        // 断开旧 session（释放所有旧 channel）
        session.disconnect()

        // 创建全新的 session 和 advertiser
        session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .none)
        session.delegate = self

        advertiser = MCNearbyServiceAdvertiser(
            peer: myPeerID,
            discoveryInfo: ["app": "LyricsCaster", "role": "projector"],
            serviceType: serviceType
        )
        advertiser.delegate = self

        isRebuildingSession = false

        // 如果之前在广播，立即恢复（session已经是全新的）
        if wasAdvertising {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self = self else { return }
                if !self.isAdvertising {
                    self.startAdvertising()
                    print("[MultipeerServer] 重建完成，已恢复广播")
                }
            }
        }
    }

    // MARK: - 控制
    func startAdvertising() {
        userStopped = false
        idleTicks = 0
        advertiser.startAdvertisingPeer()
        isAdvertising = true
        statusMessage = "等待手机连接..."
        print("[MultipeerServer] 开始广播，等待手机连接")
    }

    func stopAdvertising() {
        userStopped = true
        advertiser.stopAdvertisingPeer()
        isAdvertising = false
        statusMessage = "已停止"
        print("[MultipeerServer] 停止广播")
    }

    /// 启动connecting超时检测 — 如果超时仍未connected，强制重建session
    private func startConnectingTimeout() {
        connectingTimer?.cancel()
        let version = rebuildVersion
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard self.rebuildVersion == version else { return }
            // 超时：检查是否仍然没有connected的peer
            if self.session.connectedPeers.isEmpty {
                print("[MultipeerServer] connecting超时(\(self.connectingTimeout)s)，强制重建session")
                self.statusMessage = "连接超时，重建中..."
                self.rebuildSession()
            }
        }
        connectingTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + connectingTimeout, execute: work)
    }

    // MARK: - 向手机发送消息（如样式同步）
    func sendToAllPeers(_ data: Data) {
        guard !session.connectedPeers.isEmpty else { return }
        do {
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
        } catch {
            print("[MultipeerServer] 发送失败: \(error)")
        }
    }

    /// 向所有连接的手机发送 PeerMessage
    func sendToAll(_ message: PeerMessage) {
        guard let data = try? JSONEncoder().encode(message) else { return }
        sendToAllPeers(data)
    }
}

// MARK: - MCSessionDelegate
extension MultipeerServer: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.connectedPeers = session.connectedPeers
            switch state {
            case .connected:
                // 连接成功 → 取消connecting超时 + 取消任何待执行的重建
                self.connectingTimer?.cancel()
                self.connectingTimer = nil
                self.connectingPeerIDs.removeAll()
                self.rebuildVersion += 1
                self.statusMessage = "已连接: \(peerID.displayName)"
                self.onConnectionChanged?(true, peerID.displayName)
                print("[MultipeerServer] \(peerID.displayName) 已连接")

            case .notConnected:
                self.connectingPeerIDs.remove(peerID.displayName)
                self.onConnectionChanged?(false, peerID.displayName)
                print("[MultipeerServer] \(peerID.displayName) 已断开")

                if session.connectedPeers.isEmpty {
                    self.statusMessage = "连接断开，准备重建..."
                    // 取消connecting超时（即将重建）
                    self.connectingTimer?.cancel()
                    self.connectingTimer = nil
                    // 全部断开 → 快速重建 session（清除残留channel）
                    self.rebuildVersion += 1
                    let version = self.rebuildVersion
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                        guard let self = self, self.rebuildVersion == version else { return }
                        // 确认仍然没有连接，才执行重建
                        if self.session.connectedPeers.isEmpty {
                            self.rebuildSession()
                        }
                    }
                } else {
                    self.statusMessage = "已连接 \(session.connectedPeers.count) 台设备"
                }

            case .connecting:
                self.connectingPeerIDs.insert(peerID.displayName)
                self.statusMessage = "正在连接 \(peerID.displayName)..."
                print("[MultipeerServer] 正在连接 \(peerID.displayName)")
                // 启动connecting超时检测
                self.startConnectingTimeout()

            @unknown default:
                break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        // 收到手机发来的歌词数据
        if let message = try? JSONDecoder().decode(PeerMessage.self, from: data) {
            print("[MultipeerServer] 收到消息: \(message.type.rawValue) from \(peerID.displayName)")
            DispatchQueue.main.async { [weak self] in
                self?.onMessageReceived?(message)
            }
        } else {
            print("[MultipeerServer] 无法解析消息, 大小: \(data.count) bytes")
        }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

// MARK: - MCNearbyServiceAdvertiserDelegate
extension MultipeerServer: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        // 如果当前正在重建中，拒绝邀请（iOS会重试）
        guard !isRebuildingSession else {
            print("[MultipeerServer] 正在重建session，拒绝邀请: \(peerID.displayName)")
            invitationHandler(false, nil)
            return
        }

        // 配对码校验：手机邀请必须携带匹配的店铺配对码（context），否则拒绝（挡住客人乱连）
        let expectedCode = storePairCode
        let providedCode = (context.flatMap { String(data: $0, encoding: .utf8) } ?? "").trimmingCharacters(in: .whitespaces)
        if !expectedCode.isEmpty && providedCode != expectedCode {
            print("[MultipeerServer] 配对码不匹配，拒绝: \(peerID.displayName)")
            invitationHandler(false, nil)
            return
        }

        // 如果该peer已经connected，拒绝重复邀请
        if session.connectedPeers.contains(where: { $0.displayName == peerID.displayName }) {
            print("[MultipeerServer] \(peerID.displayName) 已连接，拒绝重复邀请")
            invitationHandler(false, nil)
            return
        }

        // 如果该peer正在connecting中，先断开旧连接再接受新邀请
        // 这解决了「旧的connecting残留导致Unable to connect」的问题
        if connectingPeerIDs.contains(peerID.displayName) {
            print("[MultipeerServer] \(peerID.displayName) 正在connecting，重建session后接受")
            // 停止广播 → 断开旧session → 重建 → 接受新邀请
            connectingTimer?.cancel()
            connectingTimer = nil
            connectingPeerIDs.removeAll()

            let wasAdvertising = isAdvertising
            advertiser.stopAdvertisingPeer()
            isAdvertising = false
            session.disconnect()

            session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .none)
            session.delegate = self

            // 用新session接受邀请
            print("[MultipeerServer] 快速重建完成，接受 \(peerID.displayName) 的邀请")
            invitationHandler(true, session)

            // 恢复广播
            if wasAdvertising {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    guard let self = self, !self.isAdvertising else { return }
                    self.advertiser = MCNearbyServiceAdvertiser(
                        peer: self.myPeerID,
                        discoveryInfo: ["app": "LyricsCaster", "role": "projector"],
                        serviceType: self.serviceType
                    )
                    self.advertiser.delegate = self
                    self.startAdvertising()
                }
            }
            return
        }

        // 正常情况：接受连接请求
        print("[MultipeerServer] 收到连接请求: \(peerID.displayName), 自动接受")
        invitationHandler(true, session)
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.statusMessage = "广播失败: \(error.localizedDescription)"
        }
        print("[MultipeerServer] 广播失败: \(error)")
    }
}
