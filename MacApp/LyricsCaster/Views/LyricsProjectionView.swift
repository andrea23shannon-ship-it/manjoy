// LyricsProjectionView.swift
// Mac端 - 歌词投影视图
// 全屏显示在投影仪或 LED 屏上，支持多种动画效果
// 每块外接屏幕由 ScreenManager 建立独立投影窗口

import SwiftUI
import QuartzCore

/// 全局待机图片缓存（避免每次 body 求值都从磁盘读取）
private class StandbyImageCache {
    static let shared = StandbyImageCache()
    private var cache: [String: NSImage] = [:]
    private let maxCount = 20  // 最多缓存20张

    func image(forPath path: String) -> NSImage? {
        if let cached = cache[path] { return cached }
        guard let img = NSImage(contentsOfFile: path) else { return nil }
        // 超出缓存上限时清除最早的
        if cache.count >= maxCount {
            cache.removeAll()
        }
        cache[path] = img
        return img
    }

    func clear() { cache.removeAll() }
}

private struct StarPoint: Identifiable, Equatable {
    let id: Int
    let x: CGFloat
    let y: CGFloat
    let size: CGFloat
    let tone: Int
    let brightness: Int
    let isSparkle: Bool
    let minimumOpacity: Double
    let maximumOpacity: Double
    let twinkleDuration: Double
    let twinkleDelay: Double
}

private struct StarSeedGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func nextUnit() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let value = (state >> 11) & ((1 << 53) - 1)
        return Double(value) / Double(1 << 53)
    }
}

private enum StarfieldCatalog {
    static let staticStars = makeStars(count: 60, seed: 0x5354_4152, twinkling: false)
    static let twinklingStars = makeStars(count: 9, seed: 0x4E49_4748, twinkling: true)
    private static let sparkleIndexes: Set<Int> = [0, 2, 4, 8]

    private static func makeStars(count: Int, seed: UInt64, twinkling: Bool) -> [StarPoint] {
        var generator = StarSeedGenerator(seed: seed)
        return (0..<count).map { index in
            let brightness = Int(generator.nextUnit() * 2.0)
            let isSparkle = twinkling && sparkleIndexes.contains(index)
            let baseSize: CGFloat = isSparkle ? 70.0 : (twinkling ? 24.0 : 10.0)
            let sizeRange: CGFloat = isSparkle ? 60.0 : (twinkling ? 38.0 : 22.0)
            return StarPoint(
                id: (twinkling ? 10_000 : 0) + index,
                x: CGFloat(generator.nextUnit()),
                y: CGFloat(generator.nextUnit()),
                size: baseSize + CGFloat(generator.nextUnit()) * sizeRange,
                tone: Int(generator.nextUnit() * 3.0),
                brightness: min(1, brightness),
                isSparkle: isSparkle,
                minimumOpacity: twinkling ? 0.04 + generator.nextUnit() * 0.12 : 1,
                maximumOpacity: twinkling ? 0.86 + generator.nextUnit() * 0.14 : 1,
                twinkleDuration: twinkling ? 4.2 + generator.nextUnit() * 3.2 : 0,
                twinkleDelay: twinkling ? generator.nextUnit() * 7.4 : 0
            )
        }
    }
}

private func starColor(tone: Int, alpha: CGFloat = 1) -> NSColor {
    switch tone {
    case 1:
        return NSColor(calibratedRed: 0.88, green: 0.94, blue: 1.0, alpha: alpha)
    case 2:
        return NSColor(calibratedRed: 1.0, green: 0.97, blue: 0.88, alpha: alpha)
    default:
        return NSColor(calibratedWhite: 1.0, alpha: alpha)
    }
}

private enum SoftStarTextureCache {
    private static var textures: [String: CGImage] = [:]
    private static let lock = NSLock()

    static func image(tone: Int, peakAlpha: CGFloat) -> CGImage? {
        let key = "\(tone)-\(Int((peakAlpha * 100).rounded()))"
        lock.lock()
        defer { lock.unlock() }
        if let cached = textures[key] {
            return cached
        }

        let dimension = 192
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: dimension,
            height: dimension,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        let baseColor = starColor(tone: tone)
        func drawLobe(center: CGPoint, radius: CGFloat, strength: CGFloat) {
            let colors = [
                baseColor.withAlphaComponent(peakAlpha * strength).cgColor,
                baseColor.withAlphaComponent(peakAlpha * strength * 0.48).cgColor,
                baseColor.withAlphaComponent(peakAlpha * strength * 0.14).cgColor,
                NSColor.clear.cgColor
            ] as CFArray
            let locations: [CGFloat] = [0, 0.22, 0.58, 1]
            guard let gradient = CGGradient(
                colorsSpace: colorSpace,
                colors: colors,
                locations: locations
            ) else {
                return
            }
            context.drawRadialGradient(
                gradient,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: radius,
                options: []
            )
        }

        drawLobe(center: CGPoint(x: 96, y: 96), radius: 92, strength: 0.72)
        drawLobe(center: CGPoint(x: 72, y: 99), radius: 58, strength: 0.24)
        drawLobe(center: CGPoint(x: 119, y: 82), radius: 53, strength: 0.21)
        drawLobe(center: CGPoint(x: 105, y: 119), radius: 47, strength: 0.18)

        guard let image = context.makeImage() else {
            return nil
        }
        textures[key] = image
        return image
    }
}

private func makeSoftStarLayer(tone: Int, peakAlpha: CGFloat) -> CALayer {
    let layer = CALayer()
    layer.contents = SoftStarTextureCache.image(tone: tone, peakAlpha: peakAlpha)
    layer.contentsGravity = .resize
    layer.magnificationFilter = .linear
    layer.minificationFilter = .trilinear
    return layer
}

private final class StarRushCometLayer: CALayer {
    init(compact: Bool) {
        super.init()

        let length: CGFloat = compact ? 96 : 220
        let height: CGFloat = compact ? 8 : 16
        let headX = length - height * 1.15
        bounds = CGRect(x: 0, y: 0, width: length, height: height * 4)
        anchorPoint = CGPoint(x: headX / length, y: 0.5)
        opacity = 0
        masksToBounds = false

        let centerY = bounds.midY
        let glowPath = Self.tailPath(headX: headX, centerY: centerY, halfHeight: height * 0.55)
        let glowMask = CAShapeLayer()
        glowMask.frame = bounds
        glowMask.path = glowPath

        let tailGlow = CAGradientLayer()
        tailGlow.frame = bounds
        tailGlow.startPoint = CGPoint(x: 0, y: 0.5)
        tailGlow.endPoint = CGPoint(x: 1, y: 0.5)
        tailGlow.colors = [
            NSColor.clear.cgColor,
            NSColor(calibratedRed: 0.50, green: 0.72, blue: 1.0, alpha: 0.10).cgColor,
            NSColor(calibratedRed: 0.76, green: 0.90, blue: 1.0, alpha: 0.52).cgColor,
            NSColor.white.withAlphaComponent(0.94).cgColor
        ]
        tailGlow.locations = [0, 0.45, 0.80, 1]
        tailGlow.mask = glowMask
        tailGlow.shadowColor = NSColor(calibratedRed: 0.66, green: 0.84, blue: 1.0, alpha: 1).cgColor
        tailGlow.shadowOpacity = 0.78
        tailGlow.shadowRadius = compact ? 4 : 9
        tailGlow.shadowOffset = .zero
        tailGlow.shadowPath = glowPath
        addSublayer(tailGlow)

        let corePath = Self.tailPath(headX: headX, centerY: centerY, halfHeight: max(0.8, height * 0.11))
        let coreMask = CAShapeLayer()
        coreMask.frame = bounds
        coreMask.path = corePath

        let tailCore = CAGradientLayer()
        tailCore.frame = bounds
        tailCore.startPoint = CGPoint(x: 0, y: 0.5)
        tailCore.endPoint = CGPoint(x: 1, y: 0.5)
        tailCore.colors = [
            NSColor.clear.cgColor,
            NSColor.white.withAlphaComponent(0.18).cgColor,
            NSColor.white.cgColor
        ]
        tailCore.locations = [0.12, 0.72, 1]
        tailCore.mask = coreMask
        addSublayer(tailCore)

        let glowDiameter = height * 4
        let headGlow = CAGradientLayer()
        headGlow.type = .radial
        headGlow.frame = CGRect(
            x: headX - glowDiameter * 0.5,
            y: centerY - glowDiameter * 0.5,
            width: glowDiameter,
            height: glowDiameter
        )
        headGlow.startPoint = CGPoint(x: 0.5, y: 0.5)
        headGlow.endPoint = CGPoint(x: 1, y: 0.5)
        headGlow.colors = [
            NSColor.white.withAlphaComponent(0.98).cgColor,
            NSColor(calibratedRed: 0.74, green: 0.88, blue: 1.0, alpha: 0.58).cgColor,
            NSColor.clear.cgColor
        ]
        headGlow.locations = [0, 0.22, 1]
        addSublayer(headGlow)

        let coreSize = height * 0.52
        let headCore = CAShapeLayer()
        headCore.frame = CGRect(
            x: headX - coreSize * 0.5,
            y: centerY - coreSize * 0.5,
            width: coreSize,
            height: coreSize
        )
        headCore.path = CGPath(ellipseIn: headCore.bounds, transform: nil)
        headCore.fillColor = NSColor.white.cgColor
        headCore.shadowColor = NSColor.white.cgColor
        headCore.shadowOpacity = 1
        headCore.shadowRadius = compact ? 3 : 7
        headCore.shadowOffset = .zero
        headCore.shadowPath = headCore.path
        addSublayer(headCore)

        let fragments: [(x: CGFloat, y: CGFloat, scale: CGFloat, opacity: Float)] = [
            (0.48, -0.46, 0.20, 0.28),
            (0.61, 0.38, 0.27, 0.42),
            (0.72, -0.30, 0.18, 0.52),
            (0.82, 0.48, 0.23, 0.60)
        ]
        for fragment in fragments {
            let size = max(1.2, height * fragment.scale)
            let spark = CAShapeLayer()
            spark.frame = CGRect(
                x: headX * fragment.x - size * 0.5,
                y: centerY + height * fragment.y - size * 0.5,
                width: size,
                height: size
            )
            spark.path = CGPath(ellipseIn: spark.bounds, transform: nil)
            spark.fillColor = NSColor.white.withAlphaComponent(CGFloat(fragment.opacity)).cgColor
            spark.shadowColor = NSColor.white.cgColor
            spark.shadowOpacity = fragment.opacity
            spark.shadowRadius = compact ? 1.5 : 3
            spark.shadowOffset = .zero
            spark.shadowPath = spark.path
            addSublayer(spark)
        }
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        nil
    }

    private static func tailPath(headX: CGFloat, centerY: CGFloat, halfHeight: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: centerY))
        path.addCurve(
            to: CGPoint(x: headX, y: centerY - halfHeight),
            control1: CGPoint(x: headX * 0.42, y: centerY - halfHeight * 0.08),
            control2: CGPoint(x: headX * 0.82, y: centerY - halfHeight)
        )
        path.addLine(to: CGPoint(x: headX, y: centerY + halfHeight))
        path.addCurve(
            to: CGPoint(x: 0, y: centerY),
            control1: CGPoint(x: headX * 0.82, y: centerY + halfHeight),
            control2: CGPoint(x: headX * 0.42, y: centerY + halfHeight * 0.08)
        )
        path.closeSubpath()
        return path
    }
}

private final class StarfieldHostView: NSView {
    private struct Configuration {
        let start: CGPoint
        let end: CGPoint
        let duration: CFTimeInterval
        let delay: CFTimeInterval
        let curve: CGFloat
    }

    private var compact: Bool
    private var staticLayers: [
        (layer: CALayer, stars: [StarPoint], starLayers: [CALayer], depthIndex: Int)
    ] = []
    private var twinklingLayers: [(layer: CALayer, star: StarPoint)] = []
    private var shootingLayers: [(layer: StarRushCometLayer, configuration: Configuration)] = []
    private var animationsInstalled = false

    override var isFlipped: Bool { true }

    init(compact: Bool) {
        self.compact = compact
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        rebuildLayers()
    }

    required init?(coder: NSCoder) {
        nil
    }

    func setCompact(_ value: Bool) {
        guard compact != value else { return }
        compact = value
        rebuildLayers()
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for item in staticLayers {
            item.layer.bounds = CGRect(origin: .zero, size: bounds.size)
            item.layer.anchorPoint = CGPoint(x: 0.5, y: 0.44)
            item.layer.position = CGPoint(x: bounds.midX, y: bounds.height * 0.44)
            for (star, starLayer) in zip(item.stars, item.starLayers) {
                let renderedSize = star.size * (compact ? 0.55 : 1)
                let softSize = renderedSize * 1.8
                starLayer.bounds = CGRect(x: 0, y: 0, width: softSize, height: softSize)
                starLayer.position = CGPoint(
                    x: bounds.width * star.x,
                    y: bounds.height * star.y
                )
            }
        }

        for item in twinklingLayers {
            item.layer.position = point(CGPoint(x: item.star.x, y: item.star.y))
        }

        for item in shootingLayers {
            item.layer.position = point(item.configuration.start)
        }

        CATransaction.commit()

        if !animationsInstalled {
            installAnimations()
        }
    }

    func stopAnimations() {
        for item in staticLayers {
            item.layer.removeAllAnimations()
            for starLayer in item.starLayers {
                starLayer.removeAllAnimations()
            }
        }
        for item in twinklingLayers {
            item.layer.removeAllAnimations()
        }
        for item in shootingLayers {
            item.layer.removeAllAnimations()
        }
        animationsInstalled = false
    }

    private func point(_ normalized: CGPoint) -> CGPoint {
        CGPoint(x: bounds.width * normalized.x, y: bounds.height * normalized.y)
    }

    private func perimeterTarget(seed: Int, overshoot: CGFloat) -> CGPoint {
        let positionSeed = abs(seed * 37 + 17) % 100
        let positionRatio = 0.12 + CGFloat(positionSeed) / 100 * 0.76

        switch abs(seed) % 4 {
        case 0:
            return CGPoint(x: bounds.width * positionRatio, y: -overshoot)
        case 1:
            return CGPoint(x: bounds.width + overshoot, y: bounds.height * positionRatio)
        case 2:
            return CGPoint(x: bounds.width * positionRatio, y: bounds.height + overshoot)
        default:
            return CGPoint(x: -overshoot, y: bounds.height * positionRatio)
        }
    }

    private func point(_ origin: CGPoint, moving vector: CGPoint, progress: CGFloat) -> CGPoint {
        CGPoint(
            x: origin.x + vector.x * progress,
            y: origin.y + vector.y * progress
        )
    }

    private func rebuildLayers() {
        stopAnimations()
        for item in staticLayers {
            item.layer.removeFromSuperlayer()
        }
        for item in twinklingLayers {
            item.layer.removeFromSuperlayer()
        }
        for item in shootingLayers {
            item.layer.removeFromSuperlayer()
        }
        staticLayers.removeAll()
        twinklingLayers.removeAll()
        shootingLayers.removeAll()

        let staticLimit = compact ? 18 : StarfieldCatalog.staticStars.count
        let twinklingLimit = compact ? 3 : StarfieldCatalog.twinklingStars.count
        let staticStars = Array(StarfieldCatalog.staticStars.prefix(staticLimit))

        for depthIndex in 0..<6 {
            let stars = staticStars.filter {
                $0.id % 6 == depthIndex
            }
            let planeLayer = CALayer()
            planeLayer.opacity = 0
            planeLayer.transform = CATransform3DMakeScale(0.18, 0.18, 1)

            let starLayers = stars.map { star in
                let peakAlpha: CGFloat = star.brightness == 0 ? 0.38 : 0.62
                let starLayer = makeSoftStarLayer(tone: star.tone, peakAlpha: peakAlpha)
                planeLayer.addSublayer(starLayer)
                return starLayer
            }

            layer?.addSublayer(planeLayer)
            staticLayers.append((planeLayer, stars, starLayers, depthIndex))
        }

        for star in StarfieldCatalog.twinklingStars.prefix(twinklingLimit) {
            let renderedSize = star.size * (compact ? 0.55 : 1)
            let softSize = renderedSize * (star.isSparkle ? 1.85 : 1.65)
            let starLayer = makeSoftStarLayer(
                tone: star.tone,
                peakAlpha: star.isSparkle ? 0.94 : 0.82
            )
            starLayer.bounds = CGRect(x: 0, y: 0, width: softSize, height: softSize)
            starLayer.opacity = 0
            starLayer.transform = CATransform3DMakeScale(0.15, 0.15, 1)
            layer?.addSublayer(starLayer)
            twinklingLayers.append((starLayer, star))
        }

        let configurations: [Configuration] = compact
            ? [
                Configuration(start: CGPoint(x: 0.51, y: 0.44), end: CGPoint(x: 1.05, y: -0.04),
                              duration: 9, delay: 1.3, curve: 0.04)
            ]
            : [
                Configuration(start: CGPoint(x: 0.51, y: 0.44), end: CGPoint(x: 1.10, y: -0.08),
                              duration: 10, delay: 1.2, curve: -0.06),
                Configuration(start: CGPoint(x: 0.48, y: 0.46), end: CGPoint(x: -0.10, y: 0.12),
                              duration: 14, delay: 4.8, curve: 0.08),
                Configuration(start: CGPoint(x: 0.52, y: 0.48), end: CGPoint(x: 1.08, y: 0.98),
                              duration: 18, delay: 8.5, curve: -0.05)
            ]

        for configuration in configurations {
            let cometLayer = StarRushCometLayer(compact: compact)
            layer?.addSublayer(cometLayer)
            shootingLayers.append((cometLayer, configuration))
        }
        needsLayout = true
    }

