// LyricsModels.swift
// 数据模型 - Mac端和iOS端共享

import Foundation
import SwiftUI

// MARK: - 歌词行
struct LyricLine: Codable, Identifiable, Equatable {
    let id: UUID
    let time: Double      // 秒数（如 63.5 = 1:03.5）
    let text: String      // 歌词文本
    var translation: String? // 翻译（可选）

    init(id: UUID = UUID(), time: Double, text: String, translation: String? = nil) {
        self.id = id
        self.time = time
        self.text = text
        self.translation = translation
    }
}

// MARK: - 歌曲信息
struct SongInfo: Codable {
    let title: String
    let artist: String
    let album: String?
    let duration: Double?  // 总时长（秒）
}

// MARK: - 消息协议（双向：手机↔Mac）
enum PeerMessageType: String, Codable {
    case songLoaded       // 歌曲加载完成，附带完整歌词
    case playbackSync     // 播放进度同步
    case lineChanged      // 当前行变化
    case playbackControl  // 播放/暂停/停止
    case apiConfigUpdate  // Mac→iOS: 推送API配置更新
    case aiCalibration    // Mac→iOS: AI语音校准（跳转到指定行）
    case aiModeSync       // 双向: AI模式开关同步
    case openMicQueue     // OpenMic→Mac: 开放麦排麦看板（显示/更新/隐藏）
    case ping             // 手机→Mac: 心跳保活（无内容，防止连接闲置被掐断）
}

struct PeerMessage: Codable {
    let type: PeerMessageType
    let payload: Data

    // 构造函数
    static func songLoaded(song: SongInfo, lyrics: [LyricLine]) -> PeerMessage {
        let data = SongLoadedPayload(song: song, lyrics: lyrics)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .songLoaded, payload: payload)
    }

    static func playbackSync(currentTime: Double, isPlaying: Bool, lineProgress: Double = 0) -> PeerMessage {
        let data = PlaybackSyncPayload(currentTime: currentTime, isPlaying: isPlaying, lineProgress: lineProgress)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .playbackSync, payload: payload)
    }

    static func lineChanged(lineIndex: Int, currentTime: Double) -> PeerMessage {
        let data = LineChangedPayload(lineIndex: lineIndex, currentTime: currentTime)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .lineChanged, payload: payload)
    }

    static func playbackControl(action: PlaybackAction) -> PeerMessage {
        let data = PlaybackControlPayload(action: action)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .playbackControl, payload: payload)
    }
}

struct SongLoadedPayload: Codable {
    let song: SongInfo
    let lyrics: [LyricLine]
}

struct PlaybackSyncPayload: Codable {
    let currentTime: Double
    let isPlaying: Bool
    var lineProgress: Double = 0  // 行内进度 0~1（逐字动画同步用）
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

// MARK: - API配置更新载荷
struct APIConfigPayload: Codable {
    let configJSON: String  // 完整的 api_config.json 内容
    let version: Int
}

extension PeerMessage {
    static func apiConfigUpdate(configJSON: String, version: Int) -> PeerMessage {
        let data = APIConfigPayload(configJSON: configJSON, version: version)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .apiConfigUpdate, payload: payload)
    }
}

// MARK: - AI语音校准载荷
struct AICalibrationPayload: Codable {
    let targetLineIndex: Int   // 目标行号
    let confidence: Double     // 匹配置信度
    let recognizedText: String // 识别到的文本
    let currentTime: Double    // 校准后的时间
}

struct AIModePayload: Codable {
    let enabled: Bool          // AI模式开关状态
}

extension PeerMessage {
    static func aiCalibration(targetLine: Int, confidence: Double, text: String, time: Double) -> PeerMessage {
        let data = AICalibrationPayload(targetLineIndex: targetLine, confidence: confidence, recognizedText: text, currentTime: time)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .aiCalibration, payload: payload)
    }

    static func aiModeSync(enabled: Bool) -> PeerMessage {
        let data = AIModePayload(enabled: enabled)
        let payload = (try? JSONEncoder().encode(data)) ?? Data()
        return PeerMessage(type: .aiModeSync, payload: payload)
    }
}

// MARK: - 开放麦排麦看板载荷
// 注意：字段名必须与 OpenMic App 端的同名结构保持完全一致（跨 App JSON 协议）
struct OpenMicBoardItem: Codable, Identifiable, Equatable {
    let id: String         // 排麦记录唯一ID（UUID字符串）
    let order: Int         // 在队列中的序号（1起）
    let table: String      // 桌号
    let song: String       // 歌名
    let isSung: Bool       // 是否已唱
}

