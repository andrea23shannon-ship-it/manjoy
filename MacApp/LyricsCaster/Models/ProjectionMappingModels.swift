import CoreGraphics
import Foundation

struct NormalizedProjectionRect: Codable, Equatable {
    static let minimumSize = 0.02

    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let full = NormalizedProjectionRect(x: 0, y: 0, width: 1, height: 1)

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    mutating func normalize() {
        width = min(1, max(Self.minimumSize, width))
        height = min(1, max(Self.minimumSize, height))
        x = min(1 - width, max(0, x))
        y = min(1 - height, max(0, y))
    }

    func normalized() -> NormalizedProjectionRect {
        var copy = self
        copy.normalize()
        return copy
    }
}

enum ProjectionSliceScalingMode: String, Codable, CaseIterable, Identifiable {
    case stretch
    case aspectFit
    case aspectFill

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stretch:
            return "拉伸铺满"
        case .aspectFit:
            return "完整适配"
        case .aspectFill:
            return "填满裁切"
        }
    }
}

struct ProjectionSlice: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var isEnabled: Bool
    var sourceRect: NormalizedProjectionRect
    var destinationRect: NormalizedProjectionRect
    var scalingMode: ProjectionSliceScalingMode

    init(
        id: UUID = UUID(),
        name: String,
        isEnabled: Bool = true,
        sourceRect: NormalizedProjectionRect = .full,
        destinationRect: NormalizedProjectionRect = .full,
        scalingMode: ProjectionSliceScalingMode = .stretch
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.sourceRect = sourceRect.normalized()
        self.destinationRect = destinationRect.normalized()
        self.scalingMode = scalingMode
    }

    mutating func normalize() {
        sourceRect.normalize()
        destinationRect.normalize()
    }
}

struct ProjectionMappingProfile: Codable, Equatable {
    static let sourceCanvasWidth: CGFloat = 1920
    static let sourceCanvasHeight: CGFloat = 1080
    static let sevenPanelThreeGroupsName = "7屏三组（2+3+2）"
    static let sevenPanelPhysicalCanvasSize = CGSize(width: 7, height: 0.65)
    static let sevenPanelPixelCanvasSize = CGSize(width: 1792, height: 80)

    var name: String
    var isMappingEnabled: Bool
    var slices: [ProjectionSlice]

    var physicalCanvasSize: CGSize? {
        guard isMappingEnabled, name == Self.sevenPanelThreeGroupsName else {
            return nil
        }
        return Self.sevenPanelPhysicalCanvasSize
    }

    var pixelCanvasSize: CGSize? {
        guard isMappingEnabled, name == Self.sevenPanelThreeGroupsName else {
            return nil
        }
        return Self.sevenPanelPixelCanvasSize
    }

    var minimumPixelViewportWidth: CGFloat? {
        guard let canvasSize = pixelCanvasSize else { return nil }
        return slices
            .filter(\.isEnabled)
            .map { CGFloat($0.destinationRect.width) * canvasSize.width }
            .min()
    }

    static func fullScreen() -> ProjectionMappingProfile {
        ProjectionMappingProfile(
            name: "全屏",
            isMappingEnabled: false,
            slices: [
                ProjectionSlice(name: "完整画面")
            ]
        )
    }

    static func sevenPanelThreeGroups() -> ProjectionMappingProfile {
        let panelWidth = 1.0 / 7.0
        return ProjectionMappingProfile(
            name: sevenPanelThreeGroupsName,
            isMappingEnabled: true,
            slices: [
                ProjectionSlice(
                    name: "第1组（1-2）",
                    destinationRect: NormalizedProjectionRect(
                        x: 0,
                        y: 0,
                        width: panelWidth * 2,
                        height: 1
                    )
                ),
                ProjectionSlice(
                    name: "第2组（3-5）",
                    destinationRect: NormalizedProjectionRect(
                        x: panelWidth * 2,
                        y: 0,
                        width: panelWidth * 3,
                        height: 1
                    )
                ),
                ProjectionSlice(
                    name: "第3组（6-7）",
                    destinationRect: NormalizedProjectionRect(
                        x: panelWidth * 5,
                        y: 0,
                        width: panelWidth * 2,
                        height: 1
                    )
                )
            ]
        )
    }

    mutating func normalize() {
        if slices.isEmpty {
            slices = [ProjectionSlice(name: "区域1")]
        }
        for index in slices.indices {
            slices[index].normalize()
        }
    }
}