    private func installAnimations() {
        animationsInstalled = true
        let beginTime = CACurrentMediaTime()
        let fieldCenter = CGPoint(x: bounds.midX, y: bounds.height * 0.44)

        for item in staticLayers {
            let keyTimes: [NSNumber] = [0, 0.34, 0.62, 0.84, 1]

            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.keyTimes = keyTimes
            scale.values = [0.10, 0.18, 0.38, 0.90, 3.0]
            scale.calculationMode = .linear

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.keyTimes = [0, 0.12, 0.56, 0.88, 1]
            opacity.values = [0, 0.35, 0.82, 1, 0]
            opacity.calculationMode = .linear

            let duration = 7.0 + Double(item.depthIndex % 3) * 0.95
            let phase = Double(item.depthIndex) / Double(staticLayers.count)
            let group = CAAnimationGroup()
            group.animations = [scale, opacity]
            group.duration = duration
            group.beginTime = beginTime - duration * phase
            group.repeatCount = .infinity
            group.isRemovedOnCompletion = false
            item.layer.add(group, forKey: "depth-rush")

            for (star, starLayer) in zip(item.stars, item.starLayers) {
                let rhythm = Double((star.id * 37 + 11) % 100) / 100
                let phaseOffset = Double((star.id * 53 + 17) % 100) / 100
                let minimumOpacity = star.brightness == 0 ? 0.28 : 0.40
                let twinkle = CAKeyframeAnimation(keyPath: "opacity")
                twinkle.keyTimes = [0, 0.20, 0.46, 0.72, 1]
                twinkle.values = [
                    minimumOpacity,
                    1,
                    minimumOpacity * 0.72,
                    0.84,
                    minimumOpacity
                ]
                twinkle.duration = 2.1 + rhythm * 2.5
                twinkle.beginTime = beginTime - twinkle.duration * phaseOffset
                twinkle.repeatCount = .infinity
                twinkle.calculationMode = .cubic
                twinkle.isRemovedOnCompletion = false
                starLayer.add(twinkle, forKey: "soft-twinkle")
            }
        }

        let nearOvershoot = min(bounds.width, bounds.height) * (compact ? 0.08 : 0.12)
        let episodeCount = compact ? 6 : 8
        let episodeCountValue = Double(episodeCount)
        let positionLocalTimes: [Double] = [0, 0.34, 0.62, 0.84, 0.98, 1]
        let positionProgress: [CGFloat] = [0.02, 0.08, 0.28, 0.70, 1, 0.02]
        let opacityLocalTimes: [Double] = [
            0, 0.18, 0.30, 0.42, 0.54, 0.66, 0.76, 0.84, 0.92, 0.98, 1
        ]

        for item in twinklingLayers {
            var positionTimes: [NSNumber] = []
            var positionValues: [CGPoint] = []
            var opacityTimes: [NSNumber] = []
            var opacityValues: [Double] = []
            var transformTimes: [NSNumber] = []
            var transformValues: [NSValue] = []
            let finalScale: CGFloat = item.star.isSparkle ? 4.05 : 4.77

            for episode in 0..<episodeCount {
                let impactSeed = item.star.id * 97
                    + (item.star.id / 4) * 11
                    + episode * 53
                let target = perimeterTarget(
                    seed: impactSeed,
                    overshoot: nearOvershoot
                )
                let nearDiveVector = CGPoint(
                    x: target.x - fieldCenter.x,
                    y: target.y - fieldCenter.y
                )
                let angle = atan2(nearDiveVector.y, nearDiveVector.x)
                let normalizedTime: (Double) -> NSNumber = { localTime in
                    NSNumber(value: (Double(episode) + localTime) / episodeCountValue)
                }

                for (index, localTime) in positionLocalTimes.enumerated()
                    where episode == 0 || index > 0 {
                    positionTimes.append(normalizedTime(localTime))
                    positionValues.append(
                        point(
                            fieldCenter,
                            moving: nearDiveVector,
                            progress: positionProgress[index]
                        )
                    )
                }

                let episodeOpacityValues = [
                    0,
                    item.star.maximumOpacity * 0.22,
                    item.star.maximumOpacity * 0.08,
                    item.star.maximumOpacity * 0.48,
                    item.star.maximumOpacity * 0.18,
                    item.star.maximumOpacity * 0.72,
                    item.star.maximumOpacity * 0.38,
                    item.star.maximumOpacity,
                    item.star.maximumOpacity * 0.52,
                    0,
                    0
                ]
                for (index, localTime) in opacityLocalTimes.enumerated()
                    where episode == 0 || index > 0 {
                    opacityTimes.append(normalizedTime(localTime))
                    opacityValues.append(episodeOpacityValues[index])
                }

                let scales: [CGFloat] = [0.10, 0.20, 0.46, 1.10, finalScale, 0.10]
                let stretches: [CGFloat] = [1, 1, 1.05, 1.25, 1.80, 1]
                for (index, localTime) in positionLocalTimes.enumerated()
                    where episode == 0 || index > 0 {
                    var value = CATransform3DMakeRotation(angle, 0, 0, 1)
                    value = CATransform3DScale(
                        value,
                        scales[index] * stretches[index],
                        scales[index],
                        1
                    )
                    transformTimes.append(normalizedTime(localTime))
                    transformValues.append(NSValue(caTransform3D: value))
                }
            }

            let totalDuration = item.star.twinkleDuration * episodeCountValue

            let position = CAKeyframeAnimation(keyPath: "position")
            position.keyTimes = positionTimes
            position.values = positionValues
            position.duration = totalDuration
            position.calculationMode = .linear

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.keyTimes = opacityTimes
            opacity.values = opacityValues
            opacity.duration = totalDuration
            opacity.calculationMode = .linear

            let transform = CAKeyframeAnimation(keyPath: "transform")
            transform.keyTimes = transformTimes
            transform.values = transformValues
            transform.duration = totalDuration
            transform.calculationMode = .linear

            let phaseOffset = item.star.twinkleDelay / 7.4
            let group = CAAnimationGroup()
            group.animations = [position, opacity, transform]
            group.duration = totalDuration
            group.beginTime = beginTime - totalDuration * phaseOffset
            group.repeatCount = .infinity
            group.isRemovedOnCompletion = false
            item.layer.add(group, forKey: "near-rush")
        }

        for item in shootingLayers {
            let keyTimes: [NSNumber] = [0, 0.025, 0.065, 0.145, 1]
            let start = point(item.configuration.start)
            let end = point(item.configuration.end)
            let dx = end.x - start.x
            let dy = end.y - start.y
            let distance = max(1, hypot(dx, dy))
            let bend = min(bounds.width, bounds.height) * item.configuration.curve
            let perpendicular = CGPoint(x: -dy / distance, y: dx / distance)

            let position = CAKeyframeAnimation(keyPath: "position")
            position.keyTimes = keyTimes
            position.values = [
                start,
                CGPoint(
                    x: start.x + dx * 0.10 + perpendicular.x * bend * 0.55,
                    y: start.y + dy * 0.10 + perpendicular.y * bend * 0.55
                ),
                CGPoint(
                    x: start.x + dx * 0.43 + perpendicular.x * bend,
                    y: start.y + dy * 0.43 + perpendicular.y * bend
                ),
                end,
                end
            ]
            position.calculationMode = .cubic

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.keyTimes = keyTimes
            opacity.values = [0, 0.78, 1, 0, 0]

            let baseAngle = atan2(dy, dx)
            let transform = CAKeyframeAnimation(keyPath: "transform")
            transform.keyTimes = keyTimes
            let scales: [CGFloat] = [0.18, 0.34, 0.78, 1.65, 1.65]
            let angles: [CGFloat] = [
                baseAngle - item.configuration.curve * 1.4,
                baseAngle - item.configuration.curve * 0.7,
                baseAngle + item.configuration.curve * 0.25,
                baseAngle,
                baseAngle
            ]
            transform.values = zip(scales, angles).map { scale, angle in
                var value = CATransform3DMakeRotation(angle, 0, 0, 1)
                value = CATransform3DScale(value, scale, scale, 1)
                return NSValue(caTransform3D: value)
            }
            transform.calculationMode = .cubic

            let group = CAAnimationGroup()
            group.animations = [position, opacity, transform]
            group.duration = item.configuration.duration
            group.beginTime = beginTime + item.configuration.delay
            group.repeatCount = .infinity
            group.isRemovedOnCompletion = false
            item.layer.add(group, forKey: "comet-flight")
        }
    }
}

private struct StarfieldLayer: NSViewRepresentable {
    let compact: Bool

    func makeNSView(context: Context) -> StarfieldHostView {
        StarfieldHostView(compact: compact)
    }

    func updateNSView(_ nsView: StarfieldHostView, context: Context) {
        nsView.setCompact(compact)
    }

    static func dismantleNSView(_ nsView: StarfieldHostView, coordinator: ()) {
        nsView.stopAnimations()
    }
}

struct StarfieldBackground: View, Equatable {
    let compact: Bool

    init(compact: Bool = false) {
        self.compact = compact
    }

    static func == (lhs: StarfieldBackground, rhs: StarfieldBackground) -> Bool {
        lhs.compact == rhs.compact
    }

    var body: some View {
        ZStack {
            Color.black
            StarfieldLayer(compact: compact)
                .allowsHitTesting(false)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

private enum SnowflakeTextureStyle: Int {
    case powder
    case crystal
    case rosette
}

private struct SnowflakeSeed {
    let id: Int
    let depth: Int
    let x: CGFloat
    let size: CGFloat
    let drift: CGFloat
    let sway: CGFloat
    let duration: CFTimeInterval
    let phase: Double
    let opacity: Double
    let initialRotation: CGFloat
    let spinTurns: CGFloat
    let style: SnowflakeTextureStyle
    let tone: Int
    let variant: Int
}

private enum SnowfallCatalog {
    static let full = makeCatalog(counts: [34, 24, 12], seed: 0x534E_4F57)
    static let compact = makeCatalog(counts: [12, 8, 4], seed: 0x464C_414B_45)

    private static func makeCatalog(counts: [Int], seed: UInt64) -> [SnowflakeSeed] {
        var generator = StarSeedGenerator(seed: seed)
        var result: [SnowflakeSeed] = []

        for depth in 0..<3 {
            let count = counts[depth]
            for index in 0..<count {
                let styleRoll = generator.nextUnit()
                let style: SnowflakeTextureStyle
                switch depth {
                case 0:
                    style = styleRoll < 0.82 ? .powder : .crystal
                case 1:
                    style = styleRoll < 0.48 ? .powder : (styleRoll < 0.78 ? .crystal : .rosette)
                default:
                    style = styleRoll < 0.62 ? .powder : (styleRoll < 0.82 ? .crystal : .rosette)
                }

                let baseSize: CGFloat
                let sizeRange: CGFloat
                let baseDuration: Double
                let durationRange: Double
                let baseOpacity: Double
                let opacityRange: Double
                let swayRange: CGFloat
                let driftRange: CGFloat

                switch depth {
                case 0:
                    baseSize = 12
                    sizeRange = 18
                    baseDuration = 20
                    durationRange = 12
                    baseOpacity = 0.24
                    opacityRange = 0.28
                    swayRange = 0.030
                    driftRange = 0.045
                case 1:
                    baseSize = 27
                    sizeRange = 41
                    baseDuration = 13
                    durationRange = 9
                    baseOpacity = 0.42
                    opacityRange = 0.34
                    swayRange = 0.060
                    driftRange = 0.085
                default:
                    baseSize = 63
                    sizeRange = 99
                    baseDuration = 8.5
                    durationRange = 5.5
                    baseOpacity = 0.54
                    opacityRange = 0.34
                    swayRange = 0.105
                    driftRange = 0.145
                }

                let direction: CGFloat = generator.nextUnit() < 0.5 ? -1 : 1
                let spinDirection: CGFloat = generator.nextUnit() < 0.5 ? -1 : 1
                let spinBase: CGFloat = style == .powder ? 0.18 : 0.72
                let spinRange: CGFloat = style == .powder ? 0.52 : 1.58

                result.append(
                    SnowflakeSeed(
                        id: depth * 1_000 + index,
                        depth: depth,
                        x: 0.02 + CGFloat(generator.nextUnit()) * 0.96,
                        size: baseSize + CGFloat(generator.nextUnit()) * sizeRange,
                        drift: (0.018 + CGFloat(generator.nextUnit()) * driftRange) * direction,
                        sway: (0.35 + CGFloat(generator.nextUnit()) * 0.65) * swayRange,
                        duration: baseDuration + generator.nextUnit() * durationRange,
                        phase: generator.nextUnit(),
                        opacity: baseOpacity + generator.nextUnit() * opacityRange,
                        initialRotation: CGFloat(generator.nextUnit()) * .pi * 2,
                        spinTurns: (spinBase + CGFloat(generator.nextUnit()) * spinRange) * spinDirection,
                        style: style,
                        tone: Int(generator.nextUnit() * 3),
                        variant: Int(generator.nextUnit() * 3)
                    )
                )
            }
        }
        return result
    }
}

private enum SnowflakeTextureCache {
    private static var textures: [String: CGImage] = [:]
    private static let lock = NSLock()

    static func image(style: SnowflakeTextureStyle, tone: Int, variant: Int) -> CGImage? {
        let key = "\(style.rawValue)-\(tone)-\(variant)"
        lock.lock()
        defer { lock.unlock() }
        if let cached = textures[key] {
            return cached
        }

        let dimension = 192
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: dimension,
            height: dimension,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.clear(CGRect(x: 0, y: 0, width: dimension, height: dimension))
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.interpolationQuality = .high

        let color = snowColor(tone: tone)
        switch style {
        case .powder:
            drawPowder(
                in: context,
                colorSpace: colorSpace,
                color: color,
                variant: variant
            )
        case .crystal, .rosette:
            drawCrystal(
                in: context,
                colorSpace: colorSpace,
                color: color,
                style: style,
                variant: variant
            )
        }

        guard let image = context.makeImage() else {
            return nil
        }
        textures[key] = image
        return image
    }

    private static func snowColor(tone: Int) -> NSColor {
        switch tone {
        case 1:
            return NSColor(calibratedRed: 0.82, green: 0.92, blue: 1.0, alpha: 1)
        case 2:
            return NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.0, alpha: 1)
        default:
            return NSColor(calibratedWhite: 1.0, alpha: 1)
        }
    }

    private static func drawGlow(
        in context: CGContext,
        colorSpace: CGColorSpace,
        center: CGPoint,
        radius: CGFloat,
        color: NSColor,
        strength: CGFloat
    ) {
        let colors = [
            color.withAlphaComponent(strength).cgColor,
            color.withAlphaComponent(strength * 0.48).cgColor,
            color.withAlphaComponent(strength * 0.12).cgColor,
            NSColor.clear.cgColor
        ] as CFArray
        let locations: [CGFloat] = [0, 0.28, 0.66, 1]
        guard let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: colors,
            locations: locations
        ) else {
            return
        }
        context.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius,
            options: []
        )
    }

    private static func drawPowder(
        in context: CGContext,
        colorSpace: CGColorSpace,
        color: NSColor,
        variant: Int
    ) {
        let patterns: [[(CGFloat, CGFloat, CGFloat, CGFloat)]] = [
            [
                (96, 96, 72, 0.34), (72, 96, 43, 0.28), (117, 82, 39, 0.25),
                (108, 119, 36, 0.22), (82, 75, 31, 0.20), (126, 106, 27, 0.18)
            ],
            [
                (96, 96, 76, 0.32), (68, 87, 39, 0.25), (118, 109, 44, 0.27),
                (91, 123, 34, 0.21), (112, 70, 29, 0.18), (133, 91, 25, 0.17)
            ],
            [
                (96, 96, 70, 0.35), (76, 113, 45, 0.27), (116, 77, 41, 0.24),
                (128, 111, 31, 0.20), (82, 72, 28, 0.19), (58, 94, 24, 0.16)
            ]
        ]

        context.setBlendMode(.screen)
        for (x, y, radius, strength) in patterns[variant % patterns.count] {
            drawGlow(
                in: context,
                colorSpace: colorSpace,
                center: CGPoint(x: x, y: y),
                radius: radius,
                color: color,
                strength: strength
            )
        }
        drawGlow(
            in: context,
            colorSpace: colorSpace,
            center: CGPoint(x: 96, y: 96),
            radius: 28,
            color: color,
            strength: 0.68
        )
        context.setFillColor(color.withAlphaComponent(0.38).cgColor)
        context.fillEllipse(in: CGRect(x: 90, y: 90, width: 12, height: 12))
        context.setBlendMode(.normal)
    }

    private static func drawCrystal(
        in context: CGContext,
        colorSpace: CGColorSpace,
        color: NSColor,
        style: SnowflakeTextureStyle,
        variant: Int
    ) {
        let center = CGPoint(x: 96, y: 96)
        let isRosette = style == .rosette
        let armRadius: CGFloat = isRosette ? 61 : 69
        let branchFractions: [CGFloat] = isRosette ? [0.34, 0.52, 0.69] : [0.43, 0.64]
        let variantAngle = CGFloat(variant - 1) * 0.035

        drawGlow(
            in: context,
            colorSpace: colorSpace,
            center: center,
            radius: isRosette ? 82 : 88,
            color: color,
            strength: isRosette ? 0.16 : 0.13
        )

        for pass in 0..<2 {
            context.setStrokeColor(
                color.withAlphaComponent(pass == 0 ? 0.15 : 0.86).cgColor
            )
            context.setLineWidth(pass == 0 ? (isRosette ? 8.5 : 7.0) : (isRosette ? 2.6 : 2.1))
            context.setLineCap(.round)
            context.setLineJoin(.round)

            for arm in 0..<6 {
                context.saveGState()
                context.translateBy(x: center.x, y: center.y)
                context.rotate(by: CGFloat(arm) * .pi / 3 + variantAngle)

                let armPath = CGMutablePath()
                armPath.move(to: CGPoint(x: 0, y: 4))
                armPath.addLine(to: CGPoint(x: 0, y: armRadius))

                for (branchIndex, fraction) in branchFractions.enumerated() {
                    let branchY = armRadius * fraction
                    let baseLength: CGFloat = isRosette ? 15.5 : 14.0
                    let branchLength = baseLength
                        + CGFloat(branchIndex) * (isRosette ? 1.7 : 2.8)
                        + CGFloat(variant) * 1.2
                    let drop = branchLength * (isRosette ? 0.60 : 0.72)
                    armPath.move(to: CGPoint(x: 0, y: branchY))
                    armPath.addLine(to: CGPoint(x: branchLength, y: branchY - drop))
                    armPath.move(to: CGPoint(x: 0, y: branchY))
                    armPath.addLine(to: CGPoint(x: -branchLength, y: branchY - drop))
                }

                if isRosette {
                    let outerY = armRadius * 0.82
                    armPath.move(to: CGPoint(x: 0, y: outerY))
                    armPath.addLine(to: CGPoint(x: 11, y: outerY - 5))
                    armPath.move(to: CGPoint(x: 0, y: outerY))
                    armPath.addLine(to: CGPoint(x: -11, y: outerY - 5))
                }

                context.addPath(armPath)
                context.strokePath()
                context.restoreGState()
            }
        }

        let centerRadius: CGFloat = isRosette ? 14 : 10
        let centerPath = CGMutablePath()
        for index in 0..<6 {
            let angle = CGFloat(index) * .pi / 3 + .pi / 6
            let point = CGPoint(
                x: center.x + cos(angle) * centerRadius,
                y: center.y + sin(angle) * centerRadius
            )
            index == 0 ? centerPath.move(to: point) : centerPath.addLine(to: point)
        }
        centerPath.closeSubpath()
        context.setStrokeColor(color.withAlphaComponent(0.82).cgColor)
        context.setLineWidth(isRosette ? 2.6 : 2.0)
        context.addPath(centerPath)
        context.strokePath()

        drawGlow(
            in: context,
            colorSpace: colorSpace,
            center: center,
            radius: isRosette ? 18 : 14,
            color: color,
            strength: 0.54
        )
    }
}

private final class SnowfallHostView: NSView {
    private struct LayerItem {
        let layer: CALayer
        let seed: SnowflakeSeed
    }

    private var compact: Bool
    private let backdropLayer = CAGradientLayer()
    private let depthLayers = [CALayer(), CALayer(), CALayer()]
    private var flakeLayers: [LayerItem] = []
    private var animationsInstalled = false
    private var installedSize: CGSize = .zero

    override var isFlipped: Bool { true }