struct OpenMicQueuePayload: Codable, Equatable {
    let show: Bool             // true=显示/更新看板，false=隐藏看板
    let title: String          // 看板标题
    let items: [OpenMicBoardItem]
    let sungCount: Int
    let totalCount: Int
    let onStageId: String?     // 当前上场记录ID
    let nextId: String?        // 下一位记录ID
    var spinHighlightId: String?  // 老虎机抽歌：当前橙色高亮卡片ID（非空=抽卡进行中）
    var drawCount: Int?        // 已抽歌次数
    var maxDraws: Int?         // 最大抽歌次数（0/缺省=不限）
    var spinCountdown: Int?    // 抽歌倒计时剩余秒数（非空=正在倒计时，显示呼吸圆圈）
    var spinColor: String?     // 抽奖圆圈颜色（purple/orange/blue/green/red/gold）
    var spinOpacity: Double?   // 抽奖圆圈透明度系数（0.2~1.0，缺省=1.0）
    var subtitle: String?      // 看板副标题（显示在标题旁，缺省用默认文案）
}

extension PeerMessage {
    static func openMicQueue(_ payload: OpenMicQueuePayload) -> PeerMessage {
        let data = (try? JSONEncoder().encode(payload)) ?? Data()
        return PeerMessage(type: .openMicQueue, payload: data)
    }
}

// MARK: - 歌词样式配置
struct LyricsStyle: Codable {
    // 字体
    var fontName: String = "PingFang SC"
    var fontSize: CGFloat = 48
    var fontWeight: FontWeight = .bold

    // 当前行颜色
    var currentLineColor: CodableColor = CodableColor(r: 1, g: 0.85, b: 0)     // 金色
    var currentLineGlow: Bool = true

    // 其他行颜色
    var otherLineColor: CodableColor = CodableColor(r: 1, g: 1, b: 1, a: 0.5)  // 半透明白

    // 已唱过行颜色
    var pastLineColor: CodableColor = CodableColor(r: 0.6, g: 0.6, b: 0.6, a: 0.4)

    // 背景
    var backgroundColor: CodableColor = CodableColor(r: 0, g: 0, b: 0)          // 黑色
    var backgroundOpacity: Double = 1.0
    var backgroundImage: String? = nil  // 背景图片路径
    var backgroundMode: BackgroundMode = .solidColor
    var backgroundAnimation: BackgroundAnimationType = .starrySky

    // 歌词动画
    var animationStyle: AnimationStyleType = .kineticGold
    var animationSpeed: Double = 0.5  // 0.1~1.0
    var a60AnimationStyle: A60AnimationStyleType = .fade
    var a60AnimationSpeed: Double = 0.5  // 0.1~1.0

    // 布局
    var alignment: TextAlignmentType = .center
    var lineSpacing: CGFloat = 20
    var showTranslation: Bool = true
    var visibleLineCount: Int = 5     // 可见行数（当前行上下各几行）
    var padding: CGFloat = 40

    enum FontWeight: String, Codable, CaseIterable {
        case regular, medium, semibold, bold, heavy
        var swiftUI: Font.Weight {
            switch self {
            case .regular: return .regular
            case .medium: return .medium
            case .semibold: return .semibold
            case .bold: return .bold
            case .heavy: return .heavy
            }
        }
    }

    enum BackgroundMode: String, Codable, CaseIterable {
        case solidColor = "纯色"
        case animation = "动画"
    }

    enum BackgroundAnimationType: String, Codable, CaseIterable {
        case starrySky = "星空"
        case snowfall = "雪花"
        case fallingLeaves = "落叶"
        case random = "随机动画"

        static let concreteAnimations: [BackgroundAnimationType] = [
            .starrySky,
            .snowfall,
            .fallingLeaves
        ]

        static func randomConcrete(excluding current: BackgroundAnimationType) -> BackgroundAnimationType {
            let candidates = concreteAnimations.filter { $0 != current }
            return candidates.randomElement() ?? concreteAnimations[0]
        }
    }

    enum AnimationStyleType: String, Codable, CaseIterable {
        case none = "无动画"
        case scale = "缩放高亮"
        case karaoke = "卡拉OK逐字"
        case wave = "波浪律动"
        case pulse = "脉冲呼吸"
        case float3D = "3D浮现"
        case randomSize = "随机大小"
        case kineticGold = "动感金句"
        case neonPulse = "霓虹脉冲"
        case kineticTypo = "动力学排版"
        case tangzhuo = "民谣棠灼哥力作"
        // 旧配置兼容：解码后会迁移为“星空背景 + 民谣棠歌词动画”
        case starrySky = "星空"

        /// 可在界面中选择的动画（已隐藏：缩放高亮/波浪律动/脉冲呼吸/3D浮现/随机大小）
        static var selectable: [AnimationStyleType] {
            [.none, .karaoke, .kineticGold, .neonPulse, .kineticTypo, .tangzhuo]
        }
    }

