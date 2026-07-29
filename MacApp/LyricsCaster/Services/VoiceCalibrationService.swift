// VoiceCalibrationService.swift
// Mac端 - AI语音校准服务
// 采集调音台人声音频 → DashScope Paraformer 实时识别 → 返回识别文本
// WING RACK USB音频输入 → AVAudioEngine → WebSocket → paraformer-realtime-v2

import Foundation
import AVFoundation
import CoreAudio
import Combine

class VoiceCalibrationService: ObservableObject {

    // MARK: - 发布的状态

    @Published var isEnabled: Bool = false          // AI模式总开关
    @Published var isListening: Bool = false         // 正在监听
    @Published var isConnected: Bool = false         // WebSocket已连接
    @Published var recognizedText: String = ""       // 最新识别文本
    @Published var statusMessage: String = "未启动"

    /// 可用的音频输入设备列表
    @Published var availableInputDevices: [AudioDeviceInfo] = []
    /// 当前选中的输入设备ID
    @Published var selectedInputDeviceID: AudioDeviceID? = nil

    /// 调试信息列表
    @Published var debugMessages: [String] = []

    // MARK: - 配置

    var apiKey: String = "" {
        didSet { UserDefaults.standard.set(apiKey, forKey: "voiceCalibration_apiKey") }
    }

    /// DashScope WebSocket 地址
    private let wsURL = "wss://dashscope.aliyuncs.com/api-ws/v1/inference/"

    /// 语音识别模型
    private let model = "paraformer-realtime-v2"

    /// 音频采样率
    private let sampleRate: Double = 16000

    /// 音频格式
    private let audioFormat = "pcm"

    // MARK: - 回调

    /// 识别到文本回调 (text, isSentenceEnd)
    var onTextRecognized: ((String, Bool) -> Void)?

    // MARK: - 内部状态

    private var audioEngine: AVAudioEngine?
    private let taskStateLock = NSLock()
    private var webSocketTaskStorage: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var taskId: String = ""
    private var isTaskStartedStorage: Bool = false

    private var webSocketTask: URLSessionWebSocketTask? {
        get {
            taskStateLock.lock()
            defer { taskStateLock.unlock() }
            return webSocketTaskStorage
        }
        set {
            taskStateLock.lock()
            webSocketTaskStorage = newValue
            taskStateLock.unlock()
        }
    }

    private var isTaskStarted: Bool {
        get {
            taskStateLock.lock()
            defer { taskStateLock.unlock() }
            return isTaskStartedStorage
        }
        set {
            taskStateLock.lock()
            isTaskStartedStorage = newValue
            taskStateLock.unlock()
        }
    }

    /// 音频缓冲区（累积一定量再发送，减少WebSocket帧数）
    private let audioSendQueue = DispatchQueue(
        label: "cn.taihaowang.lyricscaster.voice-calibration.audio-send",
        qos: .userInitiated
    )
    private var audioBuffer = Data()
    private var pendingAudioChunks: [Data] = []
    private var isAudioSendInFlight = false
    private var audioStreamGeneration: UInt = 0
    private let audioBufferSize = 3200  // 100ms @ 16kHz 16bit mono = 3200 bytes
    private let maxPendingAudioChunks = 20  // 最多保留约 2 秒，避免弱网时无限增长

    /// 重连逻辑
    private var reconnectAttempts = 0
    private let maxReconnectAttempts = 5
    private var reconnectTimer: Timer?

    // MARK: - 初始化

    init() {
        loadSettings()
        refreshInputDevices()
    }

    deinit {
        stop()
    }

    // MARK: - 设置持久化

    private func loadSettings() {
        apiKey = UserDefaults.standard.string(forKey: "voiceCalibration_apiKey") ?? ""
        if let savedDeviceID = UserDefaults.standard.object(forKey: "voiceCalibration_deviceID") as? UInt32 {
            selectedInputDeviceID = AudioDeviceID(savedDeviceID)
        }
    }

    private func saveDeviceSelection() {
        if let id = selectedInputDeviceID {
            UserDefaults.standard.set(id, forKey: "voiceCalibration_deviceID")
        }
    }

    // MARK: - 音频设备枚举

    struct AudioDeviceInfo: Identifiable, Hashable {
        let id: AudioDeviceID
        let name: String
        let uid: String
    }