    init(compact: Bool) {
        self.compact = compact
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true

        backdropLayer.colors = [
            NSColor(calibratedRed: 0.006, green: 0.012, blue: 0.020, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.020, green: 0.034, blue: 0.046, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.060, green: 0.078, blue: 0.090, alpha: 1).cgColor
        ]
        backdropLayer.locations = [0, 0.58, 1]
        backdropLayer.startPoint = CGPoint(x: 0.5, y: 0)
        backdropLayer.endPoint = CGPoint(x: 0.5, y: 1)
        layer?.addSublayer(backdropLayer)

        for depthLayer in depthLayers {
            depthLayer.masksToBounds = false
            layer?.addSublayer(depthLayer)
        }
        rebuildLayers()
    }

    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        stopAnimations()
    }

    func setCompact(_ value: Bool) {
        guard compact != value else { return }
        compact = value
        rebuildLayers()
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0 else { return }

        let sizeChanged = abs(installedSize.width - bounds.width) > 0.5
            || abs(installedSize.height - bounds.height) > 0.5

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.frame = bounds
        for depthLayer in depthLayers {
            depthLayer.frame = bounds
        }
        for item in flakeLayers {
            let scale: CGFloat = compact ? 0.38 : 1
            let renderedSize = item.seed.size * scale
            item.layer.bounds = CGRect(
                x: 0,
                y: 0,
                width: renderedSize,
                height: renderedSize
            )
            item.layer.position = CGPoint(
                x: bounds.width * item.seed.x,
                y: -renderedSize
            )
        }
        CATransaction.commit()

        if sizeChanged {
            stopAnimations()
            installedSize = bounds.size
        }
        if !animationsInstalled {
            installAnimations()
        }
    }

    func stopAnimations() {
        backdropLayer.removeAllAnimations()
        for depthLayer in depthLayers {
            depthLayer.removeAllAnimations()
        }
        for item in flakeLayers {
            item.layer.removeAllAnimations()
        }
        animationsInstalled = false
    }

    private func rebuildLayers() {
        stopAnimations()
        for item in flakeLayers {
            item.layer.removeFromSuperlayer()
        }
        flakeLayers.removeAll(keepingCapacity: true)

        let flakes = compact ? SnowfallCatalog.compact : SnowfallCatalog.full
        for seed in flakes {
            let flakeLayer = CALayer()
            flakeLayer.contents = SnowflakeTextureCache.image(
                style: seed.style,
                tone: seed.tone,
                variant: seed.variant
            )
            flakeLayer.contentsGravity = .resizeAspect
            flakeLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
            flakeLayer.magnificationFilter = .linear
            flakeLayer.minificationFilter = .trilinear
            flakeLayer.allowsEdgeAntialiasing = true
            flakeLayer.opacity = 0
            depthLayers[seed.depth].addSublayer(flakeLayer)
            flakeLayers.append(LayerItem(layer: flakeLayer, seed: seed))
        }
        needsLayout = true
    }

    private func installAnimations() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        animationsInstalled = true
        let beginTime = layer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()
        let keyTimes: [NSNumber] = [0, 0.16, 0.34, 0.52, 0.70, 0.86, 1]
        let verticalProgress: [CGFloat] = [0, 0.16, 0.34, 0.52, 0.70, 0.86, 1]
        let swayPattern: [CGFloat] = [0, 0.62, -0.30, 0.76, -0.52, 0.35, 0]

        for item in flakeLayers {
            let seed = item.seed
            let renderedSize = seed.size * (compact ? 0.38 : 1)
            let margin = max(renderedSize * 1.35, compact ? 6 : 18)
            let startY = -margin
            let travel = bounds.height + margin * 2
            let baseX = bounds.width * seed.x
            let totalDrift = bounds.width * seed.drift
            let sway = bounds.width * seed.sway
            let swayDirection: CGFloat = seed.id % 2 == 0 ? 1 : -1

            let positions = zip(verticalProgress, swayPattern).map { progress, wave in
                let rawX = baseX + totalDrift * progress + sway * wave * swayDirection
                return CGPoint(
                    x: min(max(rawX, -margin), bounds.width + margin),
                    y: startY + travel * progress
                )
            }

            let duration = seed.duration * (compact ? 0.68 : 1)

            let position = CAKeyframeAnimation(keyPath: "position")
            position.keyTimes = keyTimes
            position.values = positions
            position.duration = duration
            position.calculationMode = .cubic
            position.timingFunctions = Array(
                repeating: CAMediaTimingFunction(name: .easeInEaseOut),
                count: keyTimes.count - 1
            )

            let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
            rotation.fromValue = seed.initialRotation
            rotation.toValue = seed.initialRotation + seed.spinTurns * .pi * 2
            rotation.duration = duration

            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.keyTimes = keyTimes
            scale.values = seed.style == .powder
                ? [0.88, 1.04, 0.94, 1.08, 0.96, 1.03, 0.90]
                : [0.96, 1.02, 0.98, 1.04, 0.97, 1.01, 0.96]
            scale.duration = duration
            scale.calculationMode = .cubic

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.keyTimes = [0, 0.05, 0.24, 0.52, 0.82, 0.95, 1]
            opacity.values = [
                0,
                seed.opacity * 0.86,
                seed.opacity,
                seed.opacity * 0.82,
                seed.opacity,
                seed.opacity * 0.68,
                0
            ]
            opacity.duration = duration
            opacity.calculationMode = .cubic

            let group = CAAnimationGroup()
            group.animations = [position, rotation, scale, opacity]
            group.duration = duration
            group.beginTime = beginTime - duration * seed.phase
            group.repeatCount = .infinity
            group.isRemovedOnCompletion = false
            item.layer.add(group, forKey: "snowfall")
        }
    }
}

private struct SnowfallLayer: NSViewRepresentable {
    let compact: Bool

    func makeNSView(context: Context) -> SnowfallHostView {
        SnowfallHostView(compact: compact)
    }

    func updateNSView(_ nsView: SnowfallHostView, context: Context) {
        nsView.setCompact(compact)
    }

    static func dismantleNSView(_ nsView: SnowfallHostView, coordinator: ()) {
        nsView.stopAnimations()
    }
}

struct SnowfallBackground: View, Equatable {
    let compact: Bool

    init(compact: Bool = false) {
        self.compact = compact
    }

    static func == (lhs: SnowfallBackground, rhs: SnowfallBackground) -> Bool {
        lhs.compact == rhs.compact
    }

    var body: some View {
        ZStack {
            Color(red: 0.006, green: 0.012, blue: 0.020)
            SnowfallLayer(compact: compact)
                .allowsHitTesting(false)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

private enum AutumnLeafStyle: Int {
    case maple
    case ginkgo
    case oval

    var aspectRatio: CGFloat {
        switch self {
        case .maple: return 1.02
        case .ginkgo: return 1.08
        case .oval: return 1.24
        }
    }
}

private struct AutumnLeafSeed {
    let id: Int
    let depth: Int
    let x: CGFloat
    let size: CGFloat
    let drift: CGFloat
    let sway: CGFloat
    let duration: CFTimeInterval
    let phase: Double
    let opacity: Double
    let initialRotation: CGFloat
    let spinTurns: CGFloat
    let style: AutumnLeafStyle
    let tone: Int
    let variant: Int
}

private enum FallingLeavesCatalog {
    static let full = makeCatalog(counts: [18, 14, 8], seed: 0x4C45_4146)
    static let compact = makeCatalog(counts: [7, 5, 3], seed: 0x4155_5455_4D4E)

    private static func makeCatalog(counts: [Int], seed: UInt64) -> [AutumnLeafSeed] {
        var generator = StarSeedGenerator(seed: seed)
        var result: [AutumnLeafSeed] = []

        for depth in 0..<3 {
            for index in 0..<counts[depth] {
                let styleRoll = generator.nextUnit()
                let style: AutumnLeafStyle
                if styleRoll < 0.38 {
                    style = .maple
                } else if styleRoll < 0.68 {
                    style = .ginkgo
                } else {
                    style = .oval
                }

                let baseSize: CGFloat
                let sizeRange: CGFloat
                let baseDuration: Double
                let durationRange: Double
                let baseOpacity: Double
                let opacityRange: Double
                let swayRange: CGFloat
                let driftRange: CGFloat

                switch depth {
                case 0:
                    baseSize = 22
                    sizeRange = 20
                    baseDuration = 20
                    durationRange = 11
                    baseOpacity = 0.34
                    opacityRange = 0.25
                    swayRange = 0.050
                    driftRange = 0.040
                case 1:
                    baseSize = 42
                    sizeRange = 38
                    baseDuration = 13
                    durationRange = 8
                    baseOpacity = 0.52
                    opacityRange = 0.30
                    swayRange = 0.090
                    driftRange = 0.070
                default:
                    baseSize = 82
                    sizeRange = 68
                    baseDuration = 8.5
                    durationRange = 5.5
                    baseOpacity = 0.64
                    opacityRange = 0.28
                    swayRange = 0.145
                    driftRange = 0.115
                }

                let direction: CGFloat = generator.nextUnit() < 0.5 ? -1 : 1
                let spinDirection: CGFloat = generator.nextUnit() < 0.5 ? -1 : 1
                result.append(
                    AutumnLeafSeed(
                        id: depth * 1_000 + index,
                        depth: depth,
                        x: 0.02 + CGFloat(generator.nextUnit()) * 0.96,
                        size: baseSize + CGFloat(generator.nextUnit()) * sizeRange,
                        drift: (0.012 + CGFloat(generator.nextUnit()) * driftRange) * direction,
                        sway: (0.45 + CGFloat(generator.nextUnit()) * 0.55) * swayRange,
                        duration: baseDuration + generator.nextUnit() * durationRange,
                        phase: generator.nextUnit(),
                        opacity: baseOpacity + generator.nextUnit() * opacityRange,
                        initialRotation: CGFloat(generator.nextUnit()) * .pi * 2,
                        spinTurns: (0.38 + CGFloat(generator.nextUnit()) * 1.12) * spinDirection,
                        style: style,
                        tone: Int(generator.nextUnit() * 4),
                        variant: Int(generator.nextUnit() * 3)
                    )
                )
            }
        }
        return result
    }
}

private enum AutumnLeafTextureCache {
    private struct Palette {
        let dark: NSColor
        let base: NSColor
        let light: NSColor
        let vein: NSColor
        let stem: NSColor
    }

    private static var textures: [String: CGImage] = [:]
    private static let lock = NSLock()

    static func image(style: AutumnLeafStyle, tone: Int, variant: Int) -> CGImage? {
        let key = "\(style.rawValue)-\(tone)-\(variant)"
        lock.lock()
        defer { lock.unlock() }
        if let cached = textures[key] {
            return cached
        }

        let dimension = 256
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: dimension,
            height: dimension,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.clear(CGRect(x: 0, y: 0, width: dimension, height: dimension))
        context.translateBy(x: 0, y: CGFloat(dimension))
        context.scaleBy(x: 1, y: -1)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.interpolationQuality = .high

        let palette = palette(for: tone)
        let path = leafPath(style: style, variant: variant)
        drawStem(in: context, style: style, variant: variant, palette: palette)

        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 2, height: 4),
            blur: 8,
            color: NSColor.black.withAlphaComponent(0.44).cgColor
        )
        context.addPath(path)
        context.setFillColor(palette.base.cgColor)
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(path)
        context.clip()

        let lowerTone = palette.base.blended(withFraction: 0.32, of: palette.dark)
            ?? palette.dark
        let gradientColors = [
            palette.dark.cgColor,
            palette.base.cgColor,
            palette.light.cgColor,
            lowerTone.cgColor
        ] as CFArray
        let gradientLocations: [CGFloat] = [0, 0.34, 0.68, 1]
        if let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: gradientColors,
            locations: gradientLocations
        ) {
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 44, y: 38),
                end: CGPoint(x: 218, y: 214),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        let highlightColors = [
            palette.light.withAlphaComponent(0.30).cgColor,
            palette.light.withAlphaComponent(0.08).cgColor,
            NSColor.clear.cgColor
        ] as CFArray
        if let highlight = CGGradient(
            colorsSpace: colorSpace,
            colors: highlightColors,
            locations: [0, 0.48, 1]
        ) {
            context.drawRadialGradient(
                highlight,
                startCenter: CGPoint(x: 102, y: 82),
                startRadius: 0,
                endCenter: CGPoint(x: 102, y: 82),
                endRadius: 108,
                options: []
            )
        }

        var generator = StarSeedGenerator(
            seed: UInt64(0xB0D1 + style.rawValue * 101 + tone * 37 + variant * 17)
        )
        for index in 0..<30 {
            let radius = 1.2 + CGFloat(generator.nextUnit()) * 5.2
            let center = CGPoint(
                x: 38 + CGFloat(generator.nextUnit()) * 180,
                y: 35 + CGFloat(generator.nextUnit()) * 165
            )
            let spotColor = index % 3 == 0 ? palette.light : palette.dark
            context.setFillColor(
                spotColor.withAlphaComponent(0.05 + CGFloat(generator.nextUnit()) * 0.15).cgColor
            )
            context.fillEllipse(
                in: CGRect(
                    x: center.x - radius,
                    y: center.y - radius * 0.72,
                    width: radius * 2,
                    height: radius * 1.44
                )
            )
        }
        context.restoreGState()

        drawVeins(
            in: context,
            style: style,
            variant: variant,
            color: palette.vein
        )

        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.addPath(path)
        context.setStrokeColor(palette.dark.withAlphaComponent(0.52).cgColor)
        context.setLineWidth(3.2)
        context.strokePath()
        context.addPath(path)
        context.setStrokeColor(palette.light.withAlphaComponent(0.22).cgColor)
        context.setLineWidth(1.0)
        context.strokePath()

        guard let image = context.makeImage() else {
            return nil
        }
        textures[key] = image
        return image
    }

    private static func palette(for tone: Int) -> Palette {
        switch tone {
        case 1:
            return Palette(
                dark: NSColor(calibratedRed: 0.25, green: 0.025, blue: 0.030, alpha: 1),
                base: NSColor(calibratedRed: 0.66, green: 0.095, blue: 0.055, alpha: 1),
                light: NSColor(calibratedRed: 0.94, green: 0.34, blue: 0.10, alpha: 1),
                vein: NSColor(calibratedRed: 0.27, green: 0.045, blue: 0.025, alpha: 1),
                stem: NSColor(calibratedRed: 0.24, green: 0.10, blue: 0.035, alpha: 1)
            )
        case 2:
            return Palette(
                dark: NSColor(calibratedRed: 0.34, green: 0.10, blue: 0.025, alpha: 1),
                base: NSColor(calibratedRed: 0.76, green: 0.29, blue: 0.055, alpha: 1),
                light: NSColor(calibratedRed: 0.98, green: 0.59, blue: 0.15, alpha: 1),
                vein: NSColor(calibratedRed: 0.31, green: 0.11, blue: 0.035, alpha: 1),
                stem: NSColor(calibratedRed: 0.28, green: 0.13, blue: 0.045, alpha: 1)
            )
        case 3:
            return Palette(
                dark: NSColor(calibratedRed: 0.16, green: 0.19, blue: 0.035, alpha: 1),
                base: NSColor(calibratedRed: 0.43, green: 0.43, blue: 0.065, alpha: 1),
                light: NSColor(calibratedRed: 0.78, green: 0.65, blue: 0.14, alpha: 1),
                vein: NSColor(calibratedRed: 0.20, green: 0.20, blue: 0.045, alpha: 1),
                stem: NSColor(calibratedRed: 0.24, green: 0.18, blue: 0.055, alpha: 1)
            )
        default:
            return Palette(
                dark: NSColor(calibratedRed: 0.40, green: 0.14, blue: 0.020, alpha: 1),
                base: NSColor(calibratedRed: 0.86, green: 0.44, blue: 0.045, alpha: 1),
                light: NSColor(calibratedRed: 1.00, green: 0.76, blue: 0.19, alpha: 1),
                vein: NSColor(calibratedRed: 0.34, green: 0.14, blue: 0.030, alpha: 1),
                stem: NSColor(calibratedRed: 0.30, green: 0.15, blue: 0.045, alpha: 1)
            )
        }
    }

    private static func leafPath(style: AutumnLeafStyle, variant: Int) -> CGPath {
        let path = CGMutablePath()
        let variation = CGFloat(variant - 1) * 3

        switch style {
        case .maple:
            path.move(to: CGPoint(x: 128, y: 18))
            path.addCurve(
                to: CGPoint(x: 112, y: 76),
                control1: CGPoint(x: 124, y: 38),
                control2: CGPoint(x: 117, y: 60)
            )
            path.addCurve(
                to: CGPoint(x: 64 + variation, y: 42),
                control1: CGPoint(x: 99, y: 65),
                control2: CGPoint(x: 81, y: 50)
            )
            path.addCurve(
                to: CGPoint(x: 78, y: 104),
                control1: CGPoint(x: 67, y: 64),
                control2: CGPoint(x: 74, y: 88)
            )
            path.addCurve(
                to: CGPoint(x: 30 + variation, y: 96),
                control1: CGPoint(x: 62, y: 103),
                control2: CGPoint(x: 45, y: 98)
            )
            path.addCurve(
                to: CGPoint(x: 82, y: 139),
                control1: CGPoint(x: 43, y: 111),
                control2: CGPoint(x: 64, y: 128)
            )
            path.addCurve(
                to: CGPoint(x: 65, y: 167 - variation),
                control1: CGPoint(x: 76, y: 150),
                control2: CGPoint(x: 70, y: 159)
            )
            path.addCurve(
                to: CGPoint(x: 109, y: 152),
                control1: CGPoint(x: 80, y: 164),
                control2: CGPoint(x: 95, y: 157)
            )
            path.addCurve(
                to: CGPoint(x: 128, y: 194),
                control1: CGPoint(x: 114, y: 169),
                control2: CGPoint(x: 122, y: 184)
            )
            path.addCurve(
                to: CGPoint(x: 147, y: 152),
                control1: CGPoint(x: 134, y: 184),
                control2: CGPoint(x: 142, y: 169)
            )
            path.addCurve(
                to: CGPoint(x: 191, y: 167 + variation),
                control1: CGPoint(x: 161, y: 157),
                control2: CGPoint(x: 176, y: 164)
            )
            path.addCurve(
                to: CGPoint(x: 174, y: 139),
                control1: CGPoint(x: 186, y: 159),
                control2: CGPoint(x: 180, y: 150)
            )
            path.addCurve(
                to: CGPoint(x: 226 - variation, y: 96),
                control1: CGPoint(x: 192, y: 128),
                control2: CGPoint(x: 213, y: 111)
            )
            path.addCurve(
                to: CGPoint(x: 178, y: 104),
                control1: CGPoint(x: 211, y: 98),
                control2: CGPoint(x: 194, y: 103)
            )
            path.addCurve(
                to: CGPoint(x: 192 - variation, y: 42),
                control1: CGPoint(x: 182, y: 88),
                control2: CGPoint(x: 189, y: 64)
            )
            path.addCurve(
                to: CGPoint(x: 144, y: 76),
                control1: CGPoint(x: 175, y: 50),
                control2: CGPoint(x: 157, y: 65)
            )
            path.closeSubpath()
        case .ginkgo:
            path.move(to: CGPoint(x: 128, y: 181))
            path.addCurve(
                to: CGPoint(x: 39 + variation, y: 112),
                control1: CGPoint(x: 103, y: 178),
                control2: CGPoint(x: 47, y: 158)
            )
            path.addCurve(
                to: CGPoint(x: 57, y: 66 + variation),
                control1: CGPoint(x: 34, y: 91),
                control2: CGPoint(x: 42, y: 76)
            )
            path.addCurve(
                to: CGPoint(x: 91, y: 47),
                control1: CGPoint(x: 68, y: 51),
                control2: CGPoint(x: 78, y: 46)
            )
            path.addCurve(
                to: CGPoint(x: 118, y: 67),
                control1: CGPoint(x: 105, y: 47),
                control2: CGPoint(x: 111, y: 59)
            )
            path.addLine(to: CGPoint(x: 128, y: 50 + variation))
            path.addLine(to: CGPoint(x: 139, y: 68))
            path.addCurve(
                to: CGPoint(x: 170, y: 47),
                control1: CGPoint(x: 148, y: 56),
                control2: CGPoint(x: 156, y: 47)
            )
            path.addCurve(
                to: CGPoint(x: 216, y: 84 + variation),
                control1: CGPoint(x: 190, y: 48),
                control2: CGPoint(x: 209, y: 64)
            )
            path.addCurve(
                to: CGPoint(x: 128, y: 181),
                control1: CGPoint(x: 229, y: 137),
                control2: CGPoint(x: 167, y: 177)
            )
            path.closeSubpath()
        case .oval:
            path.move(to: CGPoint(x: 128 + variation, y: 25))
            path.addCurve(
                to: CGPoint(x: 190, y: 106),
                control1: CGPoint(x: 166, y: 43),
                control2: CGPoint(x: 194, y: 72)
            )
            path.addCurve(
                to: CGPoint(x: 128, y: 205),
                control1: CGPoint(x: 191, y: 154),
                control2: CGPoint(x: 162, y: 190)
            )
            path.addCurve(
                to: CGPoint(x: 66, y: 106),
                control1: CGPoint(x: 91, y: 188),
                control2: CGPoint(x: 63, y: 151)
            )
            path.addCurve(
                to: CGPoint(x: 128 + variation, y: 25),
                control1: CGPoint(x: 65, y: 72),
                control2: CGPoint(x: 91, y: 42)
            )
            path.closeSubpath()
        }
        return path
    }