    enum A60AnimationStyleType: String, Codable, CaseIterable {
        case none = "无动画"
        case fade = "淡入切换"
        case horizontalSlide = "水平滑入"
        case verticalSlide = "向上滚动"
    }

    var effectiveLyricsAnimationStyle: AnimationStyleType {
        animationStyle == .starrySky ? .tangzhuo : animationStyle
    }

    enum TextAlignmentType: String, Codable, CaseIterable {
        case leading = "左对齐"
        case center = "居中"
        case trailing = "右对齐"
        var swiftUI: TextAlignment {
            switch self {
            case .leading: return .leading
            case .center: return .center
            case .trailing: return .trailing
            }
        }
        var horizontal: HorizontalAlignment {
            switch self {
            case .leading: return .leading
            case .center: return .center
            case .trailing: return .trailing
            }
        }
    }

    // 自定义解码：兼容已删除的动画模式（如用户之前保存了 .smooth 等）
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fontName = (try? container.decode(String.self, forKey: .fontName)) ?? "PingFang SC"
        fontSize = (try? container.decode(CGFloat.self, forKey: .fontSize)) ?? 48
        fontWeight = (try? container.decode(FontWeight.self, forKey: .fontWeight)) ?? .bold
        currentLineColor = (try? container.decode(CodableColor.self, forKey: .currentLineColor)) ?? CodableColor(r: 1, g: 0.85, b: 0)
        currentLineGlow = (try? container.decode(Bool.self, forKey: .currentLineGlow)) ?? true
        otherLineColor = (try? container.decode(CodableColor.self, forKey: .otherLineColor)) ?? CodableColor(r: 1, g: 1, b: 1, a: 0.5)
        pastLineColor = (try? container.decode(CodableColor.self, forKey: .pastLineColor)) ?? CodableColor(r: 0.6, g: 0.6, b: 0.6, a: 0.4)
        backgroundColor = (try? container.decode(CodableColor.self, forKey: .backgroundColor)) ?? CodableColor(r: 0, g: 0, b: 0)
        backgroundOpacity = (try? container.decode(Double.self, forKey: .backgroundOpacity)) ?? 1.0
        backgroundImage = try? container.decode(String?.self, forKey: .backgroundImage)
        let savedBackgroundMode = try? container.decode(BackgroundMode.self, forKey: .backgroundMode)
        backgroundAnimation = (try? container.decode(BackgroundAnimationType.self, forKey: .backgroundAnimation)) ?? .starrySky
        let savedAnimationStyle = (try? container.decode(AnimationStyleType.self, forKey: .animationStyle)) ?? .kineticGold
        if savedAnimationStyle == .starrySky {
            // 旧版“星空”同时控制背景和歌词；迁移后拆成星空背景 + 原有灼哥歌词动画。
            backgroundMode = .animation
            backgroundAnimation = .starrySky
            animationStyle = .tangzhuo
        } else {
            backgroundMode = savedBackgroundMode ?? .solidColor
            animationStyle = savedAnimationStyle
        }
        // 已隐藏的旧动画 → 回退到动感金句，避免界面选择器无匹配项
        if [.scale, .wave, .pulse, .float3D, .randomSize].contains(animationStyle) {
            animationStyle = .kineticGold
        }
        animationSpeed = (try? container.decode(Double.self, forKey: .animationSpeed)) ?? 0.5
        a60AnimationStyle = (try? container.decode(A60AnimationStyleType.self, forKey: .a60AnimationStyle)) ?? .fade
        a60AnimationSpeed = (try? container.decode(Double.self, forKey: .a60AnimationSpeed)) ?? 0.5
        alignment = (try? container.decode(TextAlignmentType.self, forKey: .alignment)) ?? .center
        lineSpacing = (try? container.decode(CGFloat.self, forKey: .lineSpacing)) ?? 20
        showTranslation = (try? container.decode(Bool.self, forKey: .showTranslation)) ?? true
        visibleLineCount = (try? container.decode(Int.self, forKey: .visibleLineCount)) ?? 5
        padding = (try? container.decode(CGFloat.self, forKey: .padding)) ?? 40
    }

    init() {}
}

// 可编码的颜色
struct CodableColor: Codable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double = 1.0

    var color: Color { Color(red: r, green: g, blue: b, opacity: a) }
    var nsColor: NSColor { NSColor(red: r, green: g, blue: b, alpha: a) }

    init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(from nsColor: NSColor) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        let c = nsColor.usingColorSpace(.sRGB) ?? nsColor
        c.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        self.r = Double(red); self.g = Double(green); self.b = Double(blue); self.a = Double(alpha)
    }
}