    private func audioDeviceStringProperty(
        deviceID: AudioDeviceID,
        selector: AudioObjectPropertySelector
    ) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var valueSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(
            deviceID, &address, 0, nil, &valueSize, &value
        ) == noErr else { return "" }
        return value?.takeUnretainedValue() as String? ?? ""
    }

    func refreshInputDevices() {
        var propSize: UInt32 = 0
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &propSize)
        let deviceCount = Int(propSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: deviceCount)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &propSize, &deviceIDs)

        var devices: [AudioDeviceInfo] = []
        for deviceID in deviceIDs {
            // 检查是否有输入通道
            var inputAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreamConfiguration,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var bufferListSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(
                deviceID, &inputAddress, 0, nil, &bufferListSize
            ) == noErr, bufferListSize >= MemoryLayout<AudioBufferList>.size else { continue }

            // AudioBufferList 是可变长结构，必须按 CoreAudio 返回的完整字节数分配。
            let rawBufferList = UnsafeMutableRawPointer.allocate(
                byteCount: Int(bufferListSize),
                alignment: MemoryLayout<AudioBufferList>.alignment
            )
            defer { rawBufferList.deallocate() }
            let bufferListPtr = rawBufferList.bindMemory(to: AudioBufferList.self, capacity: 1)
            guard AudioObjectGetPropertyData(
                deviceID, &inputAddress, 0, nil, &bufferListSize, bufferListPtr
            ) == noErr else { continue }

            let buffers = UnsafeMutableAudioBufferListPointer(bufferListPtr)
            let hasInput = buffers.contains { $0.mNumberChannels > 0 }

            if hasInput {
                let name = audioDeviceStringProperty(
                    deviceID: deviceID,
                    selector: kAudioDevicePropertyDeviceNameCFString
                )
                let uid = audioDeviceStringProperty(
                    deviceID: deviceID,
                    selector: kAudioDevicePropertyDeviceUID
                )

                devices.append(AudioDeviceInfo(
                    id: deviceID,
                    name: name,
                    uid: uid
                ))
            }
        }

        DispatchQueue.main.async {
            self.availableInputDevices = devices
            // 如果之前选的设备不在列表中，自动选第一个
            if let selected = self.selectedInputDeviceID,
               !devices.contains(where: { $0.id == selected }) {
                self.selectedInputDeviceID = devices.first?.id
            }
            if self.selectedInputDeviceID == nil {
                self.selectedInputDeviceID = devices.first?.id
            }
        }
    }

    // MARK: - 启动/停止

    func start() {
        guard !isListening else { return }
        guard !apiKey.isEmpty else {
            statusMessage = "未配置 DashScope API Key"
            addDebug("错误: 请先配置 DashScope API Key")
            return
        }
        guard selectedInputDeviceID != nil else {
            statusMessage = "未选择音频输入设备"
            addDebug("错误: 请选择音频输入设备（如 WING RACK USB）")
            return
        }

        isEnabled = true
        saveDeviceSelection()
        addDebug("AI语音校准启动中...")

        // 1. 启动音频采集
        startAudioCapture()

        // 2. 连接 DashScope WebSocket
        connectWebSocket()
    }

    func stop() {
        isEnabled = false
        isListening = false
        isConnected = false
        isTaskStarted = false

        // 停止音频采集
        stopAudioCapture()

        // 关闭 WebSocket
        disconnectWebSocket()

        // 取消重连
        reconnectTimer?.invalidate()
        reconnectTimer = nil
        reconnectAttempts = 0

        statusMessage = "已停止"
        addDebug("AI语音校准已停止")
    }

    // MARK: - 音频采集 (AVAudioEngine)

    private func startAudioCapture() {
        audioEngine = AVAudioEngine()
        guard let engine = audioEngine else { return }

        // 设置输入设备
        if let deviceID = selectedInputDeviceID {
            setInputDevice(deviceID: deviceID, engine: engine)
        }

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        addDebug("音频输入: \(inputFormat.sampleRate)Hz, \(inputFormat.channelCount)ch")

        // 目标格式: 16kHz, 单声道, 16bit PCM
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: true
        ) else {
            addDebug("错误: 无法创建目标音频格式")
            return
        }

        // 安装转换器
        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            addDebug("错误: 无法创建音频格式转换器")
            return
        }

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            guard let self = self, self.isTaskStarted else { return }

            // 转换格式
            let frameCount = AVAudioFrameCount(Double(buffer.frameLength) * self.sampleRate / inputFormat.sampleRate)
            guard let convertedBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: frameCount) else { return }

            var error: NSError?
            let status = converter.convert(to: convertedBuffer, error: &error) { inNumPackets, outStatus in
                outStatus.pointee = .haveData
                return buffer
            }

            if status == .haveData, let int16Data = convertedBuffer.int16ChannelData {
                let dataSize = Int(convertedBuffer.frameLength) * 2  // 16bit = 2 bytes
                let data = Data(bytes: int16Data[0], count: dataSize)
                self.enqueueAudioData(data)
            }
        }

        do {
            try engine.start()
            isListening = true
            statusMessage = "正在监听..."
            addDebug("音频采集已启动")
        } catch {
            addDebug("错误: 音频引擎启动失败 - \(error.localizedDescription)")
            statusMessage = "音频启动失败"
        }
    }

    private func stopAudioCapture() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        audioSendQueue.async { [weak self] in
            self?.resetAudioSendState()
        }
    }

    /// 设置 AVAudioEngine 的输入设备（macOS Core Audio）
    private func setInputDevice(deviceID: AudioDeviceID, engine: AVAudioEngine) {
        let inputNode = engine.inputNode
        var deviceIDVar = deviceID

        let unit = inputNode.audioUnit!
        let status = AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceIDVar,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        if status != noErr {
            addDebug("警告: 设置音频输入设备失败 (OSStatus: \(status))")
        } else {
            let deviceName = availableInputDevices.first(where: { $0.id == deviceID })?.name ?? "未知"
            addDebug("已选择输入设备: \(deviceName)")
        }
    }

    // MARK: - DashScope WebSocket

    private func connectWebSocket() {
        guard let url = URL(string: wsURL) else { return }

        var request = URLRequest(url: url)
        request.setValue("bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        urlSession = URLSession(configuration: .default)
        webSocketTask = urlSession?.webSocketTask(with: request)
        webSocketTask?.resume()

        addDebug("正在连接 DashScope...")

        // 开始接收消息
        receiveMessage()

        // 发送 run-task 启动识别
        sendRunTask()
    }

    private func disconnectWebSocket() {
        if isTaskStarted {
            sendFinishTask()
        }
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        isConnected = false
        isTaskStarted = false
    }

    /// 发送 run-task 事件启动实时语音识别
    private func sendRunTask() {
        taskId = UUID().uuidString

        let message: [String: Any] = [
            "header": [
                "action": "run-task",
                "task_id": taskId,
                "streaming": "duplex"
            ],
            "payload": [
                "task_group": "audio",
                "task": "asr",
                "function": "recognition",
                "model": model,
                "parameters": [
                    "format": audioFormat,
                    "sample_rate": Int(sampleRate),
                    "disfluency_removal_enabled": true,    // 过滤语气词
                    "language_hints": ["zh", "yue", "en"], // 中文+粤语+英文
                    "heartbeat": true                       // 长连接保活
                ] as [String: Any],
                "input": [:] as [String: Any]
            ] as [String: Any]
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let jsonString = String(data: data, encoding: .utf8) else {
            addDebug("错误: run-task JSON 序列化失败")
            return
        }

        webSocketTask?.send(.string(jsonString)) { [weak self] error in
            if let error = error {
                self?.addDebug("错误: run-task 发送失败 - \(error.localizedDescription)")
            } else {
                self?.addDebug("run-task 已发送 (taskId: \(self?.taskId.prefix(8) ?? "")...)")
            }
        }
    }

    /// 发送 finish-task 结束识别
    private func sendFinishTask() {
        let message: [String: Any] = [
            "header": [
                "action": "finish-task",
                "task_id": taskId,
                "streaming": "duplex"
            ],
            "payload": [
                "input": [:] as [String: Any]
            ]
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let jsonString = String(data: data, encoding: .utf8) else { return }

        webSocketTask?.send(.string(jsonString)) { _ in }
    }

    /// 将音频放入有界队列。弱网时只保留最近约 2 秒，避免发送任务和内存无限增长。
    private func enqueueAudioData(_ data: Data) {
        audioSendQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.isTaskStarted else {
                self.resetAudioSendState()
                return
            }

            self.audioBuffer.append(data)
            while self.audioBuffer.count >= self.audioBufferSize {
                let chunk = Data(self.audioBuffer.prefix(self.audioBufferSize))
                self.audioBuffer.removeFirst(self.audioBufferSize)

                if self.pendingAudioChunks.count >= self.maxPendingAudioChunks {
                    self.pendingAudioChunks.removeFirst()
                }
                self.pendingAudioChunks.append(chunk)
            }

            self.sendNextAudioChunkIfNeeded()
        }
    }

    /// 同一时间只保留一个 WebSocket send 在途，完成后再发送下一块。
    private func sendNextAudioChunkIfNeeded() {
        guard !isAudioSendInFlight,
              !pendingAudioChunks.isEmpty,
              isTaskStarted,
              let task = webSocketTask else { return }

        let chunk = pendingAudioChunks.removeFirst()
        let generation = audioStreamGeneration
        isAudioSendInFlight = true

        task.send(.data(chunk)) { [weak self] error in
            guard let self = self else { return }
            self.audioSendQueue.async {
                guard generation == self.audioStreamGeneration else { return }
                self.isAudioSendInFlight = false

                if let error = error {
                    self.resetAudioSendState()
                    DispatchQueue.main.async {
                        self.addDebug("音频发送错误: \(error.localizedDescription)")
                        self.handleConnectionError()
                    }
                    return
                }

                self.sendNextAudioChunkIfNeeded()
            }
        }
    }

    /// 只能在 audioSendQueue 上调用。
    private func resetAudioSendState() {
        audioStreamGeneration &+= 1
        audioBuffer.removeAll(keepingCapacity: true)
        pendingAudioChunks.removeAll(keepingCapacity: true)
        isAudioSendInFlight = false
    }

    /// 接收 WebSocket 消息
    private func receiveMessage() {
        webSocketTask?.receive { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    self.handleServerMessage(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.handleServerMessage(text)
                    }
                @unknown default:
                    break
                }
                // 继续接收下一条消息
                self.receiveMessage()

            case .failure(let error):
                DispatchQueue.main.async {
                    self.addDebug("WebSocket 接收错误: \(error.localizedDescription)")
                    self.handleConnectionError()
                }
            }
        }
    }

    /// 解析服务端消息
    private func handleServerMessage(_ jsonString: String) {
        guard let data = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let header = json["header"] as? [String: Any],
              let event = header["event"] as? String else {
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }

            switch event {
            case "task-started":
                self.isConnected = true
                self.isTaskStarted = true
                self.reconnectAttempts = 0
                self.statusMessage = "AI识别中"
                self.addDebug("✅ DashScope 连接成功，开始实时识别")

            case "result-generated":
                self.parseASRResult(json)

            case "task-finished":
                self.addDebug("识别任务完成")
                // 如果仍处于启用状态，自动重连
                if self.isEnabled {
                    self.reconnect()
                }

            case "task-failed":
                let payload = json["payload"] as? [String: Any]
                let errorMsg = payload?["message"] as? String ?? "未知错误"
                let errorCode = payload?["code"] as? String ?? ""
                self.addDebug("❌ 识别失败: [\(errorCode)] \(errorMsg)")
                self.statusMessage = "识别失败"
                // 尝试重连
                if self.isEnabled {
                    self.reconnect()
                }

            default:
                break
            }
        }
    }

    /// 解析 ASR 识别结果
    /// paraformer-realtime-v2 协议：payload.output.sentence 内含
    ///   - text: 当前句文本（部分结果会随时间增长）
    ///   - sentence_end: Bool，true 表示这一句已断句结束（最终结果）
    ///   - begin_time / end_time: 毫秒时间戳
    private func parseASRResult(_ json: [String: Any]) {
        guard let payload = json["payload"] as? [String: Any],
              let output = payload["output"] as? [String: Any],
              let sentence = output["sentence"] as? [String: Any] else {
            return
        }

        let text = sentence["text"] as? String ?? ""
        guard !text.isEmpty else { return }

        // 句子结束判定：优先读协议字段 sentence_end，其次兼容 header.attributes
        let isSentenceEnd: Bool
        if let flag = sentence["sentence_end"] as? Bool {
            isSentenceEnd = flag
        } else {
            let header = json["header"] as? [String: Any]
            let attributes = header?["attributes"] as? [String: Any]
            isSentenceEnd = attributes?["sentence_end"] as? Bool ?? false
        }

        recognizedText = text
        onTextRecognized?(text, isSentenceEnd)
    }

    // MARK: - 重连逻辑

    private func handleConnectionError() {
        guard isEnabled else { return }
        isConnected = false
        isTaskStarted = false

        reconnect()
    }

    private func reconnect() {
        guard reconnectAttempts < maxReconnectAttempts else {
            statusMessage = "连接失败（已重试\(maxReconnectAttempts)次）"
            addDebug("已达最大重连次数，停止重连")
            return
        }

        reconnectAttempts += 1
        let delay = min(Double(reconnectAttempts) * 2.0, 10.0)
        statusMessage = "重连中(\(reconnectAttempts)/\(maxReconnectAttempts))..."
        addDebug("将在 \(String(format: "%.0f", delay))秒后重连 (\(reconnectAttempts)/\(maxReconnectAttempts))")

        reconnectTimer?.invalidate()
        reconnectTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self = self, self.isEnabled else { return }
            self.disconnectWebSocket()
            self.connectWebSocket()
        }
    }

    // MARK: - 调试信息

    private func addDebug(_ message: String) {
        let timestamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        let entry = "[\(timestamp)] \(message)"
        print("[VoiceCalibration] \(message)")

        DispatchQueue.main.async {
            self.debugMessages.append(entry)
            if self.debugMessages.count > 100 {
                self.debugMessages.removeFirst(self.debugMessages.count - 60)
            }
        }
    }
}