    private static func drawStem(
        in context: CGContext,
        style: AutumnLeafStyle,
        variant: Int,
        palette: Palette
    ) {
        let bodyY: CGFloat
        switch style {
        case .maple: bodyY = 178
        case .ginkgo: bodyY = 170
        case .oval: bodyY = 193
        }
        let endX = 130 + CGFloat(variant - 1) * 4
        let stemPath = CGMutablePath()
        stemPath.move(to: CGPoint(x: 128, y: bodyY))
        stemPath.addCurve(
            to: CGPoint(x: endX, y: 232),
            control1: CGPoint(x: 124, y: 198),
            control2: CGPoint(x: endX + 4, y: 216)
        )
        context.setLineCap(.round)
        context.addPath(stemPath)
        context.setStrokeColor(NSColor.black.withAlphaComponent(0.28).cgColor)
        context.setLineWidth(8)
        context.strokePath()
        context.addPath(stemPath)
        context.setStrokeColor(palette.stem.cgColor)
        context.setLineWidth(4.2)
        context.strokePath()
    }

    private static func drawVeins(
        in context: CGContext,
        style: AutumnLeafStyle,
        variant: Int,
        color: NSColor
    ) {
        let path = CGMutablePath()
        switch style {
        case .maple:
            path.move(to: CGPoint(x: 128, y: 181))
            path.addLine(to: CGPoint(x: 128, y: 37))
            let branches: [(CGPoint, CGPoint)] = [
                (CGPoint(x: 128, y: 130), CGPoint(x: 67, y: 48)),
                (CGPoint(x: 128, y: 130), CGPoint(x: 189, y: 48)),
                (CGPoint(x: 128, y: 145), CGPoint(x: 36, y: 98)),
                (CGPoint(x: 128, y: 145), CGPoint(x: 220, y: 98)),
                (CGPoint(x: 128, y: 160), CGPoint(x: 72, y: 160)),
                (CGPoint(x: 128, y: 160), CGPoint(x: 184, y: 160))
            ]
            for branch in branches {
                path.move(to: branch.0)
                path.addLine(to: branch.1)
            }
        case .ginkgo:
            let base = CGPoint(x: 128, y: 174)
            let endpoints: [CGPoint] = [
                CGPoint(x: 53, y: 105),
                CGPoint(x: 70, y: 73),
                CGPoint(x: 94, y: 55),
                CGPoint(x: 119, y: 70),
                CGPoint(x: 139, y: 71),
                CGPoint(x: 169, y: 55),
                CGPoint(x: 198, y: 80),
                CGPoint(x: 214, y: 111)
            ]
            for endpoint in endpoints {
                path.move(to: base)
                path.addCurve(
                    to: endpoint,
                    control1: CGPoint(x: 128, y: 132),
                    control2: CGPoint(x: endpoint.x, y: endpoint.y + 28)
                )
            }
        case .oval:
            path.move(to: CGPoint(x: 128, y: 197))
            path.addLine(to: CGPoint(x: 128 + CGFloat(variant - 1), y: 35))
            for y in stride(from: CGFloat(68), through: CGFloat(172), by: 22) {
                let spread = 48 - abs(y - 118) * 0.16
                path.move(to: CGPoint(x: 128, y: y + 12))
                path.addLine(to: CGPoint(x: 128 - spread, y: y))
                path.move(to: CGPoint(x: 128, y: y + 12))
                path.addLine(to: CGPoint(x: 128 + spread, y: y))
            }
        }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(path)
        context.setStrokeColor(color.withAlphaComponent(0.48).cgColor)
        context.setLineWidth(2.2)
        context.strokePath()
        context.addPath(path)
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.10).cgColor)
        context.setLineWidth(0.8)
        context.strokePath()
    }
}

private final class FallingLeavesHostView: NSView {
    private struct LayerItem {
        let layer: CALayer
        let seed: AutumnLeafSeed
    }

    private var compact: Bool
    private let backdropLayer = CAGradientLayer()
    private let depthLayers = [CALayer(), CALayer(), CALayer()]
    private var leafLayers: [LayerItem] = []
    private var animationsInstalled = false
    private var installedSize: CGSize = .zero

    override var isFlipped: Bool { true }

    init(compact: Bool) {
        self.compact = compact
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true

        backdropLayer.colors = [
            NSColor(calibratedRed: 0.008, green: 0.018, blue: 0.017, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.035, green: 0.058, blue: 0.049, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.105, green: 0.075, blue: 0.035, alpha: 1).cgColor
        ]
        backdropLayer.locations = [0, 0.62, 1]
        backdropLayer.startPoint = CGPoint(x: 0.5, y: 0)
        backdropLayer.endPoint = CGPoint(x: 0.5, y: 1)
        layer?.addSublayer(backdropLayer)

        for depthLayer in depthLayers {
            depthLayer.masksToBounds = false
            layer?.addSublayer(depthLayer)
        }
        rebuildLayers()
    }

    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        stopAnimations()
    }

    func setCompact(_ value: Bool) {
        guard compact != value else { return }
        compact = value
        rebuildLayers()
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0 else { return }

        let sizeChanged = abs(installedSize.width - bounds.width) > 0.5
            || abs(installedSize.height - bounds.height) > 0.5

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.frame = bounds
        for depthLayer in depthLayers {
            depthLayer.frame = bounds
        }
        for item in leafLayers {
            let renderedWidth = item.seed.size * (compact ? 0.44 : 1)
            let renderedHeight = renderedWidth * item.seed.style.aspectRatio
            item.layer.bounds = CGRect(
                x: 0,
                y: 0,
                width: renderedWidth,
                height: renderedHeight
            )
            item.layer.position = CGPoint(
                x: bounds.width * item.seed.x,
                y: -renderedHeight
            )
        }
        CATransaction.commit()

        if sizeChanged {
            stopAnimations()
            installedSize = bounds.size
        }
        if !animationsInstalled {
            installAnimations()
        }
    }

    func stopAnimations() {
        backdropLayer.removeAllAnimations()
        for depthLayer in depthLayers {
            depthLayer.removeAllAnimations()
        }
        for item in leafLayers {
            item.layer.removeAllAnimations()
        }
        animationsInstalled = false
    }

    private func rebuildLayers() {
        stopAnimations()
        for item in leafLayers {
            item.layer.removeFromSuperlayer()
        }
        leafLayers.removeAll(keepingCapacity: true)

        let leaves = compact ? FallingLeavesCatalog.compact : FallingLeavesCatalog.full
        for seed in leaves {
            let leafLayer = CALayer()
            leafLayer.contents = AutumnLeafTextureCache.image(
                style: seed.style,
                tone: seed.tone,
                variant: seed.variant
            )
            leafLayer.contentsGravity = .resizeAspect
            leafLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
            leafLayer.magnificationFilter = .linear
            leafLayer.minificationFilter = .trilinear
            leafLayer.allowsEdgeAntialiasing = true
            leafLayer.opacity = 0
            depthLayers[seed.depth].addSublayer(leafLayer)
            leafLayers.append(LayerItem(layer: leafLayer, seed: seed))
        }
        needsLayout = true
    }

    private func installAnimations() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        animationsInstalled = true
        let beginTime = layer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()
        let keyTimes: [NSNumber] = [0, 0.12, 0.26, 0.40, 0.55, 0.69, 0.82, 0.93, 1]
        let progress: [CGFloat] = [0, 0.12, 0.26, 0.40, 0.55, 0.69, 0.82, 0.93, 1]
        let swayPattern: [CGFloat] = [0, 0.72, -0.18, 0.86, -0.58, 0.52, -0.74, 0.24, 0]
        let rotationWobble: [CGFloat] = [0, 1, -0.42, 0.78, -0.66, 0.44, -0.32, 0.16, 0]

        for item in leafLayers {
            let seed = item.seed
            let renderedWidth = seed.size * (compact ? 0.44 : 1)
            let renderedHeight = renderedWidth * seed.style.aspectRatio
            let margin = max(renderedHeight * 1.2, compact ? 10 : 24)
            let startY = -margin
            let travel = bounds.height + margin * 2
            let baseX = bounds.width * seed.x
            let totalDrift = bounds.width * seed.drift
            let sway = bounds.width * seed.sway
            let swayDirection: CGFloat = seed.id % 2 == 0 ? 1 : -1

            let positions = zip(progress, swayPattern).map { value, wave in
                let rawX = baseX + totalDrift * value + sway * wave * swayDirection
                return CGPoint(
                    x: min(max(rawX, -margin), bounds.width + margin),
                    y: startY + travel * value
                )
            }
            let duration = seed.duration * (compact ? 0.72 : 1)

            let position = CAKeyframeAnimation(keyPath: "position")
            position.keyTimes = keyTimes
            position.values = positions
            position.duration = duration
            position.calculationMode = .cubic
            position.timingFunctions = Array(
                repeating: CAMediaTimingFunction(name: .easeInEaseOut),
                count: keyTimes.count - 1
            )

            let totalRotation = seed.spinTurns * .pi * 2
            let wobbleDirection: CGFloat = seed.spinTurns >= 0 ? 0.38 : -0.38
            let rotationValues = zip(progress, rotationWobble).map { value, wobble in
                seed.initialRotation + totalRotation * value + wobbleDirection * wobble
            }
            let rotation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            rotation.keyTimes = keyTimes
            rotation.values = rotationValues
            rotation.duration = duration
            rotation.calculationMode = .cubic

            let flip = CAKeyframeAnimation(keyPath: "transform.scale.x")
            flip.keyTimes = keyTimes
            flip.values = seed.id % 2 == 0
                ? [1.0, 0.22, 0.86, 0.34, 1.0, 0.18, 0.78, 0.42, 1.0]
                : [1.0, 0.58, 0.16, 0.82, 0.30, 1.0, 0.22, 0.72, 1.0]
            flip.duration = duration
            flip.calculationMode = .cubic

            let lift = CAKeyframeAnimation(keyPath: "transform.scale.y")
            lift.keyTimes = keyTimes
            lift.values = [0.96, 1.05, 0.92, 1.04, 0.95, 1.07, 0.93, 1.02, 0.96]
            lift.duration = duration
            lift.calculationMode = .cubic

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.keyTimes = keyTimes
            opacity.values = [
                0,
                seed.opacity,
                seed.opacity * 0.72,
                seed.opacity,
                seed.opacity * 0.78,
                seed.opacity,
                seed.opacity * 0.70,
                seed.opacity * 0.88,
                0
            ]
            opacity.duration = duration
            opacity.calculationMode = .cubic

            let group = CAAnimationGroup()
            group.animations = [position, rotation, flip, lift, opacity]
            group.duration = duration
            group.beginTime = beginTime - duration * seed.phase
            group.repeatCount = .infinity
            group.isRemovedOnCompletion = false
            item.layer.add(group, forKey: "falling-leaf")
        }
    }
}

private struct FallingLeavesLayer: NSViewRepresentable {
    let compact: Bool

    func makeNSView(context: Context) -> FallingLeavesHostView {
        FallingLeavesHostView(compact: compact)
    }

    func updateNSView(_ nsView: FallingLeavesHostView, context: Context) {
        nsView.setCompact(compact)
    }

    static func dismantleNSView(_ nsView: FallingLeavesHostView, coordinator: ()) {
        nsView.stopAnimations()
    }
}

struct FallingLeavesBackground: View, Equatable {
    let compact: Bool

    init(compact: Bool = false) {
        self.compact = compact
    }

    static func == (lhs: FallingLeavesBackground, rhs: FallingLeavesBackground) -> Bool {
        lhs.compact == rhs.compact
    }

    var body: some View {
        ZStack {
            Color(red: 0.008, green: 0.018, blue: 0.017)
            FallingLeavesLayer(compact: compact)
                .allowsHitTesting(false)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// 动力学排版模式中每行的布局参数
struct KTLineItem: Identifiable {
    let id: Int  // 行索引作为唯一标识
    var idx: Int
    var scale: CGFloat
    var opacity: Double
    var posX: CGFloat
    var posY: CGFloat
    var fontSize: CGFloat
    var rotation: Double
}

struct LyricsProjectionView: View {
    @EnvironmentObject var appState: AppState

    var compactBackgroundEffects = false
    var usesA60Layout = false
    var layoutScale: CGFloat = 1
    var a60TextWidth: CGFloat?

    // 律动动画状态
    @State private var pulseScale: CGFloat = 1.0
    @State private var wavePhase: Double = 0
    @State private var randomSizeVersion: Int = 0
    // 随机大小律动动画
    @State private var randomSizeLineScale: CGFloat = 0.3       // 整句进场缩放
    @State private var randomSizeLineOpacity: Double = 0        // 整句进场透明度
    @State private var randomSizeLineBlur: CGFloat = 12         // 整句进场模糊
    @State private var randomSizeEntryDone: Bool = false        // 进场动画完成
    @State private var randomSizeExitIdx: Int = -1              // 正在退场的行索引
    @State private var randomSizeExitOpacity: Double = 1.0      // 退场透明度
    @State private var randomSizeExitOffset: CGFloat = 0        // 退场滑出偏移
    @State private var randomSizeExitActive: Bool = false       // 是否正在退场
    @State private var randomSizePreExitStarted: Bool = false  // 是否已触发预退场（lineProgress驱动）
    @State private var randomSizeLineDuration: Double = 3.0    // 当前行时长（秒）
    @State private var randomSizeBreathe: Bool = false         // 放大字呼吸动画开关
    @State private var randomSizeBigScale: CGFloat = 1.0       // 放大字缩放（退场时缩回1.0→shrinkRatio）

    // MARK: 动感金句（kineticGold）状态
    @State private var kgVersion: Int = 0
    @State private var kgReveal: CGFloat = 0          // 金色扫光揭示进度 0→1.15（左→右）
    @State private var kgEntryScale: CGFloat = 0.9    // 进场缩放
    @State private var kgEntryOpacity: Double = 0     // 进场透明度
    @State private var kgExitIdx: Int = -1            // 正在淡出的上一行
    @State private var kgExitOpacity: Double = 0      // 上一行淡出透明度
    @State private var kgBreathe: Bool = false        // 关键大字呼吸
    @State private var kgOffX: CGFloat = 0            // 进场水平位移（滑入/甩入）
    @State private var kgOffY: CGFloat = 0            // 进场垂直位移
    @State private var kgBlur: CGFloat = 0            // 进场运动模糊
    @State private var kgRot: Double = 0             // 进场旋转（斜甩）
    @State private var kgBigPop: CGFloat = 1          // 关键大字弹性过冲

    // MARK: 霓虹脉冲（neonPulse）状态
    @State private var npVersion: Int = 0
    @State private var npScale: CGFloat = 1
    @State private var npOpacity: Double = 1
    @State private var npRing: CGFloat = 1            // 装饰光圈弹出
    @State private var npBreathe: Bool = false
    @State private var npExitIdx: Int = -1
    @State private var npExitOpacity: Double = 0
    @State private var npSpin: Double = 0             // 持续旋转（装饰圈）
    @State private var npFloat: CGFloat = 0           // 持续上下浮动
    @State private var npBlur: CGFloat = 0            // 入场运动模糊（一瞬，快速消除）
    @State private var npOffX: CGFloat = 0            // 入场侧向甩入位移
    @State private var npFlip: Double = 0            // 进场 3D 翻转角度
    @State private var npExitFlip: Double = 0        // 出场 3D 翻转角度
    @State private var npOffY: CGFloat = 0           // 进场纵向滑入
    @State private var npExitOffX: CGFloat = 0       // 出场横向滑出
    @State private var npExitOffY: CGFloat = 0       // 出场纵向滑出

    // 动力学排版动画状态
    @State private var ktVersion: Int = 0
    @State private var ktVisibleLines: [KTLineItem] = []
    @State private var ktCurrentScale: CGFloat = 0.01
    @State private var ktCurrentOpacity: Double = 0
    @State private var ktCurrentOffsetX: CGFloat = 0
    @State private var ktCurrentOffsetY: CGFloat = 0
    @State private var ktCurrentRotation: Double = 0            // Z轴入场旋转角度
    @State private var ktTargetPosX: CGFloat = 0.5              // 当前行落点X
    @State private var ktTargetPosY: CGFloat = 0.45             // 当前行落点Y
    @State private var ktPrevPosX: CGFloat = 0.5                // 上一行的落点X（退场起始）
    @State private var ktPrevPosY: CGFloat = 0.45               // 上一行的落点Y（退场起始）
    @State private var ktCurrentBlur: CGFloat = 0               // 入场运动模糊
    @State private var ktPulseScale: CGFloat = 1.0              // 落地脉冲缩放
    @State private var ktExitingIdx: Int = -1                   // 正在退场的行索引
    @State private var ktExitScale: CGFloat = 0
    @State private var ktExitOpacity: Double = 0
    @State private var ktExitOffsetX: CGFloat = 0
    @State private var ktExitOffsetY: CGFloat = 0
    @State private var ktExitBlur: CGFloat = 0                  // 退场运动模糊
    @State private var ktExitRotation: Double = 0               // Z轴退场旋转角度

    // 民谣棠灼哥力作动画状态
    @State private var tzVersion: Int = 0
    @State private var tzCharScales: [CGFloat] = []             // 每个字符的缩放
    @State private var tzCharOpacities: [Double] = []           // 每个字符的透明度
    @State private var tzCharOffsetXs: [CGFloat] = []           // 每个字符的X偏移（退场散落）
    @State private var tzCharOffsetYs: [CGFloat] = []           // 每个字符的Y偏移（弹跳/退场）
    @State private var tzCharRotations: [Double] = []           // 每个字符的微旋转
    @State private var tzLineOpacity: Double = 1.0              // 整行淡出
    @State private var tzLineScale: CGFloat = 1.0               // 整行缩放
    // 退场行状态
    @State private var tzExitChars: [Character] = []            // 退场行的字符
    @State private var tzExitLineIndex: Int = -1                // 退场行索引
    @State private var tzExitScales: [CGFloat] = []
    @State private var tzExitOpacities: [Double] = []
    @State private var tzExitOffsetXs: [CGFloat] = []
    @State private var tzExitOffsetYs: [CGFloat] = []
    @State private var tzExitRotations: [Double] = []
    @State private var tzExitVisible: Bool = false

    // ═══ 可取消的动画工作项（防止长时间运行后闭包堆积导致卡顿）═══
    @State private var pendingWorkItems: [DispatchWorkItem] = []

    // ═══ 定期视图身份刷新（每10分钟强制重建视图树，flush SwiftUI内部累积的动画追踪状态）═══
    // 这是解决长时间运行后卡顿的核心机制：SwiftUI内部对每个 withAnimation 调用维护追踪记录，
    // 即使动画已完成，这些记录也不会被清理。4小时×每行60个动画事务 = 数十万条累积记录。
    // 通过改变 .id()，SwiftUI 销毁旧视图树并创建新的，彻底释放所有累积状态。
    @State private var viewRefreshToken: Int = 0
    @State private var refreshTimer: Timer?

    var body: some View {
        ZStack {
            projectionBackground

            // 待机图片 / 歌词层
            if appState.shouldShowStandby {
                standbyImageView
            } else if appState.lyrics.isEmpty {
                waitingView
            } else {
                lyricsContentView
                    // 切换动画模式 或 定期刷新token变化 时强制重建视图树
                    // 重建会彻底清除SwiftUI内部累积的动画追踪状态，防止长时间运行后卡顿
                    .id("lyrics_\(activeLyricsAnimationKey)_\(Int((layoutScale * 1000).rounded()))_\(viewRefreshToken)")
                    // ★ 将歌词视图树预渲染为Metal纹理，避免每帧对数十个子视图逐一合成
                    .drawingGroup()
            }
        }
        .ignoresSafeArea()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            startViewRefreshTimer()
        }
        .onDisappear {
            cancelAllPendingWork()
            refreshTimer?.invalidate()
            refreshTimer = nil
        }
        // 动画模式切换时重置所有动画状态（配合 .id() 强制重建）
        .onChange(of: appState.style.animationStyle) { _ in
            resetAllAnimationStates()
        }
        .onChange(of: appState.style.a60AnimationStyle) { _ in
            resetAllAnimationStates()
        }
    }

    // MARK: - 背景层
    @ViewBuilder
    private var projectionBackground: some View {
        if appState.style.backgroundMode == .animation,
           !appState.shouldShowStandby,
           !appState.lyrics.isEmpty {
            switch appState.effectiveBackgroundAnimation {
            case .starrySky:
                StarfieldBackground(compact: compactBackgroundEffects)
                    .equatable()
                    .ignoresSafeArea()
            case .snowfall:
                SnowfallBackground(compact: compactBackgroundEffects)
                    .equatable()
                    .ignoresSafeArea()
            case .fallingLeaves:
                FallingLeavesBackground(compact: compactBackgroundEffects)
                    .equatable()
                    .ignoresSafeArea()
            case .random:
                StarfieldBackground(compact: compactBackgroundEffects)
                    .equatable()
                    .ignoresSafeArea()
            }
        } else {
            appState.style.backgroundColor.color
                .opacity(appState.style.backgroundOpacity)
                .ignoresSafeArea()
        }
    }

    // MARK: - 待机图片
    private var standbyImageView: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            let paths = appState.activeStandbyImagePaths
            if appState.currentStandbyIndex < paths.count {
                let path = paths[appState.currentStandbyIndex]
                if let nsImage = StandbyImageCache.shared.image(forPath: path) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                        .id("standby_\(appState.currentStandbyIndex)")
                        .animation(.easeInOut(duration: 1.0), value: appState.currentStandbyIndex)
                }
            }
        }
    }

    // MARK: - 等待状态
    @ViewBuilder
    private var waitingView: some View {
        if usesA60Layout {
            HStack(spacing: 8) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 22))
                    .foregroundColor(.white.opacity(0.2))
                Text(appState.isPhoneConnected ? "等待歌词..." : "等待歌词 · 请连接手机")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundColor(.white.opacity(0.34))
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
            }
            .padding(.horizontal, 10)
        } else {
            VStack(spacing: 16) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 60))
                    .foregroundColor(.white.opacity(0.3))
                Text("等待歌词...")
                    .font(.system(size: 28, weight: .light))
                    .foregroundColor(.white.opacity(0.3))
                if !appState.isPhoneConnected {
                    Text("请连接手机")
                        .font(.system(size: 18))
                        .foregroundColor(.white.opacity(0.2))
                }
            }
        }
    }

    private var activeLyricsAnimationKey: String {
        if usesA60Layout {
            return "a60_\(appState.style.a60AnimationStyle.rawValue)"
        }
        return appState.style.effectiveLyricsAnimationStyle.rawValue
    }

    private var projectedLyricsStyle: LyricsStyle {
        guard usesA60Layout else { return appState.style }

        var style = appState.style
        let scale = max(0.01, min(1, layoutScale))
        style.fontSize *= scale
        style.lineSpacing *= scale
        style.padding *= scale
        style.alignment = .center
        return style
    }

    // MARK: - 歌词内容
    @ViewBuilder
    private var lyricsContentView: some View {
        let style = projectedLyricsStyle
        let currentIdx = appState.currentLineIndex

        if usesA60Layout {
            a60LyricsView(style: style, currentIdx: currentIdx)
        } else {
            switch style.effectiveLyricsAnimationStyle {
            case .none:
                staticLyricsView(style: style, currentIdx: currentIdx)
            case .scale:
                scaleLyricsView(style: style, currentIdx: currentIdx)
            case .karaoke:
                karaokeLyricsView(style: style, currentIdx: currentIdx)
            case .wave:
                waveLyricsView(style: style, currentIdx: currentIdx)
            case .pulse:
                pulseLyricsView(style: style, currentIdx: currentIdx)
            case .float3D:
                float3DLyricsView(style: style, currentIdx: currentIdx)
            case .randomSize:
                randomSizeLyricsView(style: style, currentIdx: currentIdx)
            case .kineticGold:
                kineticGoldLyricsView(style: style, currentIdx: currentIdx)
            case .neonPulse:
                neonPulseLyricsView(style: style, currentIdx: currentIdx)
            case .kineticTypo:
                kineticTypoLyricsView(style: style, currentIdx: currentIdx)
            case .tangzhuo:
                tangzhuoLyricsView(style: style, currentIdx: currentIdx)
            case .starrySky:
                tangzhuoLyricsView(style: style, currentIdx: currentIdx)
            }
        }
    }

    // MARK: - A60 专用模式：固定字号，只做位移和透明度动画
    private func a60LyricsView(style: LyricsStyle, currentIdx: Int) -> some View {
        GeometryReader { geometry in
            let horizontalPadding = max(4, style.padding)
            let textViewportWidth = min(
                geometry.size.width,
                a60TextWidth ?? geometry.size.width
            )
            let availableTextWidth = max(
                1,
                textViewportWidth - horizontalPadding * 2
            )
            let hasTranslation = style.showTranslation
                && currentIdx >= 0
                && currentIdx < appState.lyrics.count
                && !(appState.lyrics[currentIdx].translation?.isEmpty ?? true)
            let heightLimitedFontSize = max(
                8,
                min(
                    style.fontSize,
                    geometry.size.height * (hasTranslation ? 0.40 : 0.62)
                )
            )

            ZStack {
                if currentIdx >= 0 && currentIdx < appState.lyrics.count {
                    let line = appState.lyrics[currentIdx]

                    VStack(spacing: max(2, style.lineSpacing * 0.45)) {
                        a60Text(
                            line.text,
                            style: style,
                            baseFontSize: heightLimitedFontSize,
                            fontScale: 1,
                            opacity: 1,
                            maxWidth: availableTextWidth
                        )

                        if style.showTranslation,
                           let translation = line.translation,
                           !translation.isEmpty {
                            a60Text(
                                translation,
                                style: style,
                                baseFontSize: heightLimitedFontSize,
                                fontScale: 0.55,
                                opacity: 0.72,
                                maxWidth: availableTextWidth
                            )
                        }
                    }
                    .frame(
                        width: geometry.size.width,
                        height: geometry.size.height,
                        alignment: .center
                    )
                    .id("a60_line_\(currentIdx)")
                    .transition(a60LineTransition)
                }
            }
            .frame(
                width: geometry.size.width,
                height: geometry.size.height,
                alignment: .center
            )
            .clipped()
            .animation(a60LineAnimation, value: currentIdx)
        }
    }

    private func a60Text(
        _ text: String,
        style: LyricsStyle,
        baseFontSize: CGFloat,
        fontScale: CGFloat,
        opacity: Double,
        maxWidth: CGFloat
    ) -> some View {
        Text(text)
            .font(.custom(style.fontName, size: baseFontSize * fontScale))
            .fontWeight(style.fontWeight.swiftUI)
            .foregroundColor(style.currentLineColor.color.opacity(opacity))
            .shadow(
                color: style.currentLineGlow
                    ? style.currentLineColor.color.opacity(0.72 * opacity)
                    : .clear,
                radius: max(1, 8 * layoutScale)
            )
            .lineLimit(1)
            .minimumScaleFactor(0.2)
            .allowsTightening(true)
            .multilineTextAlignment(.center)
            .frame(width: maxWidth, alignment: .center)
    }

    private var a60LineTransition: AnyTransition {
        switch appState.style.a60AnimationStyle {
        case .none:
            return .identity
        case .fade:
            return .opacity
        case .horizontalSlide:
            return .asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity)
            )
        case .verticalSlide:
            return .asymmetric(
                insertion: .move(edge: .bottom).combined(with: .opacity),
                removal: .move(edge: .top).combined(with: .opacity)
            )
        }
    }

    private var a60LineAnimation: Animation? {
        guard appState.style.a60AnimationStyle != .none else { return nil }
        let duration = max(0.18, 0.95 - appState.style.a60AnimationSpeed * 0.65)
        return .easeInOut(duration: duration)
    }

    // MARK: - 静态模式：只显示当前行，居中
    private func staticLyricsView(style: LyricsStyle, currentIdx: Int) -> some View {
        VStack(spacing: style.lineSpacing) {
            if currentIdx >= 0 && currentIdx < appState.lyrics.count {
                let line = appState.lyrics[currentIdx]
                styledText(line.text, style: style, state: .current)
                if style.showTranslation, let trans = line.translation, !trans.isEmpty {
                    styledText(trans, style: style, state: .current, isTranslation: true)
                }
            }
        }
        .padding(.horizontal, style.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 缩放高亮模式
    private func scaleLyricsView(style: LyricsStyle, currentIdx: Int) -> some View {
        VStack(alignment: style.alignment.horizontal, spacing: style.lineSpacing) {
            ForEach(visibleLines(currentIdx: currentIdx, count: style.visibleLineCount), id: \.element.id) { index, line in
                let state = lineState(index: index, currentIdx: currentIdx)
                let scale: CGFloat = state == .current ? 1.15 : 0.85
                VStack(spacing: 4) {
                    styledText(line.text, style: style, state: state)
                    if style.showTranslation, let trans = line.translation, !trans.isEmpty {
                        styledText(trans, style: style, state: state, isTranslation: true)
                    }
                }
                .scaleEffect(scale)
                .transition(.identity)  // 防止行进出时的默认opacity过渡导致重叠
                .animation(.spring(response: style.animationSpeed, dampingFraction: 0.7), value: currentIdx)
            }
        }
        .padding(.horizontal, style.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 卡拉OK模式：当前行+下一行居中
    private func karaokeLyricsView(style: LyricsStyle, currentIdx: Int) -> some View {
        VStack(spacing: style.lineSpacing * 1.5) {
            // 当前行
            if currentIdx >= 0 && currentIdx < appState.lyrics.count {
                let line = appState.lyrics[currentIdx]
                styledText(line.text, style: style, state: .current)
                    // 不使用 .id()，让 SwiftUI 复用同一个 Text 视图
                    // 避免旧行淡出 + 新行淡入导致的交叉重叠
                if style.showTranslation, let trans = line.translation, !trans.isEmpty {
                    styledText(trans, style: style, state: .current, isTranslation: true)
                }
            }

            // 下一行预览
            if currentIdx + 1 < appState.lyrics.count {
                let nextLine = appState.lyrics[currentIdx + 1]
                styledText(nextLine.text, style: style, state: .upcoming)
                    .opacity(0.4)
            }
        }
        .padding(.horizontal, style.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 不在容器级别使用 .animation()，避免触发子视图的默认过渡动画
    }

    // MARK: - 波浪律动模式：所有行带波浪偏移，当前行振幅最大
    private func waveLyricsView(style: LyricsStyle, currentIdx: Int) -> some View {
        VStack(alignment: style.alignment.horizontal, spacing: style.lineSpacing) {
            ForEach(visibleLines(currentIdx: currentIdx, count: style.visibleLineCount), id: \.element.id) { index, line in
                let state = lineState(index: index, currentIdx: currentIdx)
                let relativeIndex = index - currentIdx
                let amplitude: CGFloat = state == .current ? 8 : 4
                let yOffset = amplitude * CGFloat(sin(wavePhase + Double(relativeIndex) * 0.8))
                let xOffset = (state == .current ? 6 : 3) * CGFloat(cos(wavePhase + Double(relativeIndex) * 0.6))

                VStack(spacing: 4) {
                    styledText(line.text, style: style, state: state)
                    if style.showTranslation, let trans = line.translation, !trans.isEmpty {
                        styledText(trans, style: style, state: state, isTranslation: true)
                    }
                }
                .offset(x: xOffset, y: yOffset)
                .scaleEffect(state == .current ? 1.05 : 0.9)
                .opacity(state == .current ? 1.0 : (state == .past ? 0.3 : 0.5))
                .transition(.identity)  // 防止行进出时的默认opacity过渡导致重叠
                .animation(.easeInOut(duration: style.animationSpeed), value: currentIdx)
            }
        }
        .padding(.horizontal, style.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { startWaveAnimation(speed: style.animationSpeed) }
        .onDisappear { wavePhase = 0 }
    }

    private func startWaveAnimation(speed: Double) {
        // 先重置相位，打断之前可能存在的 repeatForever 动画
        wavePhase = 0
        scheduleWork(delay: 0.02) { [self] in
            withAnimation(.linear(duration: max(0.8, 2.0 * (1.1 - speed))).repeatForever(autoreverses: false)) {
                wavePhase = .pi * 2
            }
        }
    }

    // MARK: - 脉冲呼吸模式：当前行持续缩放呼吸
    private func pulseLyricsView(style: LyricsStyle, currentIdx: Int) -> some View {
        VStack(alignment: style.alignment.horizontal, spacing: style.lineSpacing) {
            ForEach(visibleLines(currentIdx: currentIdx, count: style.visibleLineCount), id: \.element.id) { index, line in
                let state = lineState(index: index, currentIdx: currentIdx)
                VStack(spacing: 4) {
                    styledText(line.text, style: style, state: state)
                    if style.showTranslation, let trans = line.translation, !trans.isEmpty {
                        styledText(trans, style: style, state: state, isTranslation: true)
                    }
                }
                .scaleEffect(state == .current ? pulseScale : 0.88)
                .opacity(state == .current ? 1.0 : (state == .past ? 0.3 : 0.5))
                .transition(.identity)  // 防止行进出时的默认opacity过渡导致重叠
                .animation(.easeInOut(duration: style.animationSpeed * 0.5), value: currentIdx)
            }
        }
        .padding(.horizontal, style.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { startPulseAnimation(speed: style.animationSpeed) }
        .onChange(of: currentIdx) { _ in
            // 每次换行重新触发脉冲
            startPulseAnimation(speed: style.animationSpeed)
        }
    }

    private func startPulseAnimation(speed: Double) {
        let duration = max(0.4, 0.8 * (1.1 - speed))
        // 先重置，打断之前的 repeatForever 动画（防止动画叠加累积）
        pulseScale = 1.0
        scheduleWork(delay: 0.02) { [self] in
            withAnimation(.easeInOut(duration: duration).repeatForever(autoreverses: true)) {
                pulseScale = 1.12
            }
        }
    }

    // MARK: - 随机大小律动模式：字体随机大小+由小变大模糊渐现+退场滑出
    // 特征：1.每字随机大小，1-2个字特别大 2.整句由小变大+模糊变清晰进场 3.唱完退场颜色渐浅滑出
    private func randomSizeLyricsView(style: LyricsStyle, currentIdx: Int) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // === 退场动画层：上一句颜色渐浅+滑出屏幕 ===
                if randomSizeExitActive && randomSizeExitIdx >= 0 && randomSizeExitIdx < appState.lyrics.count {
                    let exitChars = Array(appState.lyrics[randomSizeExitIdx].text)
                    randomSizeCharsView(
                        chars: exitChars,
                        style: style,
                        seed: randomSizeExitIdx,
                        color: style.pastLineColor.color
                    )
                    .position(x: w * 0.5, y: h * 0.48)
                    .opacity(randomSizeExitOpacity)
                    .offset(y: randomSizeExitOffset)
                }

                // === 当前行：两阶段 ===
                if currentIdx >= 0 && currentIdx < appState.lyrics.count {
                    let line = appState.lyrics[currentIdx]
                    let chars = Array(line.text)

                    VStack(spacing: 12) {
                        // 主歌词 - 随机大小字体
                        randomSizeCharsView(
                            chars: chars,
                            style: style,
                            seed: currentIdx,
                            color: style.currentLineColor.color
                        )
                        .frame(width: w * 0.92, height: h * 0.6)

                        // 翻译
                        if style.showTranslation, let trans = line.translation, !trans.isEmpty {
                            Text(trans)
                                .font(.custom(style.fontName, size: style.fontSize * 0.5))
                                .foregroundColor(style.currentLineColor.color.opacity(0.65))
                                .shadow(color: .black.opacity(0.5), radius: 3, x: 1, y: 2)
                                .lineLimit(2)
                                .minimumScaleFactor(0.4)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: w * 0.9)
                                .opacity(randomSizeEntryDone ? 1.0 : 0)
                                .animation(.easeIn(duration: 0.4), value: randomSizeEntryDone)
                        }
                    }
                    .scaleEffect(randomSizeLineScale)
                    .opacity(randomSizeLineOpacity)
                    .blur(radius: randomSizeLineBlur)
                    .position(x: w * 0.5, y: h * 0.48)
                }

                // === 下一行预告 ===
                if currentIdx + 1 < appState.lyrics.count {
                    let nextLine = appState.lyrics[currentIdx + 1]
                    Text(nextLine.text)
                        .font(.custom(style.fontName, size: style.fontSize * 0.55))
                        .fontWeight(style.fontWeight.swiftUI)
                        .foregroundColor(style.otherLineColor.color)
                        .shadow(color: .black.opacity(0.3), radius: 3, x: 1, y: 2)
                        .opacity(0.25)
                        .position(x: w * 0.5, y: h * 0.82)
                        .animation(.easeInOut(duration: 0.5), value: currentIdx)
                }
            }
        }
        .onChange(of: currentIdx) { newIdx in
            cancelAllPendingWork()
            // 计算当前行时长
            randomSizeLineDuration = randomSizeCalcLineDuration(index: newIdx)
            let entryDur = max(0.3, min(1.2, randomSizeLineDuration * 0.18))  // 进场占18%行时长
            let exitDur = max(0.4, min(1.0, randomSizeLineDuration * 0.15))   // 退场占15%行时长

            // 统一版本递增（退场+进场共用一个版本号，避免双重递增导致退场闭包失效）
            randomSizeVersion += 1
            let rsVersion = randomSizeVersion

            // --- 退场动画（如果预退场未触发，则在换行时立即退场）---
            let prevIdx = newIdx - 1
            if prevIdx >= 0 && prevIdx < appState.lyrics.count && !randomSizePreExitStarted {
                triggerRandomSizeExit(prevIdx: prevIdx, duration: exitDur, version: rsVersion)
            }
            randomSizePreExitStarted = false

            // --- 进场动画：由小变大+模糊变清晰，时长与行时长关联 ---
            randomSizeEntryDone = false
            randomSizeLineScale = 0.3
            randomSizeLineOpacity = 0
            randomSizeLineBlur = 12
            // 重置放大字缩放（新行的放大字从满比例开始）
            randomSizeBigScale = 1.0

            scheduleWork(delay: 0.03) { [self] in
                guard randomSizeVersion == rsVersion else { return }
                withAnimation(.easeOut(duration: entryDur)) {
                    randomSizeLineScale = 1.0
                    randomSizeLineOpacity = 1.0
                    randomSizeLineBlur = 0
                }
            }
            scheduleWork(delay: entryDur + 0.05) { [self] in
                guard randomSizeVersion == rsVersion else { return }
                randomSizeEntryDone = true
            }
        }
        // 监听 lineProgress：仅在行末尾提前触发退场预动画
        // 使用 onReceive 订阅专用 publisher，避免 @Published 触发全局视图重绘
        .onReceive(appState.lineProgressPublisher) { progress in
            if style.animationStyle == .randomSize
                && progress > 0.88
                && !randomSizePreExitStarted
                && currentIdx >= 0 && currentIdx < appState.lyrics.count {
                randomSizePreExitStarted = true
                let exitDur = max(0.4, min(1.0, randomSizeLineDuration * 0.12))
                withAnimation(.easeIn(duration: exitDur)) {
                    randomSizeLineOpacity = 0.3
                    randomSizeLineScale = 0.92
                }
                let fontSize = appState.style.fontSize
                let bigRatio: CGFloat = fontSize > 100 ? 1.2 : (fontSize > 80 ? 1.5 : (fontSize > 60 ? 1.8 : 2.2))
                let normalRatio: CGFloat = 0.75
                let shrinkTarget = normalRatio / bigRatio
                withAnimation(.easeInOut(duration: exitDur * 1.2)) {
                    randomSizeBigScale = shrinkTarget
                }
            }
        }
        .onAppear {
            randomSizeEntryDone = true
            randomSizeLineScale = 1.0
            randomSizeLineOpacity = 1.0
            randomSizeLineBlur = 0
            if currentIdx >= 0 {
                randomSizeLineDuration = randomSizeCalcLineDuration(index: currentIdx)
            }
            // 启动呼吸动画（先重置再启动，防止 repeatForever 叠加）
            randomSizeBreathe = false
            scheduleWork(delay: 0.02) { [self] in
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                    randomSizeBreathe = true
                }
            }
        }
    }

    /// 计算随机大小参数：按分行结果，每行各一个字随机放大，其余统一大小
    /// segments: 已分行的字符数组，seed: 行号种子，baseSize: 基础字号
    private func randomSizeParams(segments: [[Character]], baseSize: CGFloat, seed: Int) -> [(CGFloat, Bool)] {
        // 放大字用大比例，普通字缩小，拉大视觉差距
        let bigRatio: CGFloat = baseSize > 100 ? 1.6 : (baseSize > 80 ? 1.8 : (baseSize > 60 ? 2.2 : 2.5))
        let normalRatio: CGFloat = 0.75  // 普通字缩小到75%，与放大字形成强烈对比
        var result: [(CGFloat, Bool)] = []
        for (si, segment) in segments.enumerated() {
            // 每行用不同种子选一个放大字
            let rowSeed = seed * 7 + si * 3 + 1
            let bigIdx = abs(Int(sin(Double(rowSeed) * 3.7 + 1.2) * Double(segment.count))) % max(1, segment.count)
            for ci in 0..<segment.count {
                let isBig = (ci == bigIdx)
                let sz = isBig ? baseSize * bigRatio : baseSize * normalRatio
                result.append((sz, isBig))
            }
        }
        return result
    }

    /// 随机大小 - 单个字符视图（放大字带呼吸动画+退场缩回）
    @ViewBuilder
    private func randomSizeCharView(char: Character, fontSize: CGFloat, isBig: Bool, fontName: String, fontWeight: Font.Weight, color: Color, glow: Bool) -> some View {
        let glowRadius: CGFloat = glow ? (isBig ? 20 : 12) : 0
        let glowColor = glow ? color.opacity(0.5) : Color.clear
        // 呼吸振幅
        let breatheScale: CGFloat = randomSizeBreathe ? 1.06 : 0.94
        // 放大字的最终缩放 = 退场缩放 × 呼吸缩放
        let bigFinalScale: CGFloat = randomSizeBigScale * breatheScale
        Text(String(char))
            .font(.custom(fontName, size: fontSize))
            .fontWeight(isBig ? .bold : fontWeight)
            .foregroundColor(color)
            .shadow(color: glowColor, radius: glowRadius)
            .shadow(color: .black.opacity(0.7), radius: 2, x: 2, y: 3)
            .shadow(color: .black.opacity(0.35), radius: 6, x: 3, y: 5)
            .scaleEffect(isBig ? bigFinalScale : 1.0)
            .opacity(isBig ? (randomSizeBreathe ? 1.0 : 0.75) : 1.0)
            .shadow(color: isBig ? color.opacity(randomSizeBreathe ? 0.5 : 0.1) : .clear, radius: isBig ? (randomSizeBreathe ? 12 : 4) : 0)
            .animation(.easeInOut(duration: 0.6), value: randomSizeBigScale)
    }

    /// 随机大小 - 一行字符（中间对齐，只有放大字突出）
    @ViewBuilder
    private func randomSizeRowView(segment: [Character], globalOffset: Int, params: [(CGFloat, Bool)], style: LyricsStyle, color: Color) -> some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(0..<segment.count, id: \.self) { ci in
                let gIdx = ci + globalOffset
                let p = gIdx < params.count ? params[gIdx] : (style.fontSize, false)
                randomSizeCharView(
                    char: segment[ci],
                    fontSize: p.0,
                    isBig: p.1,
                    fontName: style.fontName,
                    fontWeight: style.fontWeight.swiftUI,
                    color: color,
                    glow: style.currentLineGlow
                )
            }
        }
    }

    // MARK: - 霓虹脉冲（neonPulse）：每句不同霓虹色 + 强发光 + 装饰光圈 + 弹跳脉冲
    private static let neonPalette: [Color] = [
        Color(red: 0.22, green: 1.00, blue: 0.34),   // 霓虹绿
        Color(red: 1.00, green: 0.18, blue: 0.62),   // 品红
        Color(red: 0.20, green: 0.85, blue: 1.00),   // 青
        Color(red: 1.00, green: 0.55, blue: 0.10),   // 橙
        Color(red: 1.00, green: 0.92, blue: 0.22),   // 黄
        Color(red: 0.72, green: 0.42, blue: 1.00),   // 紫
        Color.white
    ]

    /// 随机 4 向翻转：左/右(绕Y) 或 上/下(绕X)，返回(轴, 起始/结束角)
    private func npFlipKind(_ seed: Int) -> (axis: (x: CGFloat, y: CGFloat, z: CGFloat), angle: Double) {
        switch ((((seed &* 2654435761) % 4) + 4) % 4) {
        case 0:  return (axis: (x: 0, y: 1, z: 0), angle: -90)  // 左翻
        case 1:  return (axis: (x: 0, y: 1, z: 0), angle:  90)  // 右翻
        case 2:  return (axis: (x: 1, y: 0, z: 0), angle: -90)  // 上翻
        default: return (axis: (x: 1, y: 0, z: 0), angle:  90)  // 下翻
        }
    }
    /// 随机 4 向滑动位移（左/右/上/下），与翻转独立随机组合
    private func npSlideKind(_ seed: Int) -> (dx: CGFloat, dy: CGFloat) {
        switch ((((seed &* 40503) % 4) + 4) % 4) {
        case 0:  return (dx: -300, dy: 0)    // 从左
        case 1:  return (dx:  300, dy: 0)    // 从右
        case 2:  return (dx: 0, dy: -240)    // 从上
        default: return (dx: 0, dy:  240)    // 从下
        }
    }

    private func neonPulseLyricsView(style: LyricsStyle, currentIdx: Int) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // 上一句：原地淡出
                if npExitIdx >= 0 && npExitIdx < appState.lyrics.count {
                    let c = Self.neonPalette[abs(npExitIdx) % Self.neonPalette.count]
                    npLineBlock(text: appState.lyrics[npExitIdx].text, color: c.opacity(0.5), style: style, seed: npExitIdx, w: w, h: h)
                        .rotation3DEffect(.degrees(npExitFlip), axis: npFlipKind(npExitIdx).axis, perspective: 0.55)
                        .offset(x: npExitOffX, y: npExitOffY)
                        .opacity(npExitOpacity)
                        .position(x: w * 0.5, y: h * ([0.48, 0.40, 0.56] as [CGFloat])[((npExitIdx % 3) + 3) % 3])
                        .allowsHitTesting(false)
                }
                if currentIdx >= 0 && currentIdx < appState.lyrics.count {
                    let color = Self.neonPalette[abs(currentIdx) % Self.neonPalette.count]
                    // 持续动画装饰层（全程不停：慢转 / 反向虚线圈 / 浮动光点 / 呼吸）
                    Group {
                        Circle()
                            .stroke(color.opacity(0.7), lineWidth: max(2, h * 0.005))
                            .frame(width: h * 0.34, height: h * 0.34)
                            .scaleEffect(npRing * (npBreathe ? 1.22 : 0.80))
                            .rotationEffect(.degrees(npSpin))
                            .shadow(color: color.opacity(0.7), radius: h * 0.015)
                            .position(x: w * 0.23, y: h * 0.66)
                        Circle()
                            .stroke(color.opacity(0.85), style: StrokeStyle(lineWidth: max(1.5, h * 0.004), dash: [h * 0.022, h * 0.018]))
                            .frame(width: h * 0.16, height: h * 0.16)
                            .rotationEffect(.degrees(-npSpin * 1.5))
                            .opacity(0.55 + 0.45 * (npBreathe ? 1.0 : 0.0))
                            .position(x: w * 0.81, y: h * 0.24)
                        Circle()
                            .fill(color)
                            .frame(width: h * 0.022, height: h * 0.022)
                            .shadow(color: color, radius: h * 0.02)
                            .offset(y: npFloat)
                            .position(x: w * 0.87, y: h * 0.7)
                    }
                    .opacity(npOpacity * 0.25)   // 装饰层压暗，避免抢文字焦点
                    .allowsHitTesting(false)
                    // 当前句：弹跳脉冲 + 轻微持续浮动
                    npLineBlock(text: appState.lyrics[currentIdx].text, color: color, style: style, seed: currentIdx, w: w, h: h)
                        .scaleEffect(npScale)
                        // 空间感：随机 4 向翻转 + 随机 4 向滑入；静止回到 0°=清晰矢量
                        .rotation3DEffect(.degrees(npFlip), axis: npFlipKind(currentIdx).axis, perspective: 0.55)
                        .offset(x: npOffX, y: npOffY + npFloat * 0.4)
                        .opacity(npOpacity)
                        .position(x: w * 0.5, y: h * ([0.48, 0.40, 0.56] as [CGFloat])[((currentIdx % 3) + 3) % 3])
                }
            }
        }
        .onChange(of: currentIdx) { newIdx in
            cancelAllPendingWork()
            npVersion += 1
            let v = npVersion
            let dur = randomSizeCalcLineDuration(index: newIdx)
            let entryDur = max(0.3, min(0.8, dur * 0.16))
            let prev = newIdx - 1
            if prev >= 0 && prev < appState.lyrics.count {
                let ek = npFlipKind(prev); let es = npSlideKind(prev)
                npExitIdx = prev; npExitOpacity = 1.0; npExitFlip = 0; npExitOffX = 0; npExitOffY = 0
                // 上一句：随机翻走 + 随机方向滑出 + 淡出（easeInOut 丝滑）
                withAnimation(.easeInOut(duration: 0.42)) {
                    npExitFlip = ek.angle
                    npExitOffX = es.dx; npExitOffY = es.dy
                    npExitOpacity = 0
                }
            }
            // 本句：随机翻转角 + 随机方向滑入 + 淡入（随机组合）
            let fk = npFlipKind(newIdx); let sk = npSlideKind(newIdx)
            npFlip = fk.angle
            npOffX = sk.dx; npOffY = sk.dy
            npScale = 0.78; npOpacity = 0; npRing = 0
            scheduleWork(delay: 0.01) { [self] in
                guard npVersion == v else { return }
                // 翻正 + 滑回：easeInOut 丝滑
                withAnimation(.easeInOut(duration: 0.46)) { npFlip = 0; npOffX = 0; npOffY = 0 }
                // 文字尽快可读，减少投影延迟感
                withAnimation(.easeOut(duration: 0.24)) { npOpacity = 1.0 }
                // 缩放用弹簧落地：带过冲回弹（淡入后那一弹 = 动感丝滑）
                withAnimation(.spring(response: 0.52, dampingFraction: 0.3)) { npScale = 1.0 }
                withAnimation(.spring(response: 0.6, dampingFraction: 0.5)) { npRing = 1.0 }
            }
        }
        .onAppear {
            npScale = 1.0; npOpacity = 1.0; npRing = 1.0; npFlip = 0; npExitFlip = 0
            npOffX = 0; npOffY = 0; npExitOffX = 0; npExitOffY = 0
            npBreathe = false; npSpin = 0; npFloat = -8
            scheduleWork(delay: 0.02) { [self] in
                // 三条持续动画，只建一次，全程不停
                withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) { npBreathe = true }
                withAnimation(.linear(duration: 9).repeatForever(autoreverses: false)) { npSpin = 360 }
                withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { npFloat = 8 }
            }
        }
    }

    /// 霓虹脉冲整行块：整句同一霓虹色 + 强发光，关键词放大；复用分词/折行/逐行限高
    private func npLineBlock(text: String, color: Color, style: LyricsStyle, seed: Int, w: CGFloat, h: CGFloat) -> some View {
        let tokens = kgTokenize(text)
        let count = tokens.count
        let cnt = max(1, count)
        let base = style.fontSize
        let bigRatio: CGFloat = cnt <= 2 ? 2.2 : (cnt <= 4 ? 1.7 : (cnt <= 7 ? 1.4 : 1.2))
        let normalRatio: CGFloat = 0.8
        let bigIdx = count == 0 ? -1 : abs(seed &* 2654435761 &+ count) % count
        func tokSize(_ i: Int) -> CGFloat { i == bigIdx ? base * bigRatio : base * normalRatio }
        func tokW(_ i: Int) -> CGFloat {
            var ww: CGFloat = 0
            for ch in tokens[i] { ww += kgIsCJK(ch) ? tokSize(i) * 1.02 : tokSize(i) * 0.6 }
            return ww + tokSize(i) * 0.32
        }
        let safeW = w * 0.9
        var rows: [[Int]] = []; var cur: [Int] = []; var curW: CGFloat = 0
        for i in 0..<count {
            let tw = tokW(i)
            if !cur.isEmpty && curW + tw > safeW { rows.append(cur); cur = []; curW = 0 }
            cur.append(i); curW += tw
        }
        if !cur.isEmpty { rows.append(cur) }
        let availH = h * 0.8
        let rowCount = max(1, rows.count)
        let vspacing = -base * 0.04
        let perRowH = max(1, (availH - vspacing * CGFloat(rowCount - 1)) / CGFloat(rowCount))
        let lineFactor: CGFloat = 1.3

        return VStack(spacing: vspacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { item in
                let row = item.element
                let rowW = row.reduce(CGFloat(0)) { $0 + tokW($1) }
                let rowMax = row.reduce(CGFloat(0)) { max($0, tokSize($1)) }
                let wScale = rowW > safeW ? safeW / rowW : 1.0
                let hScale = (rowMax * lineFactor) > perRowH ? perRowH / (rowMax * lineFactor) : 1.0
                let sc = min(wScale, hScale)
                HStack(alignment: .lastTextBaseline, spacing: base * 0.16) {
                    ForEach(row, id: \.self) { i in
                        npWord(tokens[i], size: tokSize(i), color: color, big: i == bigIdx, style: style)
                    }
                }
                .scaleEffect(sc)
                .frame(height: rowMax * lineFactor * sc)
            }
        }
        .frame(width: w, height: h)
    }

    @ViewBuilder
    private func npWord(_ t: String, size: CGFloat, color: Color, big: Bool, style: LyricsStyle) -> some View {
        Text(t)
            .font(.custom(style.fontName, size: size))
            .fontWeight(style.fontWeight.swiftUI)
            .foregroundColor(color)
            // 发光半径调小：保留霓虹氛围但字缘清晰，不发糊
            .shadow(color: color.opacity(0.8), radius: big ? 6 : 4)
            .shadow(color: color.opacity(0.3), radius: big ? 13 : 8)
            .scaleEffect(big ? (npBreathe ? 1.04 : 0.99) : 1.0)
    }

    // MARK: - 动感金句（kineticGold）：中英分词 + 金白错落大小 + 左→右金色扫光揭示 + 上句原地淡出
    private func kineticGoldLyricsView(style: LyricsStyle, currentIdx: Int) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // 上一行：原地变暗淡出
                if kgExitIdx >= 0 && kgExitIdx < appState.lyrics.count {
                    kgLineBlock(text: appState.lyrics[kgExitIdx].text, trans: nil,
                                style: style, seed: kgExitIdx, w: w, h: h, dim: true)
                        .opacity(kgExitOpacity)
                        .position(x: w * 0.5, y: h * 0.5)
                        .allowsHitTesting(false)
                }
                // 当前行：缩放+淡入 + 左→右金色扫光揭示
                if currentIdx >= 0 && currentIdx < appState.lyrics.count {
                    let line = appState.lyrics[currentIdx]
                    kgLineBlock(text: line.text,
                                trans: (style.showTranslation ? line.translation : nil),
                                style: style, seed: currentIdx, w: w, h: h, dim: false)
                        .mask(
                            GeometryReader { mg in
                                HStack(spacing: 0) {
                                    Rectangle().frame(width: mg.size.width * min(1, max(0, kgReveal)))
                                    Spacer(minLength: 0)
                                }
                            }
                        )
                        .scaleEffect(kgEntryScale)
                        .rotationEffect(.degrees(kgRot))
                        .offset(x: kgOffX, y: kgOffY)
                        .opacity(kgEntryOpacity)
                        .position(x: w * 0.5, y: h * 0.5)
                }
            }
        }
        .onChange(of: currentIdx) { newIdx in
            cancelAllPendingWork()
            kgVersion += 1
            let v = kgVersion
            let dur = randomSizeCalcLineDuration(index: newIdx)
            let entryDur = max(0.3, min(0.9, dur * 0.16))
            let prev = newIdx - 1
            if prev >= 0 && prev < appState.lyrics.count {
                kgExitIdx = prev
                kgExitOpacity = 0.9
                withAnimation(.easeOut(duration: max(0.3, entryDur))) { kgExitOpacity = 0 }
            }
            // 按句号轮换 6 种进场特效：先设静止值，再按特效设初值
            kgReveal = 1.15; kgOffX = 0; kgOffY = 0; kgRot = 0; kgBlur = 0
            kgEntryScale = 1.0; kgEntryOpacity = 0; kgBigPop = 0.3
            let eff = ((newIdx % 6) + 6) % 6
            switch eff {
            case 0: kgEntryScale = 0.18                          // 弹跳放大（更小起步=更猛）
            case 1: kgOffX = -900                                // 左滑入（更远）
            case 2: kgOffX = 900                                 // 右滑入
            case 3: kgOffY = 560                                 // 从下方升入
            case 4: kgReveal = 0; kgEntryScale = 0.9             // 金色扫光揭示
            default: kgOffX = 1000; kgOffY = -520; kgRot = 12    // 斜向甩入（更大幅度）
            }
            scheduleWork(delay: 0.02) { [self] in
                guard kgVersion == v else { return }
                // 主进场：低阻尼大回弹（更弹）
                withAnimation(.spring(response: entryDur * 1.9, dampingFraction: 0.42)) {
                    kgEntryScale = 1.0; kgOffX = 0; kgOffY = 0; kgRot = 0; kgEntryOpacity = 1.0
                }
                // 关键大字额外弹性过冲（起步更小、阻尼更低 = 冲过头再弹回）
                withAnimation(.spring(response: entryDur * 2.4, dampingFraction: 0.36)) { kgBigPop = 1.0 }
                if eff == 4 { withAnimation(.easeInOut(duration: entryDur * 1.6)) { kgReveal = 1.15 } }
            }
        }
        .onAppear {
            kgEntryScale = 1.0; kgEntryOpacity = 1.0; kgReveal = 1.15
            kgOffX = 0; kgOffY = 0; kgRot = 0; kgBlur = 0; kgBigPop = 1
            kgBreathe = false
            scheduleWork(delay: 0.02) { [self] in
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { kgBreathe = true }
            }
        }
    }

    private func kgIsCJK(_ ch: Character) -> Bool {
        guard let s = ch.unicodeScalars.first?.value else { return false }
        return (s >= 0x4E00 && s <= 0x9FFF) || (s >= 0x3400 && s <= 0x4DBF) || (s >= 0xF900 && s <= 0xFAFF)
    }

    /// 分词：英文按空格成词，中文/CJK 按单字成词，标点跟随英文词
    private func kgTokenize(_ text: String) -> [String] {
        var tokens: [String] = []; var buf = ""
        func flush() { if !buf.isEmpty { tokens.append(buf); buf = "" } }
        for ch in text {
            if ch == " " { flush() }
            else if kgIsCJK(ch) { flush(); tokens.append(String(ch)) }
            else { buf.append(ch) }
        }
        flush()
        return tokens
    }

    /// 估算词宽（CJK 约 1 字宽，拉丁约 0.6 字宽，含词间距）
    private func kgTokenWidth(_ t: String, size: CGFloat) -> CGFloat {
        var ww: CGFloat = 0
        for ch in t { ww += kgIsCJK(ch) ? size * 1.02 : size * 0.6 }
        return ww + size * 0.3
    }

    /// 一整行金句排版块（折行 + 逐行限宽限高 + 金白配色），dim=true 为淡出旧句
    private func kgLineBlock(text: String, trans: String?, style: LyricsStyle, seed: Int, w: CGFloat, h: CGFloat, dim: Bool) -> some View {
        let tokens = kgTokenize(text)
        let count = tokens.count
        let cnt = max(1, count)
        let base = style.fontSize
        let bigRatio: CGFloat = cnt <= 3 ? 2.0 : (cnt <= 5 ? 1.6 : (cnt <= 8 ? 1.35 : 1.15))
        let normalRatio: CGFloat = 0.74
        let bigIdx = count == 0 ? -1 : abs(seed &* 2654435761 &+ count) % count
        func tokSize(_ i: Int) -> CGFloat { i == bigIdx ? base * bigRatio : base * normalRatio }
        // 每句变色(金)字最多 2 个：关键大字 + 至多再 1 个(放另一端)
        let secondGold = count <= 1 ? -1 : (bigIdx == 0 ? count - 1 : 0)
        func tokGold(_ i: Int) -> Bool { i == bigIdx || i == secondGold }

        let safeW = w * 0.9
        var rows: [[Int]] = []; var cur: [Int] = []; var curW: CGFloat = 0
        for i in 0..<count {
            let tw = kgTokenWidth(tokens[i], size: tokSize(i))
            if !cur.isEmpty && curW + tw > safeW { rows.append(cur); cur = []; curW = 0 }
            cur.append(i); curW += tw
        }
        if !cur.isEmpty { rows.append(cur) }

        let hasTrans = (trans?.isEmpty == false)
        let availH = h * (hasTrans ? 0.72 : 0.84)
        let rowCount = max(1, rows.count)
        let vspacing = -base * 0.04   // 收紧行距（负间距让两行更贴近）
        let perRowH = max(1, (availH - vspacing * CGFloat(rowCount - 1)) / CGFloat(rowCount))
        let lineFactor: CGFloat = 1.3

        return VStack(spacing: base * 0.18) {
            VStack(spacing: vspacing) {
                ForEach(Array(rows.enumerated()), id: \.offset) { item in
                    let row = item.element
                    let rowW = row.reduce(CGFloat(0)) { $0 + kgTokenWidth(tokens[$1], size: tokSize($1)) }
                    let rowMax = row.reduce(CGFloat(0)) { max($0, tokSize($1)) }
                    let wScale = rowW > safeW ? safeW / rowW : 1.0
                    let hScale = (rowMax * lineFactor) > perRowH ? perRowH / (rowMax * lineFactor) : 1.0
                    let sc = min(wScale, hScale)
                    HStack(alignment: .lastTextBaseline, spacing: base * 0.14) {
                        ForEach(row, id: \.self) { i in
                            kgWord(tokens[i], size: tokSize(i), gold: tokGold(i), big: i == bigIdx, style: style, dim: dim)
                        }
                    }
                    .scaleEffect(sc)
                    .frame(height: rowMax * lineFactor * sc)
                }
            }
            if let tr = trans, !tr.isEmpty {
                Text(tr)
                    .font(.custom(style.fontName, size: base * 0.42))
                    .fontWeight(.semibold)
                    .foregroundColor((dim ? Color.gray : Color.white).opacity(0.75))
                    .lineLimit(2).minimumScaleFactor(0.4)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: w * 0.9)
            }
        }
        .frame(width: w, height: h)
    }

    @ViewBuilder
    private func kgWord(_ t: String, size: CGFloat, gold: Bool, big: Bool, style: LyricsStyle, dim: Bool) -> some View {
        let goldColor = style.currentLineColor.color
        let fg: Color = dim ? Color.gray.opacity(0.5) : (gold ? goldColor : Color.white)
        Text(t)
            .font(.custom(style.fontName, size: size))
            .fontWeight(style.fontWeight.swiftUI)
            .foregroundColor(fg)
            .shadow(color: .black.opacity(0.6), radius: 2, x: 1, y: 2)
            .shadow(color: (gold && !dim && style.currentLineGlow) ? goldColor.opacity(0.35) : .clear,
                    radius: gold ? (big ? 12 : 5) : 0)
            .scaleEffect(big && !dim ? (kgBreathe ? 1.05 : 0.97) * kgBigPop : 1.0)
    }

    /// 随机大小字体歌词视图
    /// 每行独立计算缩放，用 frame alignment 实现左中右错开，保证不出界
    @ViewBuilder
    private func randomSizeCharsView(chars: [Character], style: LyricsStyle, seed: Int, color: Color) -> some View {
        let segments = randomSizeSplitLine(chars: chars, seed: seed)
        let params = randomSizeParams(segments: segments, baseSize: style.fontSize, seed: seed)
        // 交错对齐模式：左、右、中
        let alignPattern: [Alignment] = [.leading, .trailing, .center, .trailing, .leading, .center]

        GeometryReader { geo in
            let w = geo.size.width
            let safeW = w * 0.92
            let vspacing = -style.fontSize * 0.1
            let rowCount = max(1, segments.count)
            let availH = geo.size.height * 0.96
            // 每行高度预算：把可用高度（扣掉负间距）按行数均分。逐行限高，
            // 总高 = 行数 × 预算 + 负间距 ≤ 可用高度，数学上保证整块绝不溢出屏幕上下。
            let perRowH = max(1, (availH - vspacing * CGFloat(rowCount - 1)) / CGFloat(rowCount))
            let lineFactor: CGFloat = 1.32   // 字号 → 实际行高（含字体行高 + 放大字呼吸余量）

            VStack(spacing: vspacing) {
                ForEach(0..<segments.count, id: \.self) { si in
                    let segment = segments[si]
                    let globalOffset = segments[0..<si].reduce(0) { $0 + $1.count }
                    // 估算本行宽度 + 本行最大字号（决定行高）
                    let rowW = randomSizeRowWidth(segment: segment, globalOffset: globalOffset, params: params, fontSize: style.fontSize)
                    let rowMax = segment.indices.reduce(CGFloat(0)) { m, ci in
                        let g = ci + globalOffset
                        return max(m, g < params.count ? params[g].0 : style.fontSize)
                    }
                    // 同时满足「横向不超安全宽」与「纵向不超每行预算」，取更小缩放
                    let wScale = rowW > safeW ? safeW / rowW : 1.0
                    let hScale = (rowMax * lineFactor) > perRowH ? perRowH / (rowMax * lineFactor) : 1.0
                    let scale = min(wScale, hScale)
                    // 对齐方式
                    let alignIdx = (si + abs(seed)) % alignPattern.count
                    let align = alignPattern[alignIdx]

                    randomSizeRowView(segment: segment, globalOffset: globalOffset, params: params, style: style, color: color)
                        .scaleEffect(scale, anchor: align == .trailing ? .trailing : (align == .center ? .center : .leading))
                        .frame(width: safeW, height: perRowH, alignment: align)
                }
            }
            .frame(width: w, height: geo.size.height)
        }
    }

    /// 估算一行的渲染宽度
    private func randomSizeRowWidth(segment: [Character], globalOffset: Int, params: [(CGFloat, Bool)], fontSize: CGFloat) -> CGFloat {
        segment.indices.reduce(CGFloat(0)) { acc, ci in
            let gIdx = ci + globalOffset
            let sz = gIdx < params.count ? params[gIdx].0 : fontSize
            return acc + sz
        }
    }

    /// 随机大小模式的分行逻辑：简洁版，每行最多放N个字
    private func randomSizeSplitLine(chars: [Character], seed: Int) -> [[Character]] {
        let total = chars.count
        guard total > 0 else { return [chars] }
        // 每行目标字数：5~8个字，让分行效果明显
        let charsPerRow = max(3, min(8, total / 2 + (abs(seed) % 2)))
        if total <= charsPerRow { return [chars] }

        var result: [[Character]] = []
        var start = 0
        var lineIdx = 0
        while start < total {
            // 每行字数加点随机变化（±1）
            let jitter = (lineIdx == 0) ? 0 : ((seed + lineIdx) % 3 - 1)
            let count = max(2, charsPerRow + jitter)
            let end = min(total, start + count)
            result.append(Array(chars[start..<end]))
            start = end
            lineIdx += 1
        }
        return result
    }

    /// 计算指定行的时长（秒），用于动画时间关联
    private func randomSizeCalcLineDuration(index: Int) -> Double {
        let lyrics = appState.lyrics
        guard index >= 0 && index < lyrics.count else { return 3.0 }
        let startTime = lyrics[index].time
        let endTime: Double
        if index + 1 < lyrics.count {
            endTime = lyrics[index + 1].time
        } else {
            // 最后一行默认4秒
            endTime = startTime + 4.0
        }
        return max(1.0, endTime - startTime)
    }

    /// 触发退场动画（上一行颜色渐浅+滑出）
    /// version: 由调用方统一管理的版本号，不在此函数内部递增（避免双重递增导致闭包失效）
    private func triggerRandomSizeExit(prevIdx: Int, duration: Double, version: Int) {
        guard prevIdx >= 0 && prevIdx < appState.lyrics.count else { return }

        randomSizeExitIdx = prevIdx
        randomSizeExitOpacity = 1.0
        randomSizeExitOffset = 0
        randomSizeExitActive = true

        scheduleWork(delay: 0.05) { [self] in
            guard randomSizeVersion == version else { return }
            withAnimation(.easeIn(duration: duration)) {
                randomSizeExitOpacity = 0
                randomSizeExitOffset = prevIdx % 2 == 0 ? 120 : -120
            }
        }
        scheduleWork(delay: duration + 0.1) { [self] in
            guard randomSizeVersion == version else { return }
            randomSizeExitActive = false
        }
    }

    // MARK: - 动力学排版模式：多行文字同时散布在屏幕上，逐行弹入，类似AE Kinetic Typography
    // 滑入方向枚举（从屏幕四方/四角共8个方向进入）
    // 滑入方向表
    private static let ktSlideDirections: [(dx: CGFloat, dy: CGFloat)] = [
        ( 1.2,  0.0),  (-1.2,  0.0),
        ( 0.0,  1.0),  ( 0.0, -1.0),
        ( 0.9,  0.6),  (-0.9,  0.6),
        ( 0.9, -0.6),  (-0.9, -0.6),
    ]

    // 落点位置表（每行随机选一个，模拟AE中文字位置变化）
    private static let ktPositionPresets: [(x: CGFloat, y: CGFloat)] = [
        (0.50, 0.44),  (0.47, 0.35),  (0.53, 0.55),
        (0.44, 0.48),  (0.56, 0.38),  (0.50, 0.52),
    ]

    // ── KT模式文字渲染：统一使用全局歌词颜色设置，支持自动换行 ──
    @ViewBuilder
    private func ktStyledText(_ text: String, style: LyricsStyle, fontSize: CGFloat, isCurrent: Bool, maxWidth: CGFloat) -> some View {
        let color = isCurrent ? style.currentLineColor.color : style.pastLineColor.color
        let glowColor = isCurrent ? color : color.opacity(0.3)
        Text(text)
            .font(.custom(style.fontName, size: fontSize))
            .fontWeight(style.fontWeight.swiftUI)
            .foregroundColor(color)
            .multilineTextAlignment(.center)
            .lineSpacing(4)
            .frame(maxWidth: maxWidth)
            .fixedSize(horizontal: false, vertical: true)
            .shadow(color: isCurrent && style.currentLineGlow ? glowColor.opacity(0.9) : .clear,
                    radius: isCurrent && style.currentLineGlow ? 8 : 0)
            .shadow(color: isCurrent && style.currentLineGlow ? glowColor.opacity(0.4) : .clear,
                    radius: isCurrent && style.currentLineGlow ? 20 : 0)
            .shadow(color: .black.opacity(0.6), radius: 3, x: 2, y: 3)
    }

    private func kineticTypoLyricsView(style: LyricsStyle, currentIdx: Int) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // ── 当前行：Z轴旋转 + 3D透视 + 运动模糊 + 弹簧入场 ──
                if currentIdx >= 0 && currentIdx < appState.lyrics.count {
                    let line = appState.lyrics[currentIdx]
                    let baseFontSize = style.fontSize

                    VStack(spacing: 6) {
                        ktStyledText(line.text, style: style, fontSize: baseFontSize, isCurrent: true, maxWidth: w * 0.85)

                        if style.showTranslation, let trans = line.translation, !trans.isEmpty {
                            Text(trans)
                                .font(.custom(style.fontName, size: baseFontSize * 0.4))
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: w * 0.85)
                                .fixedSize(horizontal: false, vertical: true)
                                .foregroundColor(style.currentLineColor.color.opacity(0.7))
                                .shadow(color: .black.opacity(0.5), radius: 2, x: 1, y: 2)
                        }
                    }
                    .scaleEffect(ktCurrentScale * ktPulseScale)
                    .opacity(ktCurrentOpacity)
                    .blur(radius: ktCurrentBlur)
                    // Z轴平面旋转：入场时文字带倾斜角度，弹簧落定后归零
                    .rotationEffect(.degrees(ktCurrentRotation))
                    // 入场3D透视：偏移越大旋转越大，到达中心时归零 → 产生空间纵深感
                    .rotation3DEffect(
                        .degrees(Double(ktCurrentOffsetX) * 0.03),
                        axis: (x: 0, y: 1, z: 0),
                        perspective: 0.4
                    )
                    .rotation3DEffect(
                        .degrees(Double(ktCurrentOffsetY) * 0.04),
                        axis: (x: 1, y: 0, z: 0),
                        perspective: 0.4
                    )
                    .offset(x: ktCurrentOffsetX, y: ktCurrentOffsetY)
                    .position(x: w * ktTargetPosX, y: h * ktTargetPosY)
                }

                // ── 下一句歌词预告（屏幕下方） ──
                if currentIdx + 1 < appState.lyrics.count {
                    let nextLine = appState.lyrics[currentIdx + 1]
                    VStack(spacing: 2) {
                        Text(nextLine.text)
                            .font(.custom(style.fontName, size: style.fontSize * 0.5))
                            .fontWeight(style.fontWeight.swiftUI)
                            .foregroundColor(style.otherLineColor.color)
                            .multilineTextAlignment(.center)
                            .lineSpacing(2)
                            .frame(maxWidth: w * 0.75)
                            .fixedSize(horizontal: false, vertical: true)
                            .shadow(color: .black.opacity(0.3), radius: 3, x: 1, y: 2)

                        if style.showTranslation, let trans = nextLine.translation, !trans.isEmpty {
                            Text(trans)
                                .font(.custom(style.fontName, size: style.fontSize * 0.3))
                                .foregroundColor(style.otherLineColor.color.opacity(0.5))
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: w * 0.75)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .opacity(0.25)
                    .position(x: w * 0.5, y: h * 0.88)
                    .animation(.easeInOut(duration: 0.5), value: currentIdx)
                }
            }
        }
        .onChange(of: currentIdx) { newIdx in
            cancelAllPendingWork()
            ktVersion += 1
            let version = ktVersion
            let baseFontSize = style.fontSize

            // ── 1. 选择新行入场方向和落点 ──
            let dirIdx = abs(newIdx * 37 + 13) % Self.ktSlideDirections.count
            let dir = Self.ktSlideDirections[dirIdx]
            let posIdx = abs(newIdx * 23 + 7) % Self.ktPositionPresets.count
            let pos = Self.ktPositionPresets[posIdx]

            // ── 2. 设置新落点 ──
            ktTargetPosX = pos.x
            ktTargetPosY = pos.y

            // ── 3. 新行从屏幕外 Z轴旋转 + 3D入场 ──
            let entryRotDir: Double = dir.dx > 0 ? 1.0 : (dir.dx < 0 ? -1.0 : (dir.dy > 0 ? -1.0 : 1.0))
            let entryRotAngle = entryRotDir * Double(25 + abs(newIdx * 17 + 3) % 20)

            ktCurrentOffsetX = dir.dx * 800
            ktCurrentOffsetY = dir.dy * 500
            ktCurrentScale = 0.50
            ktCurrentOpacity = 0.75
            ktCurrentBlur = 10
            ktCurrentRotation = entryRotAngle

            // 脉冲初始化
            ktPulseScale = 1.0

            scheduleWork(delay: 0.02) { [self] in
                guard ktVersion == version else { return }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.65, blendDuration: 0.05)) {
                    ktCurrentOffsetX = 0
                    ktCurrentOffsetY = 0
                    ktCurrentScale = 1.0
                    ktCurrentOpacity = 1.0
                    ktCurrentBlur = 0
                    ktCurrentRotation = 0
                }
            }

            // ── 落地脉冲 ──
            scheduleWork(delay: 0.45) { [self] in
                guard ktVersion == version else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    ktPulseScale = 1.15
                }
                scheduleWork(delay: 0.12) { [self] in
                    guard ktVersion == version else { return }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.5, blendDuration: 0)) {
                        ktPulseScale = 1.0
                    }
                }
            }
        }
        .onAppear {
            let idx = appState.currentLineIndex
            ktCurrentOffsetX = 0
            ktCurrentOffsetY = 0
            ktCurrentScale = 1.0
            ktCurrentOpacity = 1.0
            ktCurrentBlur = 0
            ktCurrentRotation = 0
            ktPulseScale = 1.0
            ktTargetPosX = 0.5
            ktTargetPosY = 0.45
            ktPrevPosX = 0.5
            ktPrevPosY = 0.45
            ktExitingIdx = -1
            ktExitBlur = 0
            ktExitRotation = 0
            if idx >= 0 && idx < appState.lyrics.count {
                ktVisibleLines = []
            }
        }
    }

    // MARK: - 民谣棠灼哥力作：逐字跳动弹入 + 随机大小 + 弹性落地
    // 灵感来源：AE动态文字教程 —— 每个字符独立弹跳入场，有打字机般的延迟节奏感

    /// 根据字符索引生成伪随机大小倍率（部分字放大突出）
    /// 根据歌词长度计算字号缩放比例（长歌词自动缩小）
    private func tzFontScale(charCount: Int, maxWidth: CGFloat, baseFontSize: CGFloat) -> CGFloat {
        // 估算平均字符宽度（考虑30%放大字符的加权平均）
        // 30% × 1.7倍 + 70% × 0.95倍 ≈ 1.175 平均倍率
        let avgMultiplier: CGFloat = 1.175
        let avgCharWidth = baseFontSize * avgMultiplier * 1.05  // 加5%间距
        let maxRows: CGFloat = 3.0  // 最多显示3行
        let totalWidth = CGFloat(charCount) * avgCharWidth
        let maxTotalWidth = maxWidth * maxRows
        if totalWidth > maxTotalWidth {
            // 按比例缩小，下限0.5倍
            return max(0.5, maxTotalWidth / totalWidth)
        }
        return 1.0
    }

    private func tzCharSizeMultiplier(charIndex: Int, lineIndex: Int, charCount: Int = 0) -> CGFloat {
        let hash = abs(charIndex * 31 + lineIndex * 17 + 7)
        let bucket = hash % 10
        // 长歌词（>15字）时缩小放大幅度，避免溢出
        let isLong = charCount > 15
        if bucket < 3 {
            // 约30%的字符会放大
            if isLong {
                return 1.2 + CGFloat(hash % 5) * 0.06   // 长歌词: 1.2~1.44
            } else {
                return 1.5 + CGFloat(hash % 8) * 0.1     // 短歌词: 1.5~2.2
            }
        } else {
            return 0.85 + CGFloat(hash % 3) * 0.1   // 0.85~1.05
        }
    }

    /// 根据字符索引生成伪随机Y偏移（字符不在严格基线上）
    private func tzCharBaselineOffset(charIndex: Int, lineIndex: Int) -> CGFloat {
        let hash = abs(charIndex * 13 + lineIndex * 29 + 3)
        return CGFloat(hash % 7) - 3.0  // -3 ~ +3
    }

    private func tangzhuoLyricsView(style: LyricsStyle, currentIdx: Int) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // ── 退场行：字符随机散落滑出 ──
                if tzExitVisible && !tzExitChars.isEmpty {
                    tzExitFlowView(chars: tzExitChars, style: style, baseFontSize: style.fontSize,
                                   lineIndex: tzExitLineIndex, maxWidth: w * 0.88)
                        .position(x: w * 0.5, y: h * 0.42)
                }

                // ── 当前行：逐字跳动 ──
                if currentIdx >= 0 && currentIdx < appState.lyrics.count {
                    let line = appState.lyrics[currentIdx]
                    let chars = Array(line.text)
                    let baseFontSize = style.fontSize

                    // 用 FlowLayout 方式：将字符用 HStack + 换行模拟
                    // 简化方案：使用带 .fixedSize 的多 Text 拼接
                    tzCharFlowView(chars: chars, style: style, baseFontSize: baseFontSize,
                                   lineIndex: currentIdx, maxWidth: w * 0.88)
                        .scaleEffect(tzLineScale)
                        .opacity(tzLineOpacity)
                        .position(x: w * 0.5, y: h * 0.42)

                    // 翻译
                    if style.showTranslation, let trans = line.translation, !trans.isEmpty {
                        Text(trans)
                            .font(.custom(style.fontName, size: baseFontSize * 0.38))
                            .foregroundColor(style.currentLineColor.color.opacity(0.6))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: w * 0.8)
                            .fixedSize(horizontal: false, vertical: true)
                            .opacity(tzLineOpacity)
                            .position(x: w * 0.5, y: h * 0.62)
                    }
                }

                // ── 下一句预告 ──
                if currentIdx + 1 < appState.lyrics.count {
                    let nextLine = appState.lyrics[currentIdx + 1]
                    Text(nextLine.text)
                        .font(.custom(style.fontName, size: style.fontSize * 0.45))
                        .fontWeight(style.fontWeight.swiftUI)
                        .foregroundColor(style.otherLineColor.color)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: w * 0.75)
                        .fixedSize(horizontal: false, vertical: true)
                        .shadow(color: .black.opacity(0.3), radius: 3, x: 1, y: 2)
                        .opacity(0.2)
                        .position(x: w * 0.5, y: h * 0.88)
                        .animation(.easeInOut(duration: 0.4), value: currentIdx)
                }
            }
        }
        .onChange(of: currentIdx) { newIdx in
            // ★ 取消上一轮所有待执行的动画闭包（防止GCD堆积）
            cancelAllPendingWork()
            tzVersion += 1
            let version = tzVersion

            guard newIdx >= 0 && newIdx < appState.lyrics.count else { return }

            // ── 1. 旧行退场：所有字符一次性散落（1个动画事务代替N个）──
            let oldIdx = newIdx - 1
            if oldIdx >= 0 && oldIdx < appState.lyrics.count {
                let oldChars = Array(appState.lyrics[oldIdx].text)
                let oldCount = oldChars.count
                tzExitChars = oldChars
                tzExitLineIndex = oldIdx
                tzExitScales = Array(repeating: 1.0, count: oldCount)
                tzExitOpacities = Array(repeating: 1.0, count: oldCount)
                tzExitOffsetXs = Array(repeating: 0, count: oldCount)
                tzExitOffsetYs = Array(repeating: 0, count: oldCount)
                tzExitRotations = Array(repeating: 0, count: oldCount)
                tzExitVisible = true

                // 预计算每个字符的退场目标（不产生动画事务）
                var targetOffsetXs = [CGFloat](repeating: 0, count: oldCount)
                var targetOffsetYs = [CGFloat](repeating: 0, count: oldCount)
                var targetRotations = [Double](repeating: 0, count: oldCount)
                let dirs: [(dx: CGFloat, dy: CGFloat)] = [
                    (0, -1), (0, 1), (-1, 0), (1, 0),
                    (-0.7, -0.7), (0.7, -0.7), (-0.7, 0.7), (0.7, 0.7)
                ]
                for i in 0..<oldCount {
                    let hash = abs(i * 23 + oldIdx * 13 + 5)
                    let dir = dirs[hash % 8]
                    let dist: CGFloat = 150 + CGFloat(hash % 100)
                    targetOffsetXs[i] = dir.dx * dist
                    targetOffsetYs[i] = dir.dy * dist
                    targetRotations[i] = Double(hash % 61) - 30.0
                }

                // ★ 单次 withAnimation 批量设置所有退场字符（原来每字符1个 = N个事务，现在只有1个）
                scheduleWork(delay: 0.02) { [self] in
                    guard tzVersion == version else { return }
                    withAnimation(.easeIn(duration: 0.35)) {
                        for i in 0..<min(oldCount, tzExitScales.count) {
                            tzExitOffsetXs[i] = targetOffsetXs[i]
                            tzExitOffsetYs[i] = targetOffsetYs[i]
                            tzExitScales[i] = 0.2
                            tzExitOpacities[i] = 0.0
                            tzExitRotations[i] = targetRotations[i]
                        }
                    }
                }

                // 退场完成后隐藏
                scheduleWork(delay: 0.5) { [self] in
                    guard tzVersion == version else { return }
                    tzExitVisible = false
                }
            }

            // ── 2. 新行入场：分批弹跳（每4个字符1个动画事务，而非每字符1个）──
            let chars = Array(appState.lyrics[newIdx].text)
            let count = chars.count

            // 初始化所有字符为隐藏状态
            tzCharScales = Array(repeating: 0.0, count: count)
            tzCharOpacities = Array(repeating: 0.0, count: count)
            tzCharOffsetXs = Array(repeating: 0.0, count: count)
            tzCharOffsetYs = Array(repeating: 40.0, count: count)
            tzCharRotations = Array(repeating: 0.0, count: count)
            tzLineOpacity = 1.0
            tzLineScale = 1.0

            // 为每个字符设置初始随机旋转
            for i in 0..<count {
                let hash = abs(i * 19 + newIdx * 7 + 11)
                tzCharRotations[i] = Double(hash % 21) - 10.0
            }

            // ★ 分批入场：每batch个字符共享1个withAnimation（减少动画事务数~4倍）
            let batchSize = 4
            let batchCount = (count + batchSize - 1) / batchSize
            let batchDelay: Double = min(0.15, 1.5 / Double(max(1, batchCount)))
            for b in 0..<batchCount {
                let bStart = b * batchSize
                let bEnd = min(bStart + batchSize, count)
                let delay = Double(b) * batchDelay + 0.08
                scheduleWork(delay: delay) { [self] in
                    guard tzVersion == version else { return }
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.55, blendDuration: 0)) {
                        for i in bStart..<bEnd {
                            guard i < tzCharScales.count else { continue }
                            tzCharScales[i] = 1.0
                            tzCharOpacities[i] = 1.0
                            tzCharOffsetXs[i] = 0
                            tzCharOffsetYs[i] = 0
                            tzCharRotations[i] = 0
                        }
                    }
                }
            }
        }
        .onAppear {
            let idx = appState.currentLineIndex
            if idx >= 0 && idx < appState.lyrics.count {
                let count = appState.lyrics[idx].text.count
                tzCharScales = Array(repeating: 1.0, count: count)
                tzCharOpacities = Array(repeating: 1.0, count: count)
                tzCharOffsetXs = Array(repeating: 0, count: count)
                tzCharOffsetYs = Array(repeating: 0, count: count)
                tzCharRotations = Array(repeating: 0, count: count)
            }
            tzLineOpacity = 1.0
            tzLineScale = 1.0
            tzExitVisible = false
        }
    }

    /// 逐字符渲染视图：每个字符独立缩放/偏移/旋转，自动换行
    @ViewBuilder
    private func tzCharFlowView(chars: [Character], style: LyricsStyle, baseFontSize: CGFloat,
                                 lineIndex: Int, maxWidth: CGFloat) -> some View {
        let color = style.currentLineColor.color
        let charCount = chars.count

        // 动态缩放字号：长歌词自动缩小
        let fontScale = tzFontScale(charCount: charCount, maxWidth: maxWidth, baseFontSize: baseFontSize)
        let scaledFontSize = baseFontSize * fontScale

        // 将字符分组换行（用加权平均宽度估算，考虑放大字符）
        let avgMultiplier: CGFloat = charCount > 15 ? 1.08 : 1.175
        let avgCharWidth = scaledFontSize * avgMultiplier * 1.05
        let charsPerLine = max(1, Int(maxWidth / avgCharWidth))

        VStack(alignment: .center, spacing: scaledFontSize * 0.15) {
            ForEach(0..<((charCount + charsPerLine - 1) / charsPerLine), id: \.self) { rowIdx in
                let start = rowIdx * charsPerLine
                let end = min(start + charsPerLine, charCount)

                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(start..<end, id: \.self) { i in
                        let sizeMultiplier = tzCharSizeMultiplier(charIndex: i, lineIndex: lineIndex, charCount: charCount)
                        let baselineOff = tzCharBaselineOffset(charIndex: i, lineIndex: lineIndex)
                        let charSize = scaledFontSize * sizeMultiplier
                        let isLarge = sizeMultiplier > 1.3

                        Text(String(chars[i]))
                            .font(.custom(style.fontName, size: charSize))
                            .fontWeight(isLarge ? .bold : style.fontWeight.swiftUI)
                            .foregroundColor(color)
                            // 仅放大字加发光shadow（减少GPU blur pass数量：30→~9）
                            .shadow(color: isLarge && style.currentLineGlow ? color.opacity(0.7) : .clear,
                                    radius: isLarge && style.currentLineGlow ? 8 : 0)
                            .scaleEffect(i < tzCharScales.count ? tzCharScales[i] : 1.0)
                            .opacity(i < tzCharOpacities.count ? tzCharOpacities[i] : 1.0)
                            .offset(x: i < tzCharOffsetXs.count ? tzCharOffsetXs[i] : 0,
                                    y: (i < tzCharOffsetYs.count ? tzCharOffsetYs[i] : 0) + baselineOff)
                            .rotationEffect(.degrees(i < tzCharRotations.count ? tzCharRotations[i] : 0))
                    }
                }
            }
        }
        .frame(maxWidth: maxWidth)
        .clipped()
    }

    /// 退场字符渲染：每个字符独立散落飞出
    @ViewBuilder
    private func tzExitFlowView(chars: [Character], style: LyricsStyle, baseFontSize: CGFloat,
                                 lineIndex: Int, maxWidth: CGFloat) -> some View {
        let color = style.currentLineColor.color
        let charCount = chars.count

        // 与进场保持一致的字号缩放
        let fontScale = tzFontScale(charCount: charCount, maxWidth: maxWidth, baseFontSize: baseFontSize)
        let scaledFontSize = baseFontSize * fontScale

        let avgMultiplier: CGFloat = charCount > 15 ? 1.08 : 1.175
        let avgCharWidth = scaledFontSize * avgMultiplier * 1.05
        let charsPerLine = max(1, Int(maxWidth / avgCharWidth))

        VStack(alignment: .center, spacing: scaledFontSize * 0.15) {
            ForEach(0..<((charCount + charsPerLine - 1) / charsPerLine), id: \.self) { rowIdx in
                let start = rowIdx * charsPerLine
                let end = min(start + charsPerLine, charCount)

                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(start..<end, id: \.self) { i in
                        let sizeMultiplier = tzCharSizeMultiplier(charIndex: i, lineIndex: lineIndex, charCount: charCount)
                        let charSize = scaledFontSize * sizeMultiplier
                        let isLarge = sizeMultiplier > 1.3

                        Text(String(chars[i]))
                            .font(.custom(style.fontName, size: charSize))
                            .fontWeight(isLarge ? .bold : style.fontWeight.swiftUI)
                            .foregroundColor(color)
                            // 退场字符不加shadow（0.3秒飞走，省GPU）
                            .scaleEffect(i < tzExitScales.count ? tzExitScales[i] : 1.0)
                            .opacity(i < tzExitOpacities.count ? tzExitOpacities[i] : 1.0)
                            .offset(x: i < tzExitOffsetXs.count ? tzExitOffsetXs[i] : 0,
                                    y: i < tzExitOffsetYs.count ? tzExitOffsetYs[i] : 0)
                            .rotationEffect(.degrees(i < tzExitRotations.count ? tzExitRotations[i] : 0))
                    }
                }
            }
        }
        .frame(maxWidth: maxWidth)
        .clipped()
    }

    // MARK: - 3D浮现模式：文字带透视旋转，从远处浮入
    private func float3DLyricsView(style: LyricsStyle, currentIdx: Int) -> some View {
        VStack(alignment: style.alignment.horizontal, spacing: style.lineSpacing) {
            ForEach(visibleLines(currentIdx: currentIdx, count: style.visibleLineCount), id: \.element.id) { index, line in
                let state = lineState(index: index, currentIdx: currentIdx)
                let relIdx = index - currentIdx
                // 3D 透视参数
                let rotationX: Double = state == .current ? 0 : Double(relIdx) * 12
                let zOffset: CGFloat = state == .current ? 0 : CGFloat(abs(relIdx)) * -30

                VStack(spacing: 4) {
                    styledText(line.text, style: style, state: state)
                    if style.showTranslation, let trans = line.translation, !trans.isEmpty {
                        styledText(trans, style: style, state: state, isTranslation: true)
                    }
                }
                .shadow(color: .black.opacity(0.5), radius: 6, x: 3, y: 3)
                .rotation3DEffect(.degrees(rotationX), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
                .offset(y: zOffset)
                .scaleEffect(state == .current ? 1.08 : max(0.65, 1.0 - CGFloat(abs(relIdx)) * 0.15))
                .opacity(state == .current ? 1.0 : max(0.15, 1.0 - Double(abs(relIdx)) * 0.3))
                .transition(.identity)  // 防止行进出时的默认opacity过渡导致重叠
                .animation(.spring(response: style.animationSpeed * 0.5, dampingFraction: 0.7), value: currentIdx)
            }
        }
        .padding(.horizontal, style.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 辅助方法

    // MARK: - 定期视图刷新（彻底解决长时间运行后SwiftUI动画状态累积）

    /// 启动定期刷新定时器：每10分钟递增viewRefreshToken，触发 .id() 变化
    /// SwiftUI 检测到 .id() 变化后会完全销毁旧视图树并重建新的，释放所有累积的动画追踪记录
    private func startViewRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [self] _ in
            DispatchQueue.main.async {
                cancelAllPendingWork()
                viewRefreshToken += 1
                print("[LyricsProjection] 定期视图刷新 #\(viewRefreshToken)（清除累积动画状态）")
            }
        }
    }

    // MARK: - 可取消延迟调度（防止长时间运行后GCD闭包堆积）

    /// 取消所有待执行的动画工作项（每次换行时调用）
    private func cancelAllPendingWork() {
        for item in pendingWorkItems {
            item.cancel()
        }
        pendingWorkItems.removeAll()
    }

    /// 安排一个可取消的延迟任务（替代原来的 DispatchQueue.main.asyncAfter）
    private func scheduleWork(delay: Double, execute: @escaping () -> Void) {
        // 安全阀：pendingWorkItems 超过200时清理已取消的项（正常换行时会 removeAll，这里兜底）
        if pendingWorkItems.count > 200 {
            pendingWorkItems.removeAll { $0.isCancelled }
        }
        let item = DispatchWorkItem { execute() }
        pendingWorkItems.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// 重置所有动画模式的状态（切换动画模式时调用，防止旧模式状态污染新模式）
    private func resetAllAnimationStates() {
        // 取消所有待执行的延迟动画
        cancelAllPendingWork()
        // 脉冲呼吸
        pulseScale = 1.0
        // 波浪
        wavePhase = 0
        // 随机大小
        randomSizeVersion += 1
        randomSizeEntryDone = true
        randomSizeLineScale = 1.0
        randomSizeLineOpacity = 1.0
        randomSizeLineBlur = 0
        randomSizeExitActive = false
        randomSizePreExitStarted = false
        randomSizeBreathe = false
        randomSizeBigScale = 1.0
        // 动力学排版
        ktVersion += 1
        ktVisibleLines = []
        ktCurrentScale = 1.0
        ktCurrentOpacity = 1.0
        ktCurrentOffsetX = 0
        ktCurrentOffsetY = 0
        ktCurrentRotation = 0
        ktPulseScale = 1.0
        ktTargetPosX = 0.5
        ktTargetPosY = 0.45
        ktPrevPosX = 0.5
        ktPrevPosY = 0.45
        ktCurrentBlur = 0
        ktExitingIdx = -1
        ktExitScale = 0
        ktExitOpacity = 0
        ktExitOffsetX = 0
        ktExitOffsetY = 0
        ktExitBlur = 0
        ktExitRotation = 0
        // 民谣棠灼哥力作
        tzVersion += 1
        tzCharScales = []
        tzCharOpacities = []
        tzCharOffsetXs = []
        tzCharOffsetYs = []
        tzCharRotations = []
        tzLineOpacity = 1.0
        tzLineScale = 1.0
        tzExitVisible = false
        tzExitChars = []
    }

    enum LineDisplayState {
        case past, current, upcoming
    }

    private func lineState(index: Int, currentIdx: Int) -> LineDisplayState {
        if index == currentIdx { return .current }
        if index < currentIdx { return .past }
        return .upcoming
    }

    private func visibleLines(currentIdx: Int, count: Int) -> [(offset: Int, element: LyricLine)] {
        guard !appState.lyrics.isEmpty else { return [] }
        let safeIdx = min(max(0, currentIdx), appState.lyrics.count - 1)
        let start = max(0, safeIdx - count)
        let end = min(appState.lyrics.count - 1, safeIdx + count)
        guard start <= end else { return [] }
        return Array(appState.lyrics.enumerated())[start...end].map { ($0.offset, $0.element) }
    }

    @ViewBuilder
    private func styledText(_ text: String, style: LyricsStyle, state: LineDisplayState, isTranslation: Bool = false) -> some View {
        let color: Color = {
            switch state {
            case .current: return style.currentLineColor.color
            case .past: return style.pastLineColor.color
            case .upcoming: return style.otherLineColor.color
            }
        }()

        let size = isTranslation ? style.fontSize * 0.6 : style.fontSize
        let weight = isTranslation ? Font.Weight.regular : style.fontWeight.swiftUI

        Text(text)
            .font(.custom(style.fontName, size: size))
            .fontWeight(weight)
            .foregroundColor(color)
            .multilineTextAlignment(style.alignment.swiftUI)
            .lineLimit(nil)
            .minimumScaleFactor(0.5)
            .shadow(
                color: state == .current && style.currentLineGlow
                    ? style.currentLineColor.color.opacity(0.6)
                    : .clear,
                radius: state == .current && style.currentLineGlow ? 15 : 0
            )
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: style.alignment.horizontal, vertical: .center))
    }
}
